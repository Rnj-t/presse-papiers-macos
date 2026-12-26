import AppKit
import Combine
import Noyau

/// Cherche les nouvelles versions publiées sur GitHub, les vérifie, puis remplace l'app quand elle ne sert pas.
@MainActor
final class Updater: ObservableObject {
    @Published private(set) var state = UpdateState.idle { didSet { refresh() } }
    /// Ce qui retient la mise à jour prête, qu'elle doive s'installer seule ou non.
    @Published private(set) var hold: UpdateWait?
    /// Ce qui retient la mise à jour prête. `nil` si rien n'est prêt, ou si elle va s'installer seule.
    @Published private(set) var wait: UpdateWait?
    /// Les nouveautés de la version en cours d'installation, ou qui vient de l'être.
    @Published private(set) var news: [String] = []
    /// La version qui vient de s'installer, jusqu'à ce que l'utilisateur en ait pris connaissance.
    @Published private(set) var installed: String?
    private var installedNews: [String] = []
    var findWait: (() -> UpdateWait?)?
    var openWindow: (() -> Void)?
    var closeWindow: (() -> Void)?
    private var changes: AnyCancellable?
    /// Faux tant qu'un redémarrage gênerait : fenêtre ouverte, pile remplie, pause en cours.
    var canRestart: (() -> Bool)?
    var isAutomatic: (() -> Bool)?

    private struct Failure: Error { let message: String }

    /// Suit les octets reçus. L'appel vient d'un fil quelconque.
    private final class Progress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: @Sendable (Int64) -> Void
        private var observation: NSKeyValueObservation?

        init(report: @escaping @Sendable (Int64) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived) { [report] task, _ in report(task.countOfBytesReceived) }
        }
    }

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
    private var refused: Int? {
        (try? String(contentsOf: refusedFile, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    /// Laissé par l'app avant de se remplacer.
    private var noteFile: URL { folder.appendingPathComponent("installation.json") }
    /// « Plus tard » : ne pas installer tout de suite après.
    private var postponedUntil = Date.distantPast

    static var version: String { info("CFBundleShortVersionString") ?? "?" }
    static var build: Int { info("CFBundleVersion").flatMap(Int.init) ?? 0 }
    /// « 0.3 (66) ».
    static var label: String { "\(version) (\(build))" }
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
        if case .ready = state { new = findWait?() }
        if new != hold { hold = new }
        let shown = isAutomatic?() == true ? new : nil
        if shown != wait { wait = shown }
    }

    /// « 0.3 (66) », quand une mise à jour est prête.
    var readyVersion: String? { if case .ready(let version) = state { version } else { nil } }

    func start() {
        if let shown = Demo.update {
            news = Demo.news
            state = shown
            if case .installed(let version) = shown { installed = version }
        }
        guard !Demo.isOn else { return }
        readNote()
        // Un minuteur de six heures s'arrêterait pendant la veille : comparer l'heure réelle, chaque minute.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 16) {
            self.removePrevious()
            // L'app tient depuis assez longtemps : le script ne la remplacera plus par la précédente.
            self.settleNote()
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
            if Date() >= postponedUntil, canRestart?() == true { install(asked: false) }
        } else if Date() >= nextCheck {
            check()
        }
    }

    func check() {
        guard !Demo.isOn, !state.isBusy, staged == nil else { return }
        state = .searching
        nextCheck = Date().addingTimeInterval(6 * 3600)
        Task {
            do {
                if let found = try await self.fetch() {
                    self.staged = found
                    self.state = .ready(found.release.label)
                    Log.write("mise à jour prête : \(found.release.label)")
                } else {
                    self.state = .upToDate
                    Log.write("mise à jour : aucune nouvelle version")
                }
            } catch {
                let message = (error as? Failure)?.message ?? "Pas de réponse de GitHub. Vérifie ta connexion."
                self.state = .failed(self.state.step ?? .search, message)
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

        news = release.news
        state = .downloading(release.label, received: 0, total: release.size)
        let progress = Progress { [weak self] bytes in Task { @MainActor in self?.received(bytes) } }
        let (zip, fileResponse) = try await session.download(from: release.download, delegate: progress)
        defer { try? files.removeItem(at: zip) }
        guard (fileResponse as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(message: "Le téléchargement a échoué.") }
        if case .downloading(_, let received, _) = state { Log.write("mise à jour : \(received) octets suivis pendant le téléchargement") }
        state = .verifying(release.label)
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

    /// Les annonces arrivent parfois dans le désordre, et bien plus souvent que l'écran n'en a besoin.
    private func received(_ bytes: Int64) {
        guard case .downloading(let version, let shown, let total) = state, bytes >= total || bytes - shown > total / 100, bytes > shown else { return }
        state = .downloading(version, received: bytes, total: total)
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

    /// À la demande : la fenêtre montre le redémarrage, ou l'erreur.
    func installNow() {
        openWindow?()
        install(asked: true)
    }

    /// Un script prend le relais : il attend la fermeture, remplace l'app, la relance, et remet l'ancienne en cas d'échec.
    private func install(asked: Bool) {
        guard let staged, !isInstalling else { return }
        do {
            try Self.verify(staged.app, build: staged.release.build)
            writeNote(UpdateNote(version: staged.release.version, build: staged.release.build, news: staged.release.news, asked: asked))
            try Script.run("remplacer", [staged.app.path, folder.path, String(staged.release.build)])
            isInstalling = true
            state = .restarting(staged.release.label)
            Log.write("mise à jour vers \(staged.release.label)")
            // Le temps de lire que l'app va se rouvrir.
            DispatchQueue.main.asyncAfter(deadline: .now() + (asked ? 1.2 : 0)) { NSApp.terminate(nil) }
        } catch {
            self.staged = nil
            removeNote()
            let message = (error as? Failure)?.message ?? error.localizedDescription
            state = .failed(.restart, message)
            Log.write("mise à jour : \(message)")
        }
    }

    /// « Plus tard » : la mise à jour prête attend au moins une heure.
    func postpone() {
        postponedUntil = Date().addingTimeInterval(3600)
        closeWindow?()
    }

    // MARK: Après le redémarrage

    private func writeNote(_ note: UpdateNote) {
        // Sans cette note, la mise à jour s'installe quand même : elle n'est seulement pas annoncée.
        do { try JSONEncoder().encode(note).write(to: noteFile, options: .atomic) } catch {
            Log.write("mise à jour : note non écrite, \((error as NSError).code)")
        }
    }

    private func removeNote() { try? FileManager.default.removeItem(at: noteFile) }

    private func readNote() {
        guard !isOldCopy, let data = try? Data(contentsOf: noteFile) else { return }
        guard let note = try? JSONDecoder().decode(UpdateNote.self, from: data), let outcome = note.outcome(current: Self.build, refused: refused) else {
            removeNote()
            return
        }
        // Laisser le temps de lire : une recherche changerait ce que la fenêtre affiche.
        nextCheck = Date().addingTimeInterval(3600)
        news = note.news
        state = outcome
        if case .installed(let version) = outcome {
            installed = version
            installedNews = note.news
            Log.write("mise à jour installée : \(version)")
        } else {
            removeNote()
            Log.write("mise à jour non installée : \(note.label)")
        }
        if note.asked { DispatchQueue.main.async { self.openWindow?() } }
    }

    /// L'annonce reste jusqu'à ce qu'elle soit vue, mais la fenêtre ne s'ouvre qu'une fois.
    private func settleNote() {
        guard installed != nil, let data = try? Data(contentsOf: noteFile), var note = try? JSONDecoder().decode(UpdateNote.self, from: data), note.asked else { return }
        note.asked = false
        writeNote(note)
    }

    /// Montre les nouveautés de la version installée.
    func showNews() {
        if let installed, !state.isBusy, staged == nil {
            if !Demo.isOn { news = installedNews }
            state = .installed(installed)
        }
        openWindow?()
    }

    /// L'annonce a été vue.
    func dismissNews() {
        installed = nil
        if !isInstalling { removeNote() }
    }

    func windowClosed() {
        switch state {
        case .installed:
            dismissNews()
            state = .idle
        case .rolledBack: state = .idle
        default: break
        }
    }
}
