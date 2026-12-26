import Accessibility
import AppKit
import Combine
import Noyau
import SwiftUI

@MainActor
final class DockState: ObservableObject {
    @Published var query = ""
    @Published var zoomed: Clip?
    @Published private(set) var feedback: CopyFeedback?
    @Published private(set) var now = Date()
    /// Change à chaque ouverture, pour revenir en bas de la liste.
    @Published private(set) var openings = 0
    private var feedbackTask: Task<Void, Never>?

    func reset() {
        query = ""
        zoomed = nil
        feedbackTask?.cancel()
        feedback = nil
        now = Date()
        openings += 1
    }

    /// Copie, puis le confirme brièvement à l'endroit du clic.
    func copy(_ clip: Clip, with model: AppModel) {
        let new = CopyFeedback(id: clip.id, found: model.copy(clip, as: model.defaultOutput(clip)))
        feedback = new
        AccessibilityNotification.Announcement(new.text).post()
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { self?.feedback = nil }
        }
    }
}

/// Résultat d'un clic sur une copie.
struct CopyFeedback: Equatable {
    let id: UUID
    let found: Bool

    var text: String { found ? "Copié" : "Contenu introuvable" }
    var symbol: String { found ? "checkmark" : "exclamationmark" }
}

/// Le panneau qui s'ouvre au-dessus de l'icône du Dock.
@MainActor
final class DockPanel {
    /// Bord transparent autour du verre, pour son ombre.
    static let margin: CGFloat = 26
    static let size = CGSize(width: 472, height: 794)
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
            bar
            line.padding(.top, 2)
            if model.locked {
                LockView(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let clip = state.zoomed {
                zoom(clip)
            } else {
                list
            }
        }
        .font(.system(size: 13))
        .padding(18)
        .glassCard(30)
        .padding(DockPanel.margin) // Place pour l'ombre du verre.
    }

    /// Trait d'un bord à l'autre du panneau.
    private var line: some View { Divider().padding(.horizontal, -18) }

    private var bar: some View {
        HStack(spacing: 8) {
            Button("Bibliothèque") { model.openLibrary?() }.buttonStyle(.pill)
            RoundButton(symbol: "slider.horizontal.3", label: "Réglages") { model.openSettings?() }
            Spacer(minLength: 0)
            if model.history.canUndo { Button("Annuler") { model.undo() }.buttonStyle(.pill) }
            if !model.locked {
                let count = model.stack.ids.count
                if count > 0 {
                    Button(model.canPaste ? "Coller la pile (\(count))" : "Copier la pile (\(count))") { model.pasteStack() }
                        .buttonStyle(.pill(.prominent))
                        .help(model.canPaste ? "Coller dans \(model.targetName)" : "Puis coller avec ⌘V")
                } else if !model.history.canUndo {
                    Text("Un clic copie, ⌘V colle").font(.system(size: 11)).foregroundStyle(Color.ink2).lineLimit(1)
                }
            }
        }
        .frame(height: 28)
    }

    /// De haut en bas : copies précédentes, épinglés, dernière copie et recherche. Le plus récent est près du Dock.
    @ViewBuilder
    private var list: some View {
        if model.paused { Notice(text: "En pause", button: "Reprendre") { model.paused = false } }
        if model.readDenied {
            Notice(text: "macOS refuse l’accès au presse-papiers.", button: "Autoriser…", action: SystemSettings.openPastePermission)
        }
        if !model.canPaste, !model.stack.ids.isEmpty {
            Notice(text: "Pour coller la pile, autorise Presse-papiers à contrôler \(model.targetName).", button: "Autoriser…",
                   action: SystemSettings.openPastePermission)
        }
        let search = SearchQuery(state.query)
        let found = model.history.clips.filter { search.matches($0, now: state.now) }
        let recent = found.filter { !$0.pinned }
        let pins = found.filter(\.pinned)
        previous(Array(recent.dropFirst()), query: search, isEmpty: state.query.isEmpty ? recent.isEmpty : found.isEmpty)
        if !pins.isEmpty {
            line
            pinned(pins)
        }
        if let first = recent.first {
            line
            DockLatest(clip: first, isLatest: first.id == model.history.clips.first(where: { !$0.pinned })?.id, model: model, now: state.now,
                       query: search, feedback: feedback(first), copy: { copy(first) }, zoom: { state.zoomed = first })
        }
        SearchField(text: $state.query, fontSize: 13, placeholder: "Rechercher", framed: true)
    }

    private static let bottom = "bas"

    private func previous(_ clips: [Clip], query: SearchQuery, isEmpty: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ClipSection.group(clips, now: state.now).reversed()) { section in
                        SectionTitle(section.title).padding(.init(top: 12, leading: 8, bottom: 6, trailing: 8))
                        ForEach(section.clips.reversed()) { clip in
                            DockRow(clip: clip, model: model, now: state.now, query: query, feedback: feedback(clip),
                                    copy: { copy(clip) }, zoom: { state.zoomed = clip })
                            if clip.id != section.clips.first?.id {
                                Divider().padding(.init(top: 2, leading: 54, bottom: 2, trailing: 8))
                            }
                        }
                    }
                    if isEmpty {
                        Text(emptyText).foregroundStyle(Color.ink2).padding(8)
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
            .task {
                // La hauteur des lignes pas encore affichées est estimée : sans ce rappel, la dernière serait coupée.
                proxy.scrollTo(Self.bottom, anchor: .bottom)
                try? await Task.sleep(for: .milliseconds(60))
                proxy.scrollTo(Self.bottom, anchor: .bottom)
            }
        }
        .id("\(state.openings) \(state.query)") // Une nouvelle liste repart du bas.
    }

    private var emptyText: String {
        if model.history.clips.isEmpty { return "Ton historique est vide. Copie quelque chose avec ⌘C." }
        return state.query.isEmpty ? "Aucune copie récente." : "Aucun élément ne correspond."
    }

    private func pinned(_ clips: [Clip]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle("Épinglés").padding(.horizontal, 8)
            if clips.count > 2 {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) { ForEach(clips) { pin($0, isLast: $0.id == clips.last?.id).frame(width: 176) } }
                }
                .scrollIndicators(.never)
                .frame(height: 48)
            } else {
                HStack(spacing: 0) {
                    ForEach(clips) { clip in
                        let isLast = clip.id == clips.last?.id
                        pin(clip, isLast: isLast).frame(maxWidth: isLast ? .infinity : 150)
                    }
                }
            }
        }
    }

    private func pin(_ clip: Clip, isLast: Bool) -> some View {
        DockPin(clip: clip, model: model, now: state.now, feedback: feedback(clip)) { copy(clip) }
            .overlay(alignment: .trailing) { if !isLast { Rectangle().fill(.separator).frame(width: 1, height: 20) } }
    }

    private func feedback(_ clip: Clip) -> CopyFeedback? { state.feedback?.id == clip.id ? state.feedback : nil }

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
            Button { copy(clip) } label: {
                Text(feedback(clip).map { $0.found ? "Image copiée" : $0.text } ?? "Copier l’image").frame(maxWidth: .infinity)
            }
            Button { model.toggleInStack(clip) } label: {
                Text(model.stack.ids.contains(clip.id) ? "Retirer de la pile" : "Ajouter à la pile").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.pill)
    }

    private func copy(_ clip: Clip) {
        state.copy(clip, with: model)
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink2) }
}

/// La case du type de contenu. Juste après un clic, une coche prend sa place, sans rien déplacer.
private struct DockTile: View {
    let clip: Clip
    @ObservedObject var model: AppModel
    let feedback: CopyFeedback?

    var body: some View {
        ClipTile(clip: clip, store: model.store, hidden: model.previewsHidden)
            .opacity(feedback == nil ? 1 : 0)
            .overlay {
                Image(systemName: feedback?.symbol ?? "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(Color.fill, in: RoundedRectangle(cornerRadius: 8))
                    .opacity(feedback == nil ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .animation(.easeOut(duration: 0.15), value: feedback)
    }
}

/// Bouton de la pile, montré au survol ou quand la copie est déjà empilée.
private struct StackButton: View {
    let clip: Clip
    @ObservedObject var model: AppModel
    let hovered: Bool

    var body: some View {
        let stacked = model.stack.ids.contains(clip.id)
        Button { model.toggleInStack(clip) } label: {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(stacked ? Color.accentColor : Color.ink2)
                .frame(width: 28, height: 28)
                .background(Color.fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(stacked ? "Retirer de la pile" : "Empiler")
        .accessibilityLabel(stacked ? "Retirer de la pile" : "Empiler")
        .opacity(hovered || stacked ? 1 : 0)
    }
}

/// L'image copiée, à agrandir d'un clic.
private struct DockPicture: View {
    let image: NSImage
    let title: String
    let zoom: () -> Void

    var body: some View {
        Button(action: zoom) {
            Color.clear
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
        .help("Agrandir")
        .accessibilityLabel("Agrandir : \(title)")
    }
}

@MainActor
private func dockImage(_ clip: Clip, _ model: AppModel) -> NSImage? {
    guard clip.kind == .image, !model.previewsHidden else { return nil }
    return Thumbnails.image(clip, store: model.store, pixels: 700)
}

/// Une copie précédente : type, titre, puis app d'origine et heure en dessous. Une image a son aperçu entre les deux.
private struct DockRow: View {
    let clip: Clip
    @ObservedObject var model: AppModel
    let now: Date
    let query: SearchQuery
    let feedback: CopyFeedback?
    let copy: () -> Void
    let zoom: () -> Void
    @State private var hovered = false

    var body: some View {
        let hidden = model.previewsHidden
        let image = dockImage(clip, model)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: copy) {
                HStack(spacing: 14) {
                    DockTile(clip: clip, model: model, feedback: feedback)
                    VStack(alignment: .leading, spacing: 4) {
                        highlighted(hidden ? "••••••••••••" : clip.title, words: hidden ? [] : query.words).fontWeight(.medium).lineLimit(1)
                        if image == nil { origin }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.init(top: 9, leading: 8, bottom: 9, trailing: 40))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copier")
            .accessibilityAction(named: Text("Empiler ou retirer de la pile")) { model.toggleInStack(clip) }
            if let image {
                DockPicture(image: image, title: clip.title, zoom: zoom)
                    .frame(height: 134)
                    .padding(.init(top: 0, leading: 54, bottom: 0, trailing: 8))
                origin
                    .padding(.init(top: 9, leading: 54, bottom: 10, trailing: 8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: copy)
            }
        }
        .background(Color.primary.opacity(hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) { StackButton(clip: clip, model: model, hovered: hovered).padding(.init(top: 12, leading: 0, bottom: 0, trailing: 6)) }
        .onHover { hovered = $0 }
    }

    /// « Copié » prend la place de l'app et de l'heure, dans la même police : la ligne garde sa hauteur.
    private var origin: some View {
        HStack(spacing: 6) {
            SourceIcon(clip: clip)
            if let feedback {
                Text(feedback.text).font(.system(size: 11)).lineLimit(1)
            } else {
                ClipOrigin(clip: clip, now: now, query: model.previewsHidden ? SearchQuery("") : query)
            }
        }
        .foregroundStyle(Color.ink2)
    }
}

/// Un élément épinglé, dans la rangée au-dessus de la dernière copie.
private struct DockPin: View {
    let clip: Clip
    @ObservedObject var model: AppModel
    let now: Date
    let feedback: CopyFeedback?
    let copy: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: copy) {
            HStack(spacing: 9) {
                DockTile(clip: clip, model: model, feedback: feedback)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.previewsHidden ? "••••••" : clip.title).fontWeight(.medium)
                    HStack(spacing: 5) {
                        SourceIcon(clip: clip, side: 13)
                        Text(feedback?.text ?? When.short(for: clip.date, now: now, grouped: false)).font(.system(size: 11))
                    }
                    .foregroundStyle(Color.ink2)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 8)
            .padding(.trailing, 36) // La place du bouton de la pile, même caché : le titre ne bouge pas au survol.
            .frame(height: 48)
            .background(Color.primary.opacity(hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(clip.appName), \(When.label(for: clip.date, now: now))")
        .accessibilityAction(named: Text("Empiler ou retirer de la pile")) { model.toggleInStack(clip) }
        .overlay(alignment: .trailing) { StackButton(clip: clip, model: model, hovered: hovered).padding(.trailing, 4) }
        .onHover { hovered = $0 }
    }
}

/// La dernière copie en grand, avec ses boutons.
private struct DockLatest: View {
    let clip: Clip
    /// Faux quand une recherche écarte la dernière copie.
    let isLatest: Bool
    @ObservedObject var model: AppModel
    let now: Date
    let query: SearchQuery
    let feedback: CopyFeedback?
    let copy: () -> Void
    let zoom: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let image = dockImage(clip, model) {
                VStack(alignment: .leading, spacing: 6) {
                    title
                    DockPicture(image: image, title: clip.title, zoom: zoom).frame(width: 240, height: 150)
                }
                .padding(8)
            } else {
                Button(action: copy) {
                    VStack(alignment: .leading, spacing: 6) {
                        title
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.primary.opacity(hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copier")
                .onHover { hovered = $0 }
            }
            HStack(spacing: 10) {
                SourceIcon(clip: clip, side: 25)
                VStack(alignment: .leading, spacing: 0) {
                    Text(clip.appName).fontWeight(.medium)
                    highlighted(detail, words: model.previewsHidden ? [] : query.words).font(.system(size: 11)).foregroundStyle(Color.ink2)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                let stacked = model.stack.ids.contains(clip.id)
                Button { model.toggleInStack(clip) } label: {
                    Label(stacked ? "Retirer" : "Empiler", systemImage: "square.stack.3d.up")
                }
                .buttonStyle(.pill)
                Button(action: copy) {
                    // Les deux mots gardent leur place : le bouton ne change pas de largeur.
                    ZStack {
                        Text("Copier").opacity(copied ? 0 : 1).accessibilityHidden(copied)
                        Text("Copié").opacity(copied ? 1 : 0).accessibilityHidden(!copied)
                    }
                    .frame(minWidth: 52)
                }
                .buttonStyle(.pill(.prominent))
            }
            .padding(.horizontal, 8)
        }
    }

    private var copied: Bool { feedback?.found == true }

    private var title: some View {
        Text(isLatest ? "Dernière copie" : "Résultat le plus récent").font(.system(size: 11, weight: .bold))
    }

    @ViewBuilder
    private var content: some View {
        let hidden = model.previewsHidden
        // Le texte d'un mot de passe ne s'affiche jamais.
        let showsTitle = clip.isSecret || clip.kind == .file || clip.kind == .color || clip.kind == .image
        let text = showsTitle ? clip.title : String(clip.text.prefix(600)).trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(spacing: 12) {
            if clip.kind == .file || clip.kind == .color || clip.kind == .image { ClipTile(clip: clip, store: model.store, hidden: hidden) }
            highlighted(hidden ? "••••••••••••" : text, words: hidden ? [] : query.words)
                .font(.system(size: 15)).lineSpacing(3).lineLimit(3).multilineTextAlignment(.leading)
        }
    }

    private var detail: String {
        if let feedback, !feedback.found { return feedback.text }
        if clip.isSecret { return "Effacé après 30 secondes" }
        if !model.previewsHidden, let line = query.imageLine(in: clip) { return "Dans l’image : \(line)" }
        return When.label(for: clip.date, now: now)
    }
}
