import AppKit
import Combine
import Noyau
import SwiftUI

/// L'icône de la barre des menus et son panneau.
@MainActor
final class MenuBar {
    static let margin: CGFloat = 24
    static let width: CGFloat = 352
    static let size = CGSize(width: width + 2 * margin, height: 740)
    private let model: AppModel
    private let state = DockState()
    let panel: FloatingPanel
    private var item: NSStatusItem?
    private var closedAt = Date.distantPast
    private var observer: AnyCancellable?

    init(model: AppModel, updater: Updater) {
        self.model = model
        panel = FloatingPanel(size: Self.size, content: MenuBarView(state: state, model: model, updater: updater).frame(maxHeight: .infinity, alignment: .top))
        panel.holdsOpen = { model.authenticating }
        panel.onKey = { [weak self] event in self?.handle(event) ?? false }
        observer = model.$paused.sink { [weak self] in self?.item?.button?.appearsDisabled = $0 }
    }

    /// À appeler à la fermeture du panneau.
    func didClose() { closedAt = Date() }

    func setVisible(_ visible: Bool) {
        if !visible {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
        } else if item == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "Presse-papiers")
            item.button?.appearsDisabled = model.paused
            item.button?.target = self
            item.button?.action = #selector(toggle)
            self.item = item
        }
    }

    @objc func toggle() {
        if panel.isVisible {
            panel.close()
            return
        }
        // Le clic sur l'icône vient de fermer le panneau : ne pas le rouvrir aussitôt.
        guard Date().timeIntervalSince(closedAt) > 0.3, let button = item?.button, let window = button.window,
              let screen = window.screen ?? NSScreen.main else { return }
        state.reset()
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let size = Placement.fit(Self.size, in: screen.visibleFrame)
        let x = min(max(icon.midX - size.width / 2, screen.visibleFrame.minX - Self.margin + 8), screen.visibleFrame.maxX - size.width + Self.margin - 8)
        panel.open(at: CGPoint(x: x, y: screen.visibleFrame.maxY - 6 + Self.margin - size.height), size: size)
        model.unlock()
    }

    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = Shortcut.Modifiers(event.modifierFlags)
        if modifiers.isEmpty, event.keyCode == Key.escape {
            panel.close()
            return true
        }
        guard modifiers == .command else { return false }
        if event.charactersIgnoringModifiers == "," {
            model.openSettings?()
            return true
        }
        guard !model.locked else { return false }
        if event.charactersIgnoringModifiers == "z", model.history.canUndo {
            model.undo()
            return true
        }
        let numbered = model.history.numbered
        guard model.prefs.usesNumbers, let index = Key.digits.firstIndex(of: event.keyCode), numbered.indices.contains(index) else { return false }
        state.copy(numbered[index], with: model)
        return true
    }
}

struct MenuBarView: View {
    @ObservedObject var state: DockState
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    private var status: String {
        if !model.message.isEmpty { return model.message }
        if model.paused { return "En pause, rien n’est enregistré" }
        return model.ignoreNext ? "La prochaine copie sera ignorée" : "Enregistre tes copies"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { !model.paused }, set: { model.paused = !$0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Presse-papiers").fontWeight(.semibold)
                    Text(status).font(.system(size: 11)).foregroundStyle(Color.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .tint(.accentColor)
            .padding(.horizontal, 12)
            .frame(height: 50)
            line
            if model.locked {
                LockView(model: model)
            } else {
                recent
                line
                MenuRow(title: "Ignorer la prochaine copie", key: model.prefs.label(.ignoreNext), checked: model.ignoreNext) { model.ignoreNext.toggle() }
                HStack(spacing: 4) {
                    Text("Effacer depuis").fixedSize().padding(.leading, 22)
                    Spacer(minLength: 0)
                    ForEach([5, 15, 30], id: \.self) { minutes in
                        Button("\(minutes) min") { model.clear(lastMinutes: minutes) }
                            .buttonStyle(.pill(size: .small))
                            .fixedSize()
                            .accessibilityLabel("Effacer les \(minutes) dernières minutes")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                if model.history.canUndo { MenuRow(title: "Annuler l’effacement", key: "⌘Z") { model.undo() } }
            }
            if updater.wait?.allowsInstall == true, let version = updater.readyVersion {
                line
                MenuRow(title: "Installer la mise à jour", key: version) { updater.installNow() }
            } else if case .downloading = updater.state {
                line
                MenuRow(title: "Téléchargement de la mise à jour", key: "\(Int(updater.state.fraction * 100)) %", height: 44, progress: updater.state.fraction) {
                    updater.openWindow?()
                }
            }
            line
            MenuRow(title: "Ouvrir le panneau rapide", key: model.prefs.label(.quickPanel)) { model.openQuickPanel?() }
            MenuRow(title: "Bibliothèque", key: model.prefs.label(.library)) { model.openLibrary?() }
            MenuRow(title: "Réglages…", key: "⌘,") { model.openSettings?() }
            line
            MenuRow(title: "Version", key: Updater.label) { updater.openWindow?() }
        }
        .font(.system(size: 13))
        .padding(8)
        .frame(width: MenuBar.width)
        .glassCard(20)
        .padding(MenuBar.margin)
    }

    private var line: some View { Divider().padding(.horizontal, 12).padding(.vertical, 7) }

    @ViewBuilder
    private var recent: some View {
        let clips = Array(model.history.numbered.prefix(6))
        Text(clips.isEmpty ? "Ton historique est vide" : "Copies récentes, un clic copie")
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink2)
            .padding(.init(top: 6, leading: 12, bottom: 8, trailing: 12))
        ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
            MenuRow(title: model.previewsHidden ? "••••••••••••" : clip.title,
                    key: state.feedback?.id == clip.id ? (state.feedback?.found == true ? "Copié" : "Introuvable") : model.prefs.usesNumbers ? "⌘\(index + 1)" : "", height: 40,
                    tile: ClipTile(clip: clip, store: model.store, hidden: model.previewsHidden, side: 26, plain: true)) {
                state.copy(clip, with: model)
            }
        }
    }
}

/// Ligne de menu, surlignée au survol comme dans un menu du système.
private struct MenuRow: View {
    let title: String
    var key = ""
    var checked = false
    var height: CGFloat = 28
    var tile: ClipTile?
    /// De 0 à 1, sous le titre.
    var progress: Double?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: tile == nil ? 8 : 12) {
                if let tile { tile } else {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).frame(width: 14).opacity(checked ? 1 : 0)
                }
                Text(title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(key).foregroundStyle(hovered ? Color.white : Color.ink2)
            }
            .foregroundStyle(hovered ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.bottom, progress == nil ? 0 : 14)
            .frame(height: height)
            .background(hovered ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottom) {
                if let progress {
                    ProgressView(value: progress).progressViewStyle(.linear).tint(hovered ? Color.white : Color.accentColor)
                        .frame(height: 6)
                        .padding(.init(top: 0, leading: 34, bottom: 8, trailing: 12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}
