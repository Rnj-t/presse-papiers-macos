import AppKit
import Combine
import Noyau
import SwiftUI

/// Ce que l'utilisateur est en train de faire dans le panneau rapide.
@MainActor
final class QuickState: ObservableObject {
    enum Filter: CaseIterable, Hashable {
        case all, text, link, image, color, code, file, pinned

        var label: String {
            switch self {
            case .all: "Tout"
            case .text: "Textes"
            case .link: "Liens"
            case .image: "Images"
            case .color: "Couleurs"
            case .code: "Code"
            case .file: "Fichiers"
            case .pinned: "Épinglés"
            }
        }

        func accepts(_ clip: Clip) -> Bool {
            switch self {
            case .all: true
            case .pinned: clip.pinned
            case .text: clip.kind == .text
            case .link: clip.kind == .link
            case .image: clip.kind == .image
            case .color: clip.kind == .color
            case .code: clip.kind == .code
            case .file: clip.kind == .file
            }
        }
    }

    @Published var query = "" { didSet { if query != oldValue { choiceChanged() } } }
    @Published var period = Period.any
    @Published var filter = Filter.all
    @Published private var selectedID: UUID?
    @Published var format = 0
    @Published var draft: Draft?
    @Published private(set) var now = Date()
    let model: AppModel

    init(model: AppModel) { self.model = model }

    func reset() {
        query = ""
        period = .any
        filter = .all
        now = Date()
        selectedID = model.history.numbered.first?.id
        choiceChanged()
    }

    /// Un autre élément est choisi : revenir à son format habituel.
    private func choiceChanged() {
        draft = nil
        format = model.prefs.plainText && selected?.kind == .text ? 1 : 0
    }

    func startEditing() {
        if let clip = selected, !clip.isSecret, !model.previewsHidden { draft = Draft(clip) }
    }

    func saveDraft(thenPaste: Bool) {
        guard let draft else { return }
        model.edit(draft)
        self.draft = nil
        if thenPaste, let clip = model.history.clip(draft.id) { model.paste([clip]) }
    }

    var sections: [ClipSection] {
        let search = SearchQuery(query, period: period)
        return ClipSection.group(model.history.clips.filter { filter.accepts($0) && search.matches($0, now: now) }, now: now)
    }

    /// Mots à surligner dans la liste.
    var search: SearchQuery { SearchQuery(query) }

    var visible: [Clip] { sections.flatMap(\.clips) }

    var selected: Clip? {
        let clips = visible
        return clips.first { $0.id == selectedID } ?? clips.first
    }

    var formats: [PasteFormat] { selected.map(PasteFormat.all) ?? [] }
    var output: PasteFormat.Output { formats.indices.contains(format) ? formats[format].output : .original }

    func select(_ clip: Clip) {
        selectedID = clip.id
        choiceChanged()
    }

    func move(_ step: Int) {
        let clips = visible
        guard let index = clips.firstIndex(where: { $0.id == selected?.id }), clips.indices.contains(index + step) else { return }
        select(clips[index + step])
    }

    /// Supprime l'élément choisi et sélectionne son voisin.
    func removeSelected() {
        guard let clip = selected else { return }
        let clips = visible, index = clips.firstIndex(of: clip) ?? 0
        let next = clips.indices.contains(index + 1) ? clips[index + 1] : index > 0 ? clips[index - 1] : nil
        model.remove(clip)
        if let next { select(next) }
    }

    func pasteSelected() {
        if let clip = selected { model.paste(clip, as: output) }
    }
}

@MainActor
final class QuickPanel {
    static let size = CGSize(width: 900, height: 832)
    private let model: AppModel
    private let state: QuickState
    private let panel: FloatingPanel

    init(model: AppModel) {
        self.model = model
        state = QuickState(model: model)
        panel = FloatingPanel(size: Self.size, content: QuickView(state: state, model: model))
        panel.onKey = { [weak self] in self?.handle($0) ?? false }
        panel.holdsOpen = { model.authenticating }
        panel.onMoved = { frame in
            let center = CGPoint(x: frame.midX, y: frame.midY)
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { return }
            model.prefs.quickPanelOffset = Placement.offset(of: frame.origin, in: screen.visibleFrame)
        }
    }

    var onClose: (() -> Void)? { get { panel.onClose } set { panel.onClose = newValue } }
    var isVisible: Bool { panel.isVisible }
    func regainFocus() { panel.regainFocus() }

    /// `mouse` : le point sous lequel ouvrir le panneau, par défaut le pointeur.
    func toggle(under point: CGPoint? = nil) {
        if panel.isVisible {
            panel.close()
            return
        }
        let mouse = point ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        state.reset()
        let size = Placement.fit(Self.size, in: screen.visibleFrame)
        let area = screen.visibleFrame
        let origin = if model.prefs.opensNearCursor {
            Placement.nearMouse(size: size, visible: area, mouse: mouse)
        } else if let offset = model.prefs.quickPanelOffset {
            Placement.restored(offset, size: size, visible: area, shadow: QuickView.shadow)
        } else {
            CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        }
        panel.open(at: origin, size: size)
        model.unlock()
    }

    func close() { panel.close() }

    private func handle(_ event: NSEvent) -> Bool {
        let modifiers = Shortcut.Modifiers(event.modifierFlags)
        if modifiers == .command, event.charactersIgnoringModifiers == "," {
            model.openSettings?()
            return true
        }
        if modifiers.isEmpty, event.keyCode == Key.escape {
            if state.draft != nil { state.draft = nil } else { panel.close() }
            return true
        }
        guard !model.locked else { return false }
        if state.draft != nil {
            // ⌘↩ enregistre. Les autres touches vont au texte.
            guard modifiers == .command, event.keyCode == Key.returnKey || event.keyCode == Key.enter else { return false }
            state.saveDraft(thenPaste: false)
            return true
        }
        if modifiers.isEmpty, event.keyCode == Key.down || event.keyCode == Key.up {
            state.move(event.keyCode == Key.down ? 1 : -1)
            return true
        }
        if modifiers == .command, model.prefs.usesNumbers, let index = Key.digits.firstIndex(of: event.keyCode) {
            let numbered = model.history.numbered
            if numbered.indices.contains(index) { model.paste([numbered[index]]) }
            return true
        }
        // ⌘Z et ⌘⌫ restent ceux du champ tant qu'une recherche y est écrite.
        if modifiers == .command, event.charactersIgnoringModifiers == "z" {
            guard state.query.isEmpty, model.history.canUndo else { return false }
            model.undo()
            return true
        }
        switch model.prefs.action(for: event) {
        case .paste: state.pasteSelected()
        case .pasteStack: model.pasteStack()
        case .copy:
            guard !panel.hasTextSelection, let clip = state.selected else { return false }
            model.copy(clip, as: state.output)
        case .push: if let clip = state.selected { model.push(clip) }
        case .pin: if let clip = state.selected { model.togglePin(clip) }
        case .edit: state.startEditing()
        case .remove:
            guard state.query.isEmpty else { return false }
            state.removeSelected()
        default: return false
        }
        return true
    }
}

struct QuickView: View {
    /// Marge transparente autour du panneau, pour l'ombre du verre.
    static let shadow: CGFloat = 30
    @ObservedObject var state: QuickState
    @ObservedObject var model: AppModel

    var body: some View {
        if model.locked {
            LockView(model: model)
                .frame(width: 400)
                .movesWindow()
                .glassCard(24, tint: 0.45)
                .padding(.top, 90)
                .padding(Self.shadow)
                .frame(maxHeight: .infinity, alignment: .top)
                .font(.system(size: 13))
        } else {
            unlocked
        }
    }

    private var unlocked: some View {
        VStack(spacing: 14) {
            header
            if model.paused {
                Notice(text: "En pause. Tes nouvelles copies ne sont pas enregistrées.", button: "Reprendre") { model.paused = false }
                    .glassCard(18, tint: 0.45)
            }
            if model.readDenied {
                Notice(text: "macOS refuse l’accès au presse-papiers. Tes copies ne sont pas enregistrées.", button: "Autoriser…",
                       action: SystemSettings.openPastePermission)
                    .glassCard(18, tint: 0.45)
            }
            VStack(spacing: 0) {
                filters
                Divider()
                if model.history.clips.isEmpty { empty } else { content }
                Divider()
                footer
            }
            .glassCard(24, tint: 0.45)
            stackBar
        }
        .font(.system(size: 13))
        .padding(Self.shadow)
    }

    // MARK: Haut

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
                SearchField(text: $state.query, fontSize: 20, placeholder: "Rechercher un mot, une app, une date")
                Text(model.prefs.label(.quickPanel)).foregroundStyle(Color.ink2)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
            .glassCard(26, tint: 0.15)
            round("forward.end", "Ignorer la prochaine copie", on: model.ignoreNext) { model.ignoreNext.toggle() }
            round("eye.slash", "Masquer les aperçus", on: model.previewsHidden) {
                state.draft = nil
                model.previewsHidden.toggle()
            }
            round("square.grid.2x2", "Ouvrir la bibliothèque", on: false) { model.openLibrary?() }
        }
        .movesWindow()
    }

    private func round(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(width: 40, height: 40)
                .background(on ? Color.accentColor : Color.clear, in: Circle())
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCard(26, tint: 0.15)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var filters: some View {
        HStack {
            Segments(label: "Filtrer par type", options: QuickState.Filter.allCases.map { ($0, $0.label) }, selection: $state.filter)
            Spacer()
            Menu {
                Picker("Période", selection: $state.period) {
                    ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 8) {
                    Text(state.period.label).fontWeight(.medium)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Color.fill, in: Capsule())
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Période")
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .movesWindow()
    }

    // MARK: Contenu

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "clipboard").font(.system(size: 40)).foregroundStyle(Color.ink2)
            Text("Ton historique est vide").font(.system(size: 15, weight: .semibold))
            Text("Copie un texte, une image ou un fichier avec ⌘C. Il apparaîtra ici.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        HStack(spacing: 0) {
            list.frame(width: 348)
            Divider()
            if let clip = state.selected {
                detail(clip).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Aucun élément ne correspond.")
                    .foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var list: some View {
        let selected = state.selected?.id
        let numbers = Dictionary(uniqueKeysWithValues: model.history.numbered.enumerated().map { ($1.id, $0 + 1) })
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(state.sections) { section in
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.ink2)
                            .padding(.init(top: 14, leading: 10, bottom: 4, trailing: 10))
                        ForEach(section.clips) { clip in
                            row(clip, on: clip.id == selected, number: numbers[clip.id]).id(clip.id)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .onChange(of: selected) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func row(_ clip: Clip, on: Bool, number: Int?) -> some View {
        HStack(spacing: 12) {
            ClipTile(clip: clip, store: model.store, hidden: model.previewsHidden, selected: on)
            ClipLabel(clip: clip, hidden: model.previewsHidden, now: state.now, selected: on, query: state.search)
            if clip.pinned { Image(systemName: "pin").font(.system(size: 11)).accessibilityLabel("Épinglé") }
            if let number, model.prefs.usesNumbers { Text("⌘\(number)").font(.system(size: 12)).foregroundStyle(on ? Color.white : Color.ink2) }
        }
        .foregroundStyle(on ? Color.white : Color.primary)
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(height: 46)
        .background(on ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        // Un seul geste pour les deux clics : la sélection n'attend pas de savoir si un second clic arrive.
        .onTapGesture {
            state.select(clip)
            if NSApp.currentEvent?.clickCount == 2 { model.paste([clip]) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func detail(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ClipTile(clip: clip, store: model.store, hidden: model.previewsHidden, side: 38)
                    .padding(.trailing, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(clip.named == true && !model.previewsHidden ? clip.title : model.previewsHidden ? clip.kind.label : clip.typeLabel)
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 5) {
                        SourceIcon(clip: clip)
                        Text("Copié depuis \(clip.appName), \(When.label(for: clip.date, now: state.now))")
                            .font(.system(size: 11)).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                }
                Spacer()
                Button("Modifier") { state.startEditing() }
                    .buttonStyle(.pill)
                    .disabled(model.previewsHidden || clip.isSecret || state.draft != nil)
                RoundButton(symbol: clip.pinned ? "pin.fill" : "pin", label: clip.pinned ? "Désépingler" : "Épingler",
                            tint: clip.pinned ? .accentColor : .primary) { model.togglePin(clip) }
            }
            .movesWindow()
            if let draft = state.draft {
                EditForm(draft: Binding(get: { state.draft ?? draft }, set: { if state.draft != nil { state.draft = $0 } }), clip: clip,
                         pasteLabel: model.verb.lowercased(), cancel: { state.draft = nil }, save: state.saveDraft)
            } else {
                viewing(clip)
            }
        }
        .padding(20)
    }

    @ViewBuilder
    private func viewing(_ clip: Clip) -> some View {
        preview(clip)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        HStack(spacing: 12) {
            Text("\(model.verb) en").foregroundStyle(Color.ink2)
            Segments(label: "Format de collage", options: state.formats.enumerated().map { ($0, $1.label) }, selection: $state.format)
        }
        HStack(spacing: 12) {
            Button { state.pasteSelected() } label: {
                HStack(spacing: 8) {
                    if model.canPaste, let icon = model.targetIcon {
                        AppIcon(image: icon, side: 20)
                    } else {
                        Image(systemName: "clipboard").accessibilityHidden(true)
                    }
                    Text(model.canPaste ? "Coller dans \(model.targetName)" : "Copier")
                    Image(systemName: "return").accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill(.prominent, height: 36))
            Button("Empiler") { model.push(clip) }.buttonStyle(.pill(height: 36))
        }
        if !model.canPaste {
            Notice(text: "Pour coller directement dans \(model.targetName), autorise Presse-papiers à contrôler cette app. En attendant, copie puis colle avec ⌘V.",
                   button: "Autoriser…", action: SystemSettings.openPastePermission)
        }
    }

    @ViewBuilder
    private func preview(_ clip: Clip) -> some View {
        if model.previewsHidden {
            VStack(spacing: 10) {
                Image(systemName: "eye.slash").font(.system(size: 26))
                Text("Aperçu masqué")
                Button("Afficher les aperçus") { model.previewsHidden = false }.buttonStyle(.pill)
            }
        } else if clip.isSecret {
            VStack(spacing: 8) {
                Text("••••••••••").font(.system(size: 20))
                Text("Effacé 30 secondes après la copie.").foregroundStyle(Color.ink2)
            }
        } else if clip.kind == .image {
            if let image = Thumbnails.image(clip, store: model.store, pixels: 1000) {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(clip.title)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomTrailing) {
                        if let text = clip.imageText, !text.isEmpty {
                            Button("Copier le texte") { model.copy(clip, as: .text(text)) }
                                .buttonStyle(.pill)
                                .background(.regularMaterial, in: Capsule())
                                .padding(10)
                        }
                    }
            } else {
                Text("Image introuvable").foregroundStyle(Color.ink2)
            }
        } else if clip.kind == .file, state.format == 0 {
            FilePreview(clip: clip)
        } else if let color = clip.color, state.format == 0 {
            color
        } else {
            textPreview(clip)
        }
    }

    private func textPreview(_ clip: Clip) -> some View {
        let full: String = if case .text(let text) = state.output { text } else { clip.text }
        let limit = 4000
        let styled = state.output == .original ? RichText.preview(clip) : nil
        return VStack(spacing: 0) {
            ScrollView {
                (styled.map { Text($0) } ?? Text(full.prefix(limit) + (full.count > limit ? "…" : "")))
                    .font(clip.kind == .code ? .system(size: 12, design: .monospaced) : .system(size: 15))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
            }
            if full.count > limit {
                Divider()
                Text("\(full.count.formatted()) caractères. Tout le texte sera collé.")
                    .font(.system(size: 11)).foregroundStyle(Color.ink2).padding(12)
            }
        }
    }

    // MARK: Bas

    private var footer: some View {
        HStack(spacing: 6) {
            Group {
                action("Copier sans coller", .copy) { model.copy($0, as: state.output) }
                action("Épingler", .pin) { model.togglePin($0) }
                action("Empiler", .push) { model.push($0) }
                action("Supprimer", .remove) { _ in state.removeSelected() }
            }
            .disabled(state.selected == nil || state.draft != nil)
            Spacer()
            Text(model.message).fontWeight(.medium).lineLimit(1)
            if model.history.canUndo {
                Button("Annuler ⌘Z") { model.undo() }.buttonStyle(.pill(height: 24))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
        .movesWindow()
    }

    private func action(_ title: String, _ shortcut: ShortcutAction, run: @escaping (Clip) -> Void) -> some View {
        Button {
            if let clip = state.selected { run(clip) }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Text(model.prefs.label(shortcut)).foregroundStyle(Color.ink2)
            }
        }
        .buttonStyle(.pill(.plain, height: 24))
    }

    private var stackBar: some View {
        HStack(spacing: 16) {
            Text("Pile").fontWeight(.semibold)
            if model.stack.ids.isEmpty {
                Text(model.stack.isOpen ? "Chaque nouvelle copie s’ajoute ici jusqu’au collage." : "Rassemble plusieurs copies, puis colle-les dans l’ordre.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.stack.ids.enumerated()), id: \.offset) { index, id in
                            if let clip = model.history.clip(id) {
                                Button { model.removeFromStack(at: index) } label: {
                                    HStack(spacing: 5) {
                                        Text("\(index + 1)").fontWeight(.semibold)
                                        ClipTile(clip: clip, store: model.store, hidden: model.previewsHidden, side: 18)
                                        Text(model.previewsHidden ? clip.kind.label : clip.title).lineLimit(1).frame(maxWidth: 130)
                                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                                    }
                                }
                                .buttonStyle(.pill)
                                .help("Retirer de la pile")
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            if model.stack.isOpen {
                Button("Fermer") { model.closeStack() }.buttonStyle(.pill(.plain, height: 36))
                Button("\(model.verb) la pile") { model.pasteStack() }
                    .buttonStyle(.pill(.prominent, height: 36))
                    .disabled(model.stack.ids.isEmpty)
            } else {
                Button("Ouvrir la pile") { model.openStack() }.buttonStyle(.pill(height: 36))
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 8)
        .frame(height: 52)
        .movesWindow()
        .glassCard(26, tint: 0.35)
    }
}
