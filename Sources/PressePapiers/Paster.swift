import AppKit
import ApplicationServices
import Noyau

/// Écrit dans le presse-papiers, puis colle dans l'app visée en simulant ⌘V.
@MainActor
final class Paster {
    enum Access: Equatable {
        case allowed
        /// L'app visée n'est pas autorisée, ou l'autorisation n'a jamais été donnée.
        case refused
    }

    enum Outcome: Equatable {
        case pasted
        case notAuthorized
        case targetNotReady
    }

    /// Prévient les autres apps qu'il s'agit d'un mot de passe.
    private static let secretType = NSPasteboard.PasteboardType(ClipboardMark.secretType)
    private let board = NSPasteboard.general
    private let monitor: ClipboardMonitor
    private let store: HistoryFile
    /// Détail du dernier essai, affiché dans le diagnostic.
    private(set) var lastReport = "Aucun collage pour l’instant."

    init(monitor: ClipboardMonitor, store: HistoryFile) {
        self.monitor = monitor
        self.store = store
    }

    // MARK: Écriture

    @discardableResult
    func write(_ clip: Clip, as output: PasteFormat.Output) -> Bool {
        defer { monitor.ignoreCurrentContent() }
        switch output {
        case .text(let text):
            return write(text: text, isSecret: clip.isSecret)
        case .jpeg:
            guard let png = imageData(clip), let bitmap = NSBitmapImageRep(data: png),
                  let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return false }
            board.clearContents()
            return board.setData(jpeg, forType: NSPasteboard.PasteboardType("public.jpeg"))
        case .original:
            switch clip.kind {
            case .image:
                guard let png = imageData(clip) else { return false }
                board.clearContents()
                return board.setData(png, forType: .png)
            case .file:
                let urls = clip.paths.filter { FileManager.default.fileExists(atPath: $0) }.map { NSURL(fileURLWithPath: $0) }
                if urls.isEmpty { return write(text: clip.text) }
                board.clearContents()
                return board.writeObjects(urls)
            default:
                let item = NSPasteboardItem()
                item.setString(clip.text, forType: .string)
                if let rtf = clip.rtf { item.setData(rtf, forType: .rtf) }
                if let html = clip.html { item.setData(html, forType: .html) }
                if clip.isSecret { item.setString("", forType: Self.secretType) }
                board.clearContents()
                return board.writeObjects([item])
            }
        }
    }

    @discardableResult
    func write(text: String, isSecret: Bool = false) -> Bool {
        defer { monitor.ignoreCurrentContent() }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if isSecret { item.setString("", forType: Self.secretType) }
        board.clearContents()
        return board.writeObjects([item])
    }

    @discardableResult
    func write(files: [String]) -> Bool {
        defer { monitor.ignoreCurrentContent() }
        let urls = files.filter { FileManager.default.fileExists(atPath: $0) }.map { NSURL(fileURLWithPath: $0) }
        if urls.isEmpty { return write(text: files.joined(separator: "\n")) }
        board.clearContents()
        return board.writeObjects(urls)
    }

    private func imageData(_ clip: Clip) -> Data? {
        clip.imageFile.flatMap { try? Data(contentsOf: store.imageURL($0)) }
    }

    // MARK: Autorisation

    /// Depuis macOS 27.3, l'autorisation se donne app par app : `AXIsProcessTrusted` ne suffit plus.
    /// Lire un attribut de l'app visée dit si elle est autorisée. Avec « Demander d'abord », cette lecture
    /// affiche l'alerte de macOS : ne l'appeler qu'au moment de coller.
    func probe(_ target: NSRunningApplication) -> (access: Access, detail: String) {
        guard AXIsProcessTrusted() else { return (.refused, "AXIsProcessTrusted = non") }
        let element = AXUIElementCreateApplication(target.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        // Les autres erreurs viennent d'apps qui répondent mal à cette lecture, pas d'un refus : on tente le collage.
        return (error == .apiDisabled ? .refused : .allowed, "AXIsProcessTrusted = oui, lecture de l’app = \(error.rawValue)")
    }

    // MARK: Collage

    /// Colle ce qui est déjà dans le presse-papiers.
    func paste(into target: NSRunningApplication) async -> Outcome {
        let start = Date()
        let check = probe(target)
        let name = target.localizedName ?? "?"
        func report(_ outcome: Outcome, _ note: String) -> Outcome {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            lastReport = "\(name) : \(note) (\(ms) ms). \(check.detail), CGPreflightPostEventAccess = \(CGPreflightPostEventAccess() ? "oui" : "non")"
            Log.write("collage : " + lastReport)
            return outcome
        }
        guard check.access == .allowed else { return report(.notAuthorized, "non autorisée") }

        if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
            // Clic dans le Dock : c'est notre app qui est active, il faut d'abord rendre la main.
            NSApp.yieldActivation(to: target)
            target.activate(from: .current, options: [])
            var waited = 0
            while NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
                guard waited < 1000 else { return report(.targetNotReady, "n’est pas revenue au premier plan") }
                try? await Task.sleep(for: .milliseconds(20))
                waited += 20
                if waited == 300 { NSApp.hide(nil) }
            }
        }
        // Le temps que la fenêtre de l'app reprenne le clavier.
        try? await Task.sleep(for: .milliseconds(80))
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
            return report(.targetNotReady, "a perdu le premier plan")
        }
        sendCommandV()
        return report(.pasted, "⌘V envoyé")
    }

    private func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyV: CGKeyCode = 9 // Même touche en AZERTY et en QWERTY.
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
