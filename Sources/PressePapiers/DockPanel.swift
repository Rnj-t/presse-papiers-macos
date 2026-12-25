import AppKit
import Combine
import Noyau
import SwiftUI

@MainActor
final class DockState: ObservableObject {
    @Published var query = ""
    @Published var zoomed: Clip?
    @Published var copiedID: UUID?
    @Published private(set) var now = Date()

    func reset() {
        query = ""
        zoomed = nil
        copiedID = nil
        now = Date()
    }
}

/// Le panneau qui s'ouvre au-dessus de l'icône du Dock.
@MainActor
final class DockPanel {
    /// Bord transparent autour du verre, pour son ombre.
    static let margin: CGFloat = 26
    static let size = CGSize(width: 472, height: 804)
    private let state = DockState()
    private let panel: FloatingPanel
    private let model: AppModel
    /// Position du dernier affichage, pour le diagnostic.
    private(set) static var lastReport = "Panneau du Dock jamais ouvert."

    init(model: AppModel) {
        panel = FloatingPanel(size: Self.size, content: DockView(state: state, model: model))
        self.model = model
        panel.holdsOpen = { model.authenticating }
        panel.onKey = { [state, panel] event in
            guard event.keyCode == Key.escape else { return false }
            if state.zoomed != nil {
                state.zoomed = nil
            } else {
                panel.close()
                NSApp.hide(nil) // Rend la main à l'app précédente.
            }
            return true
        }
    }

    var onClose: (() -> Void)? { get { panel.onClose } set { panel.onClose = newValue } }
    var isVisible: Bool { panel.isVisible }
    func regainFocus() { panel.regainFocus() }

    func toggle() {
        if panel.isVisible {
            panel.close()
            return
        }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        state.reset()
        let size = Placement.fit(Self.size, in: screen.visibleFrame)
        let origin = Placement.besideDock(size: size, screen: screen.frame, visible: screen.visibleFrame, mouse: mouse, gap: 8 - Self.margin)
        let edge = Placement.dockEdge(screen: screen.frame, visible: screen.visibleFrame, mouse: mouse)
        Self.lastReport = "Dock : \(edge.rawValue). Pointeur \(Self.text(mouse)), panneau \(Self.text(origin)), écran \(screen.frame), zone visible \(screen.visibleFrame)."
        Log.write(Self.lastReport)
        panel.open(at: origin, size: size)
        model.unlock()
    }

    func close() { panel.close() }

    private static func text(_ point: CGPoint) -> String { "(\(Int(point.x)), \(Int(point.y)))" }
}

struct DockView: View {
    @ObservedObject var state: DockState
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.locked {
                LockView(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let clip = state.zoomed {
                zoom(clip)
            } else {
                list
            }
            Divider().padding(.horizontal, -18).padding(.bottom, 2)
            HStack(spacing: 8) {
                Button("Bibliothèque") { model.openLibrary?() }.buttonStyle(.pill)
                RoundButton(symbol: "slider.horizontal.3", label: "Réglages") { model.openSettings?() }
                Spacer(minLength: 0)
                if model.history.canUndo { Button("Annuler") { model.undo() }.buttonStyle(.pill) }
                if !model.stack.ids.isEmpty, !model.locked {
                    let count = model.stack.ids.count
                    Button(model.canPaste ? "Coller la pile (\(count))" : "Copier la pile (\(count))") { model.pasteStack() }
                        .buttonStyle(.pill(.prominent))
                        .help(model.canPaste ? "Coller dans \(model.targetName)" : "Puis coller avec ⌘V")
                }
            }
            .frame(height: 28)
        }
        .font(.system(size: 13))
        .padding(18)
        .glassCard(30, tint: 0.45)
        .padding(DockPanel.margin) // Place pour l'ombre du verre.
    }

    @ViewBuilder
    private var list: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            SearchField(text: $state.query, fontSize: 13, placeholder: "Rechercher")
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Color.fill, in: Capsule())
        Text("Un clic copie l’élément. Colle-le ensuite avec ⌘V.")
            .font(.system(size: 11)).foregroundStyle(Color.ink2).padding(.horizontal, 8)
        if model.paused { Notice(text: "En pause", button: "Reprendre") { model.paused = false } }
        if model.readDenied {
            Notice(text: "macOS refuse l’accès au presse-papiers.", button: "Autoriser…", action: SystemSettings.openPastePermission)
        }
        if !model.canPaste, !model.stack.ids.isEmpty {
            Notice(text: "Pour coller la pile, autorise Presse-papiers à contrôler \(model.targetName).", button: "Autoriser…",
                   action: SystemSettings.openPastePermission)
        }
        let search = SearchQuery(state.query)
        let sections = ClipSection.group(model.history.clips.filter { search.matches($0, now: state.now) }, now: state.now)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    Text(section.title)
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink2)
                        .padding(.init(top: 14, leading: 8, bottom: 10, trailing: 8))
                    ForEach(section.clips) { row($0) }
                }
                if sections.isEmpty {
                    Text(model.history.clips.isEmpty ? "Ton historique est vide. Copie quelque chose avec ⌘C." : "Aucun élément ne correspond.")
                        .foregroundStyle(Color.ink2).padding(8)
                }
            }
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity)
    }

    private func row(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            DockRow(clip: clip, model: model, now: state.now, query: SearchQuery(state.query), copied: state.copiedID == clip.id) { copy(clip) }
            if clip.kind == .image, !model.previewsHidden, let image = Thumbnails.image(clip, store: model.store, pixels: 700) {
                Button { state.zoomed = clip } label: {
                    Color.clear
                        .frame(height: 128)
                        .overlay { Image(nsImage: image).resizable().scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Color.black.opacity(0.65), in: Circle())
                                .padding(5)
                        }
                        .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.init(top: 0, leading: 54, bottom: 6, trailing: 8))
                .accessibilityLabel("Agrandir : \(clip.title)")
            }
        }
    }

    @ViewBuilder
    private func zoom(_ clip: Clip) -> some View {
        HStack {
            Button("Retour") { state.zoomed = nil }.buttonStyle(.pill)
            Spacer()
        }
        .overlay { Text("Aperçu").fontWeight(.semibold) }
        if let image = Thumbnails.image(clip, store: model.store, pixels: 1000) {
            Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Text("Image introuvable").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        ClipLabel(clip: clip, hidden: false, now: state.now)
        HStack {
            if let text = clip.imageText, !text.isEmpty { Button("Copier le texte") { model.copy(clip, as: .text(text)) } }
            Button { copy(clip) } label: { Text("Copier l’image").frame(maxWidth: .infinity) }
            Button { model.toggleInStack(clip) } label: {
                Text(model.stack.ids.contains(clip.id) ? "Retirer de la pile" : "Ajouter à la pile").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.pill)
    }

    private func copy(_ clip: Clip) {
        model.copy([clip])
        state.copiedID = clip.id
    }
}

/// Une copie sur une ligne : type, titre, puis heure et app d'origine. Au survol, le bouton de la pile prend leur place.
private struct DockRow: View {
    let clip: Clip
    @ObservedObject var model: AppModel
    let now: Date
    let query: SearchQuery
    let copied: Bool
    let copy: () -> Void
    @State private var hovered = false

    var body: some View {
        let stacked = model.stack.ids.contains(clip.id)
        let hidden = model.previewsHidden
        let showsStack = hovered || stacked
        let stackLabel = stacked ? "Retirer de la pile" : "Empiler"
        Button(action: copy) {
            HStack(spacing: 14) {
                ClipTile(clip: clip, store: model.store, hidden: hidden)
                VStack(alignment: .leading, spacing: 2) {
                    highlighted(hidden ? "••••••••••••" : clip.title, words: hidden ? [] : query.words).fontWeight(.medium)
                    if let note { highlighted(note, words: query.words).font(.system(size: 11)).foregroundStyle(Color.ink2) }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if copied {
                    Text("Copié").fontWeight(.medium).padding(.trailing, showsStack ? 32 : 0)
                } else {
                    HStack(spacing: 8) {
                        Text(When.short(for: clip.date, now: now, grouped: !clip.pinned)).font(.system(size: 11)).foregroundStyle(Color.ink2)
                        SourceIcon(clip: clip)
                    }
                    .fixedSize()
                    .frame(minWidth: 28, alignment: .trailing)
                    .opacity(showsStack ? 0 : 1)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 48)
            .background(Color.primary.opacity(hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(origin)
        .accessibilityHint(origin)
        .accessibilityAction(named: Text(stackLabel)) { model.toggleInStack(clip) }
        .overlay(alignment: .trailing) {
            Button { model.toggleInStack(clip) } label: {
                Image(systemName: "square.stack.3d.up")
                    .foregroundStyle(stacked ? Color.accentColor : Color.ink2)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(stacked ? 0.075 : 0), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(stackLabel)
            .accessibilityLabel(stackLabel)
            .padding(.trailing, 4)
            .opacity(showsStack ? 1 : 0)
        }
        .onHover { hovered = $0 }
    }

    private var origin: String { "\(clip.appName), \(When.label(for: clip.date, now: now))" }

    /// Deuxième ligne, seulement quand elle apprend quelque chose de plus que l'app et l'heure.
    private var note: String? {
        if clip.isSecret { return "Effacé après 30 secondes" }
        guard !model.previewsHidden, let line = query.imageLine(in: clip) else { return nil }
        return "Dans l’image : \(line)"
    }
}
