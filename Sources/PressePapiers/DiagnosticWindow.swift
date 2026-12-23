import AppKit
import Combine
import SwiftUI

/// Vérifie sur le Mac les trois points que la maquette ne pouvait pas tester :
/// lecture du presse-papiers, collage dans une autre app, position au-dessus du Dock.
@MainActor
final class DiagnosticWindow {
    private let state: DiagnosticState
    private var window: NSWindow?
    var hotKeyAvailable = true { didSet { state.hotKeyAvailable = hotKeyAvailable } }

    init(model: AppModel) { state = DiagnosticState(model: model) }

    func show() {
        state.refresh()
        if window == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 560), styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
            window.title = "Diagnostic"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: DiagnosticView(state: state))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func dockWasClicked() { state.refresh() }
}

@MainActor
final class DiagnosticState: ObservableObject {
    @Published private(set) var clipboard = ""
    @Published private(set) var permission = ""
    @Published private(set) var paste = ""
    @Published private(set) var dock = ""
    @Published private(set) var countdown = 0
    var hotKeyAvailable = true
    let model: AppModel

    init(model: AppModel) { self.model = model }

    func refresh() {
        let access = switch NSPasteboard.general.accessBehavior {
        case .default: "par défaut (jamais demandé)"
        case .ask: "macOS demande à chaque lecture"
        case .alwaysAllow: "toujours autorisé"
        case .alwaysDeny: "toujours refusé"
        @unknown default: "inconnu"
        }
        clipboard = "Accès : \(access). \(model.history.clips.count) copies dans l’historique."
        permission = AXIsProcessTrusted()
            ? "macOS a donné une autorisation, au moins pour certaines apps."
            : "Aucune autorisation : l’app peut copier, mais pas coller."
        paste = model.paster.lastReport
        dock = DockPanel.lastReport
    }

    /// Laisse le temps de cliquer dans un document, puis colle une phrase d'essai.
    func testPaste() {
        guard countdown == 0 else { return }
        countdown = 5
        Task {
            while countdown > 0 {
                try? await Task.sleep(for: .seconds(1))
                countdown -= 1
            }
            if let target = model.target {
                model.paster.write(text: "Essai de Presse-papiers")
                _ = await model.paster.paste(into: target)
            }
            refresh()
        }
    }

    func copyReport() {
        model.paster.write(text: """
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Presse-papiers : \(clipboard)
        Autorisation : \(permission)
        Collage : \(paste)
        Dock : \(dock)
        Raccourci ⇧⌘V : \(hotKeyAvailable ? "disponible" : "déjà pris par une autre app")
        """)
    }
}

struct DiagnosticView: View {
    @ObservedObject var state: DiagnosticState

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            item("1. Enregistrer les copies", state.clipboard,
                 "Copie un texte dans une autre app, puis clique sur Actualiser. Le nombre de copies doit augmenter, sans alerte de macOS.") {
                Button("Actualiser") { state.refresh() }
            }
            item("2. Coller dans une autre app", state.permission + "\n" + state.paste,
                 "Clique sur Essayer, puis dans un document Notes. Une phrase d’essai s’y colle après 5 secondes.") {
                Button("Autoriser…", action: SystemSettings.openPastePermission)
                Button(state.countdown > 0 ? "Collage dans \(state.countdown) s" : "Essayer") { state.testPaste() }
                    .disabled(state.countdown > 0)
            }
            item("3. S’ouvrir au-dessus du Dock", state.dock,
                 "Clique sur l’icône dans le Dock. Le panneau doit s’ouvrir juste au-dessus.") { EmptyView() }
            Text(state.hotKeyAvailable ? "Raccourci ⇧⌘V : disponible." : "Raccourci ⇧⌘V : déjà pris par une autre app.")
            Spacer(minLength: 0)
            Button("Copier le rapport") { state.copyReport() }
                .buttonStyle(.borderedProminent)
        }
        .buttonBorderShape(.capsule)
        .padding(24)
        .frame(width: 560, height: 560, alignment: .topLeading)
    }

    private func item(_ title: String, _ result: String, _ help: String, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(help).foregroundStyle(.secondary)
            Text(result).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            HStack { buttons() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
