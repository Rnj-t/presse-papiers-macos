import AppKit
import Noyau

/// Surveille le presse-papiers. macOS ne prévient pas des copies : il faut comparer un compteur.
@MainActor
final class ClipboardMonitor {
    /// Contenu lu, avant son entrée dans l'historique.
    struct Capture {
        var clip: Clip
        /// Image à écrire dans un fichier si la copie est gardée.
        var png: Data?
        /// Copie marquée confidentielle, par exemple par un gestionnaire de mots de passe.
        var isSecret = false
    }

    enum Event {
        case captured(Capture)
        case skipped(String)
        /// macOS refuse la lecture du presse-papiers.
        case denied
    }

    var onEvent: ((Event) -> Void)?
    private let board = NSPasteboard.general
    private var lastCount: Int
    /// Lectures sans résultat de la copie en cours.
    private var emptyReads = 0
    private var timer: Timer?

    /// Copie remarquée mais pas encore lue, et les apps d'où elle a pu venir.
    private var pending: Int?
    private var origins: Set<String> = []
    /// L'app au premier plan au contrôle précédent.
    private var lastFront: String?

    static let maxBytes = 50_000_000
    /// Le temps que l'autre app finisse d'écrire : certaines ajoutent la marque confidentielle après le texte.
    static let settling = 0.15
    var preferences: () -> Preferences = { Preferences() }

    init() { lastCount = NSPasteboard.general.changeCount }

    func start() {
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// À appeler après une écriture par l'app elle-même, pour ne pas l'enregistrer comme une copie.
    func ignoreCurrentContent() {
        forget(board.changeCount)
    }

    private func check() {
        let app = NSWorkspace.shared.frontmostApplication
        defer { lastFront = app?.bundleIdentifier }
        let count = board.changeCount
        guard count != lastCount else { return }
        if board.accessBehavior == .alwaysDeny {
            forget(count)
            onEvent?(.denied)
            return
        }
        // La copie date d'avant ce contrôle : l'app quittée juste après compte aussi.
        origins.formUnion([lastFront, app?.bundleIdentifier].compactMap { $0 })
        guard pending == count else {
            pending = count
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.settling) { [weak self] in self?.check() }
            return
        }
        let types = currentTypes
        if types.contains(ClipboardMark.sourceType), let source = board.string(forType: .init(ClipboardMark.sourceType)) { origins.insert(source) }
        if origins.contains(where: preferences().excludes) { return skip(count, "app exclue") }
        if ClipboardMark(types: types) == .passing { return skip(count, "contenu de passage") }
        if ClipboardMark(types: types) == .secret, !preferences().keepsSecrets { return skip(count, "contenu confidentiel") }
        // Sans types, la copie n'est pas encore écrite : la lire maintenant pourrait manquer sa marque confidentielle.
        if !types.isEmpty, var capture = read(appName: app?.localizedName ?? "App inconnue") {
            // Le contenu ou ses marques ont changé pendant la lecture : tout relire au prochain passage.
            guard board.changeCount == count, currentTypes == types else { return }
            capture.isSecret = ClipboardMark(types: types) == .secret
            capture.clip.appID = app?.bundleIdentifier
            forget(count)
            onEvent?(.captured(capture))
        } else if emptyReads < 3 {
            // Le compteur change dès que l'autre app vide le presse-papiers, avant qu'elle écrive : relire au prochain passage.
            emptyReads += 1
        } else {
            skip(count, "contenu vide, trop lourd ou non pris en charge")
        }
    }

    private var currentTypes: Set<String> { Set((board.types ?? []).map(\.rawValue)) }

    private func skip(_ count: Int, _ reason: String) {
        forget(count)
        onEvent?(.skipped(reason))
    }

    /// La copie `count` est traitée.
    private func forget(_ count: Int) {
        lastCount = count
        pending = nil
        origins = []
        emptyReads = 0
    }

    private func read(appName: String) -> Capture? {
        let now = Date()
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty,
           let clip = Clip.from(paths: urls.map { $0.path }, appName: appName, date: now) {
            return Capture(clip: clip)
        }
        // Le texte passe avant l'image : Word ou Excel ajoutent une image de ce qui est copié.
        if let text = board.string(forType: .string), text.utf8.count < Self.maxBytes {
            let small: (Data?) -> Data? = { $0.flatMap { $0.count < 2_000_000 ? $0 : nil } }
            if let clip = Clip.from(text: text, rtf: small(board.data(forType: .rtf)), html: small(board.data(forType: .html)),
                                    appName: appName, date: now) {
                return Capture(clip: clip)
            }
        }
        guard let data = board.data(forType: .png) ?? board.data(forType: .tiff), data.count < Self.maxBytes,
              let bitmap = NSBitmapImageRep(data: data) else { return nil }
        let png = board.data(forType: .png) ?? bitmap.representation(using: .png, properties: [:])
        guard let png else { return nil }
        let clip = Clip(kind: .image, title: "Image \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)", appName: appName,
                        date: now, fingerprint: "i:" + png.sha256)
        return Capture(clip: clip, png: png)
    }
}
