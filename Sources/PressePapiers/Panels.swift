import AppKit
import Noyau
import SwiftUI

/// Panneau flottant sans barre de titre, qui prend le clavier.
final class FloatingPanel: NSPanel {
    /// Renvoie vrai si la touche a été traitée.
    var onKey: ((NSEvent) -> Bool)?
    var onClose: (() -> Void)?
    /// Vrai tant que le panneau doit rester ouvert sans le clavier, par exemple pendant Touch ID.
    var holdsOpen: (() -> Bool)?
    private var monitor: Any?

    init(size: CGSize, content: some View) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // Le verre dessine déjà son ombre.
        level = .popUpMenu
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let hosting = NSHostingView(rootView: content.frame(maxWidth: .infinity, maxHeight: .infinity))
        hosting.sizingOptions = [] // Sinon, le contenu agrandit la fenêtre au-delà de l'écran.
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }

    func open(at origin: CGPoint, size: CGSize) {
        setFrame(CGRect(origin: origin, size: size), display: true)
        makeKeyAndOrderFront(nil)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self else { return event }
            return self.onKey?(event) == true || self.editing(event) ? nil : event
        }
    }

    override func close() {
        guard isVisible else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        orderOut(nil)
        onClose?()
    }

    /// Reprend le clavier après Touch ID.
    func regainFocus() { if isVisible { makeKeyAndOrderFront(nil) } }

    /// Un clic ailleurs ferme le panneau.
    override func resignKey() {
        super.resignKey()
        if holdsOpen?() != true { close() }
    }

    /// Le panneau rapide s'ouvre sans activer l'app : ses raccourcis d'édition ne passent pas par le menu.
    private func editing(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else { return false }
        let action: Selector? = switch event.charactersIgnoringModifiers {
        case "a": #selector(NSText.selectAll(_:))
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "z": Selector(("undo:"))
        default: nil
        }
        return action.map { NSApp.sendAction($0, to: nil, from: self) } ?? false
    }

    /// Vrai si du texte est sélectionné dans le champ de recherche.
    var hasTextSelection: Bool { ((firstResponder as? NSTextView)?.selectedRange().length ?? 0) > 0 }
}

enum Key {
    static let returnKey: UInt16 = 36, enter: UInt16 = 76, escape: UInt16 = 53, delete: UInt16 = 51
    static let down: UInt16 = 125, up: UInt16 = 126
    /// Touches 1 à 9 par position : en AZERTY, elles donnent « & é " » et non des chiffres.
    static let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
}
