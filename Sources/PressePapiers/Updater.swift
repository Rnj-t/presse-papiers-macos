import AppKit
import Combine
import Noyau

/// Cherche les nouvelles versions publiées sur GitHub, les vérifie, puis remplace l'app quand elle ne sert pas.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking, upToDate
        case ready(String)
        case failed(String)
    }

    @Published private(set) var state = State.idle { didSet { refresh() } }
    /// Ce qui retient la mise à jour prête. `nil` si rien n'est prêt, ou si elle va s'installer seule.
    @Published private(set) var wait: UpdateWait?
    var findWait: (() -> UpdateWait?)?
    /// Montre l'erreur d'une installation demandée depuis un panneau.
    var showFailure: (() -> Void)?
    private var changes: AnyCancellable?
    /// Faux tant qu'un redémarrage gênerait : fenêtre ouverte, pile remplie, pause en cours.
    var canRestart: (() -> Bool)?
    var isAutomatic: (() -> Bool)?

    private struct Failure: Error { let message: String }
    private struct Staged {
        let app: URL
        let folder: URL
        let release: Release
    }

    private var staged: Staged?
    private var isInstalling = false
    private var timer: Timer?
    private var nextCheck = Date().addingTimeInterval(15)
    private let folder: URL
    /// Le script de remplacement y écrit le numéro d'une version qui n'a pas démarré.
    private var refusedFile: URL { folder.appendingPathComponent("refusee") }

    static var version: String { info("CFBundleShortVersionString") ?? "?" }
    static var build: Int { info("CFBundleVersion").flatMap(Int.init) ?? 0 }
    private static func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }

    init(folder: URL) { self.folder = folder }

    /// Suit ce qui peut retenir une mise à jour : l'état de l'app et ses fenêtres.
    func follow(_ model: AppModel) {
        let windows = [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification,
                       NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                       NSApplication.didHideNotification, NSApplication.didUnhideNotification]
            .map { NotificationCenter.default.publisher(for: $0).map { _ in () }.eraseToAnyPublisher() }
        // Ces annonces précèdent parfois le changement : le lire juste après.
        changes = Publishers.MergeMany(windows + [model.objectWillChange.map { _ in () }.eraseToAnyPublisher()])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
    }

    private func refresh() {
        var new: UpdateWait?
        if case .ready = state, isAutomatic?() == true { new = findWait?() }
        if new != wait { wait = new }
    }

    /// « 0.3 (66) », quand une mise à jour est prête.
    var readyVersion: String? { if case .ready(let version) = state { version } else { nil } }

    func start() {
        if Demo.hasUpdate {
            DispatchQueue.main.asyncAfter(deadline: .now() + (Demo.variant == 1 ? 3 : 0)) { self.state = .ready("\(Self.version) (\(Self.build + 1))") }
        }
        guard !Demo.isOn else { return }
        // Un minuteur de six heures s'arrêterait pendant la veille : comparer l'heure réelle, chaque minute.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 16) {
            self.removePrevious()
            self.tick()
        }
    }

    /// Vrai si cette app est une ancienne copie rangée par une mise à jour, que macOS a lancée à la place de celle d'Applications.
    var isOldCopy: Bool { Bundle.main.bundleURL.path.hasPrefix(folder.path + "/") }

    /// Jusqu'à la version 0.3 (13), le script laissait l'ancienne app dans ce dossier, et macOS pouvait la lancer.
    /// Appelé une fois le remplacement terminé : le script n'en a plus besoin.
    private func removePrevious() {
        guard !isOldCopy else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("precedente", isDirectory: true))
    }

    private func tick() {
        guard isAutomatic?() == true else { return }
        if staged != nil {
            if canRestart?() == true { install() }
        } else if Date() >= nextCheck {
            check()
        }
    }

    func check() {
        guard !Demo.isOn, state != .checking, staged == nil else { return }
        state = .checking
        nextCheck = Date().addingTimeInterval(6 * 3600)
        Task {
            do {
                if let found = try await self.fetch() {
                    self.staged = found
                    self.state = .ready(found.release.version + " (\(found.release.build))")
                    Log.write("mise à jour prête : \(found.release.version) (\(found.release.build))")
                } else {
                    self.state = .upToDate
                    Log.write("mise à jour : aucune nouvelle version")
                }
            } catch {
                let message = (error as? Failure)?.message ?? "Pas de réponse de GitHub. Vérifie ta connexion."
                self.state = .failed(message)
                // Au réveil, le réseau n'est pas toujours prêt : ne pas attendre six heures.
                if !(error is Failure) { self.nextCheck = Date().addingTimeInterval(15 * 60) }
                Log.write("mise à jour : \(message) \(error is Failure ? "" : error.localizedDescription)")
            }
        }
    }

    // MARK: Téléchargement

    private func fetch() async throws -> Staged? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let latest = URL(string: "https://api.github.com/repos/Rnj-t/presse-papiers-macos/releases/latest") else { return nil }
        var request = URLRequest(url: latest)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (answer, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil } // Aucune version publiée.
        guard status == 200 else { throw Failure(message: "GitHub a répondu par une erreur (\(status)).") }
        guard let release = Release(answer: answer) else { throw Failure(message: "La version publiée est illisible.") }
        let refused = (try? String(contentsOf: refusedFile, encoding: .utf8))
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard release.isUseful(current: Self.build, refused: refused) else { return nil }

        guard !isOldCopy else {
            throw Failure(message: "Cette app est une ancienne copie. Ouvre Presse-papiers depuis le dossier Applications.")
        }
        let current = Bundle.main.bundleURL
        let files = FileManager.default
        // Une app ouverte depuis Téléchargements tourne parfois dans une copie en lecture seule.
        guard files.isWritableFile(atPath: current.deletingLastPathComponent().path), files.isWritableFile(atPath: current.path) else {
            throw Failure(message: "Version \(release.version) disponible. Place l’app dans Applications pour qu’elle se mette à jour.")
        }

        let (zip, fileResponse) = try await session.download(from: release.download)
        defer { try? files.removeItem(at: zip) }
        guard (fileResponse as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: "Le téléchargement a échoué.") }
        let work = folder.appendingPathComponent("nouvelle", isDirectory: true)
        try? files.removeItem(at: work)
        try files.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try await Task.detached(priority: .utility) {
            guard try Data(contentsOf: zip).sha256 == release.sha256 else { throw Failure(message: "Le fichier téléchargé est abîmé.") }
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", zip.path, work.path]
            try unzip.run()
            unzip.waitUntilExit()
            let app = work.appendingPathComponent("Presse-papiers.app", isDirectory: true)
            guard unzip.terminationStatus == 0 else { throw Failure(message: "Le fichier téléchargé est illisible.") }
            try Self.verify(app, build: release.build)
            return Staged(app: app, folder: work, release: release)
        }.value
    }

    /// La nouvelle app doit porter la même signature que celle-ci. Une compilation locale, sans certificat, ne se met donc pas à jour.
    private nonisolated static func verify(_ app: URL, build: Int) throws {
        var own: SecCode?
        var ownStatic: SecStaticCode?
        var requirement: SecRequirement?
        var new: SecStaticCode?
        guard SecCodeCopySelf([], &own) == errSecSuccess, let own,
              SecCodeCopyStaticCode(own, [], &ownStatic) == errSecSuccess, let ownStatic,
              SecCodeCopyDesignatedRequirement(ownStatic, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &new) == errSecSuccess, let new else {
            throw Failure(message: "La signature n’a pas pu être lue.")
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(new, flags, requirement) == errSecSuccess else {
            throw Failure(message: "La nouvelle version n’a pas la même signature que celle-ci. Elle n’a pas été installée.")
        }
        // Une ancienne version, bien signée, ne doit pas passer pour une nouvelle.
        let plist = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        guard info?["CFBundleVersion"] as? String == String(build) else { throw Failure(message: "Le numéro de la nouvelle version est inattendu.") }
    }

    // MARK: Remplacement

    /// À la demande, depuis un panneau : une erreur ne doit pas passer inaperçue.
    func installNow() {
        install()
        if case .failed = state { showFailure?() }
    }

    /// Un script prend le relais : il attend la fermeture, remplace l'app, la relance, et remet l'ancienne en cas d'échec.
    func install() {
        guard let staged, !isInstalling else { return }
        do {
            try Self.verify(staged.app, build: staged.release.build)
            try Script.run("remplacer", [staged.app.path, folder.path, String(staged.release.build)])
            isInstalling = true
            Log.write("mise à jour vers \(staged.release.version) (\(staged.release.build))")
            NSApp.terminate(nil)
        } catch {
            self.staged = nil
            let message = (error as? Failure)?.message ?? error.localizedDescription
            state = .failed(message)
            Log.write("mise à jour : \(message)")
        }
    }
}
