import AppKit
import Noyau
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Éléments glissés vers une collection.
    static let clipIDs = UTType(exportedAs: "app.pressepapiers.elements")
}

@MainActor
final class LibraryState: ObservableObject {
    enum Shelf: Hashable {
        case all, pinned, texts, links, media, files
        case collection(UUID)

        static let fixed: [Shelf] = [.all, .pinned, .texts, .links, .media, .files]

        var label: String {
            switch self {
            case .all: "Tout l’historique"
            case .pinned: "Épinglés"
            case .texts: "Textes et code"
            case .links: "Liens"
            case .media: "Images et couleurs"
            case .files: "Fichiers"
            case .collection: ""
            }
        }

        var symbol: String {
            switch self {
            case .all: "clock"
            case .pinned: "pin"
            case .texts: "text.alignleft"
            case .links: "link"
            case .media: "photo"
            case .files: "doc"
            case .collection: "folder"
            }
        }
    }

    @Published var shelf = Shelf.all { didSet { if shelf != oldValue { selection = [] } } }
    @Published var query = ""
    @Published var period = Period.any
    @Published var selection: Set<UUID> = []
    @Published var draft: Draft?
    @Published private(set) var now = Date()
    /// Nom en cours de saisie, et ce qu'il va nommer.
    @Published var naming: Naming?
    @Published var name = ""
    @Published var deleting: ClipCollection?

    enum Naming: Equatable {
        case new([UUID])
        case rename(UUID)
    }

    let model: AppModel
    init(model: AppModel) { self.model = model }

    func refresh() { now = Date() }

    func clips(_ shelf: Shelf) -> [Clip] {
        let clips = model.history.clips
        switch shelf {
        case .all: return clips
        case .pinned: return clips.filter(\.pinned)
        case .texts: return clips.filter { $0.kind == .text || $0.kind == .code }
        case .links: return clips.filter { $0.kind == .link }
        case .media: return clips.filter { $0.kind == .image || $0.kind == .color }
        case .files: return clips.filter { $0.kind == .file }
        case .collection(let id): return model.history.clips(in: id)
        }
    }

    var shown: [Clip] {
        let search = SearchQuery(query, period: period)
        return clips(shelf).filter { search.matches($0, now: now) }
    }

    /// Dans l'ordre d'affichage, et seulement ce qui est visible.
    var selected: [Clip] { shown.filter { selection.contains($0.id) } }

    func click(_ clip: Clip) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) || flags.contains(.shift) {
            selection.formSymmetricDifference([clip.id])
        } else {
            selection = [clip.id]
        }
    }

    func startNaming(_ naming: Naming, name: String = "") {
        self.name = name
        self.naming = naming
    }

    func finishNaming() {
        switch naming {
        case .new(let ids): if let id = model.addCollection(name, with: ids) { shelf = .collection(id) }
        case .rename(let id): model.renameCollection(id, name)
        case nil: break
        }
        naming = nil
    }

    // MARK: Actions sur la sélection

    func copy() { model.copy(selected) }
    func paste() { model.paste(selected) }
    func push() { selected.forEach(model.push) }
    func togglePin() { model.setPinned(selected, !selected.allSatisfy(\.pinned)) }
    func edit() { if selected.count == 1, let clip = selected.first, !clip.isSecret, !model.previewsHidden { draft = Draft(clip) } }

    func remove() {
        model.remove(selected)
        selection = []
    }
}

@MainActor
final class LibraryWindow: ContentWindow {
    private let model: AppModel
    private let state: LibraryState
    private var monitor: Any?

    init(model: AppModel, updater: Updater) {
        self.model = model
        state = LibraryState(model: model)
        super.init(title: "Bibliothèque", size: CGSize(width: 1288, height: 812), minSize: CGSize(width: 820, height: 480),
                   name: "bibliotheque", content: LibraryView(state: state, model: model, updater: updater))
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handle(event) ? nil : event
        }
    }

    override func show() {
        state.refresh()
        super.show()
        model.unlock()
    }

    /// Une modification non enregistrée serait perdue par un redémarrage.
    var isEditing: Bool { state.draft != nil }

    func selectFirst() { state.selection = Set(model.history.clips.filter(\.pinned).prefix(1).map(\.id)) }

    private func handle(_ event: NSEvent) -> Bool {
        // Dans un champ de texte, les touches gardent leur sens habituel.
        guard !model.locked, state.draft == nil, state.naming == nil, !(window.firstResponder is NSTextView) else { return false }
        let modifiers = Shortcut.Modifiers(event.modifierFlags)
        if modifiers.isEmpty, event.keyCode == Key.escape {
            state.selection = []
            return true
        }
        if modifiers == .command {
            switch event.charactersIgnoringModifiers {
            case "z":
                guard model.history.canUndo else { return false }
                model.undo()
                return true
            case "a":
                state.selection = Set(state.shown.map(\.id))
                return true
            default: break
            }
        }
        guard let action = model.prefs.action(for: event) else { return false }
        if action == .pasteStack {
            model.pasteStack()
            return true
        }
        guard !state.selected.isEmpty else { return false }
        switch action {
        case .paste: state.paste()
        case .copy: state.copy()
        case .push: state.push()
        case .edit: state.edit()
        case .pin: state.togglePin()
        case .remove: state.remove()
        default: return false
        }
        return true
    }
}

struct LibraryView: View {
    @ObservedObject var state: LibraryState
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater

    var body: some View {
        if model.locked {
            LockView(model: model).frame(width: 400).frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("Bibliothèque")
        } else {
            NavigationSplitView { sidebar } detail: { detail }
        }
    }

    // MARK: Barre latérale

    private var sidebar: some View {
        List(selection: Binding(get: { state.shelf }, set: { if let shelf = $0 { state.shelf = shelf } })) {
            Section("Presse-papiers") {
                ForEach(LibraryState.Shelf.fixed, id: \.self) { shelf in
                    Label(shelf.label, systemImage: shelf.symbol).badge(state.clips(shelf).count).tag(shelf)
                }
            }
            Section {
                ForEach(model.history.collections) { collection in
                    CollectionRow(collection: collection, count: model.history.clips(in: collection.id).count) {
                        model.file($0, in: collection)
                    }
                    .tag(LibraryState.Shelf.collection(collection.id))
                    .contextMenu {
                        Button("Renommer…") { state.startNaming(.rename(collection.id), name: collection.name) }
                        Button("Supprimer la collection…", role: .destructive) { state.deleting = collection }
                    }
                }
                Text("Glisse un élément sur une collection pour le ranger.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .selectionDisabled()
            } header: {
                HStack {
                    Text("Collections")
                    Spacer()
                    Button { state.startNaming(.new([])) } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain)
                        .help("Nouvelle collection")
                        .accessibilityLabel("Nouvelle collection")
                        .padding(.trailing, 14)
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 236, max: 300)
        .safeAreaInset(edge: .bottom) {
            if Demo.variant != 3 { footer }
        }
        .modifier(Under(on: Demo.variant == 3) { footer })
        .alert(isNew ? "Nouvelle collection" : "Renommer la collection",
               isPresented: Binding(get: { state.naming != nil }, set: { if !$0 { state.naming = nil } })) {
            TextField("Nom", text: $state.name)
            Button(isNew ? "Créer" : "Renommer") { state.finishNaming() }
            Button("Annuler", role: .cancel) { state.naming = nil }
        }
        .alert("Supprimer « \(state.deleting?.name ?? "") » ?",
               isPresented: Binding(get: { state.deleting != nil }, set: { if !$0 { state.deleting = nil } }), presenting: state.deleting) { collection in
            Button("Supprimer", role: .destructive) {
                if state.shelf == .collection(collection.id) { state.shelf = .all }
                model.removeCollection(collection)
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("Ses éléments restent dans l’historique, mais ils suivent de nouveau la durée de conservation.")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let wait = updater.wait { update(wait) }
            Button { model.openSettings?() } label: {
                Label("Réglages…", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(16)
        }
    }

    private func update(_ wait: UpdateWait) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Mise à jour prête").font(.system(size: 13, weight: .semibold))
                Text("Elle s’installera \(wait.when(inside: .library)).").font(.system(size: 11))
                    .modifier(Wrap())
            }
            if wait.allowsInstall { Button("Installer") { updater.installNow() }.buttonStyle(.pill) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fill, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
    }

    private var isNew: Bool { if case .rename = state.naming { false } else { true } }

    // MARK: Contenu

    private var title: String {
        guard case .collection(let id) = state.shelf else { return state.shelf.label }
        return model.history.collections.first { $0.id == id }?.name ?? "Collection"
    }

    private var detail: some View {
        let clips = state.shown
        let sections = state.shelf == .all ? ClipSection.group(clips, now: state.now) : [ClipSection(title: "", clips: clips)]
        return ScrollView {
            grid(sections)
            if clips.isEmpty { Text(emptyText).foregroundStyle(Color.ink2).padding(40) }
        }
        .background { Color(nsColor: .textBackgroundColor).ignoresSafeArea().onTapGesture { state.selection = [] } }
        .overlay(alignment: .bottom) { if !state.selected.isEmpty { actions } }
        .overlay(alignment: .top) { if !model.message.isEmpty { toast } }
        .navigationTitle(title)
        .navigationSubtitle(clips.count > 1 ? "\(clips.count) éléments" : "\(clips.count) élément")
        .toolbar {
            ToolbarItem { Button("Panneau rapide", systemImage: "clipboard") { model.openQuickPanel?() }.labelStyle(.titleAndIcon) }
            ToolbarItem {
                Menu {
                    Picker("Période", selection: $state.period) { ForEach(Period.allCases, id: \.self) { Text($0.label).tag($0) } }
                        .pickerStyle(.inline)
                        .labelsHidden()
                } label: {
                    Label(state.period.label, systemImage: "calendar").labelStyle(.titleAndIcon)
                }
                .accessibilityLabel("Période")
            }
        }
        .searchable(text: $state.query, placement: .toolbar, prompt: "Rechercher")
        .sheet(isPresented: Binding(get: { state.draft != nil }, set: { if !$0 { state.draft = nil } })) { editor }
    }

    private func grid(_ sections: [ClipSection]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 20)], alignment: .leading, spacing: 20) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.clips) { card($0) }
                } header: {
                    if !section.title.isEmpty { Text(section.title).font(.system(size: 13, weight: .semibold)).padding(.top, 6) }
                }
            }
        }
        .padding(.init(top: 10, leading: 28, bottom: 104, trailing: 28))
    }

    @ViewBuilder
    private var editor: some View {
        if let draft = state.draft, let clip = model.history.clip(draft.id) {
            EditForm(draft: Binding(get: { state.draft ?? draft }, set: { if state.draft != nil { state.draft = $0 } }), clip: clip,
                     pasteLabel: model.verb.lowercased(), cancel: { state.draft = nil }) { thenPaste in
                if let draft = state.draft { model.edit(draft) }
                state.draft = nil
                if thenPaste, let clip = model.history.clip(clip.id) { model.paste([clip]) }
            }
            .font(.system(size: 13))
            .padding(20)
            .frame(width: 480, height: clip.isEditable ? 340 : 150)
        }
    }

    private var emptyText: String {
        if case .collection = state.shelf, state.query.isEmpty, state.period == .any {
            return "Cette collection est vide. Glisse des éléments sur son nom pour les ranger."
        }
        return model.history.clips.isEmpty ? "Ton historique est vide. Copie quelque chose avec ⌘C." : "Aucun élément ne correspond."
    }

    private func card(_ clip: Clip) -> some View {
        ClipCard(clip: clip, model: model, now: state.now, query: SearchQuery(state.query), selected: state.selection.contains(clip.id))
            .onTapGesture {
                state.click(clip)
                if NSApp.currentEvent?.clickCount == 2 { model.paste([clip]) }
            }
            .onDrag { dragged(clip) }
            .contextMenu { menu(clip) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(state.selection.contains(clip.id) ? [.isButton, .isSelected] : .isButton)
    }

    /// Dans l'app, on glisse des éléments vers une collection. Vers une autre app, on glisse leur texte.
    private func dragged(_ clip: Clip) -> NSItemProvider {
        let clips = state.selection.contains(clip.id) ? state.selected : [clip]
        let provider = NSItemProvider()
        let ids = Data(clips.map(\.id.uuidString).joined(separator: ",").utf8)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.clipIDs.identifier, visibility: .ownProcess) { done in
            done(ids, nil)
            return nil
        }
        if let text = Stack.joinedText(clips) { provider.registerObject(text as NSString, visibility: .all) }
        return provider
    }

    @ViewBuilder
    private func menu(_ clip: Clip) -> some View {
        // Un clic droit hors de la sélection agit sur l'élément visé.
        let clips = state.selection.contains(clip.id) ? state.selected : [clip]
        let ids = clips.map(\.id)
        let pinned = clips.allSatisfy(\.pinned)
        Button(model.canPaste ? "Coller dans \(model.targetName)" : "Copier pour coller avec ⌘V") { model.paste(clips) }
        Button("Copier") { model.copy(clips) }
        Button("Empiler") { clips.forEach(model.push) }
        Button(pinned ? "Désépingler" : "Épingler") { model.setPinned(clips, !pinned) }
        if clips.count == 1, !clip.isSecret, !model.previewsHidden {
            Button("Renommer ou modifier…") { state.draft = Draft(clip) }
        }
        Divider()
        Menu("Ranger dans") {
            ForEach(model.history.collections) { collection in Button(collection.name) { model.file(ids, in: collection) } }
            Divider()
            Button("Nouvelle collection…") { state.startNaming(.new(ids)) }
        }
        if case .collection(let id) = state.shelf { Button("Retirer de la collection") { model.unfile(ids, from: id) } }
        Divider()
        Button("Supprimer", role: .destructive) { model.remove(clips) }
    }

    private var actions: some View {
        let clips = state.selected
        return HStack(spacing: 16) {
            Text(clips.count > 1 ? "\(clips.count) éléments" : "1 élément").fontWeight(.semibold)
            Button("Copier") { state.copy() }
            Button("Empiler") { state.push() }
            Button(clips.allSatisfy(\.pinned) ? "Désépingler" : "Épingler") { state.togglePin() }
            Button("Supprimer") { state.remove() }
            Button { state.paste() } label: {
                HStack(spacing: 8) {
                    if model.canPaste, let icon = model.targetIcon { AppIcon(image: icon, side: 20).frame(height: 16) }
                    Text(model.canPaste ? "Coller dans \(model.targetName)" : "Copier pour coller avec ⌘V")
                }
            }
                .buttonStyle(.pill(.prominent, size: .extraLarge))
        }
        .buttonStyle(.pill(.plain, size: .extraLarge))
        .font(.system(size: 13))
        .padding(.leading, 22).padding(.trailing, 8)
        .frame(height: 52)
        .glassCard(26)
        .padding(.bottom, 24)
    }

    private var toast: some View {
        HStack(spacing: 12) {
            Text(model.message).fontWeight(.medium)
            if model.history.canUndo { Button("Annuler ⌘Z") { model.undo() }.buttonStyle(.pill) }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .frame(height: 40)
        .glassCard(20)
        .padding(.top, 8)
    }
}

private struct CollectionRow: View {
    let collection: ClipCollection
    let count: Int
    let receive: ([UUID]) -> Void
    @State private var targeted = false

    var body: some View {
        Label(collection.name, systemImage: "folder")
            .badge(count)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay { if targeted { RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2).padding(-4) } }
            .onDrop(of: [.clipIDs], isTargeted: $targeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.clipIDs.identifier) { data, _ in
                    let ids = String(decoding: data ?? Data(), as: UTF8.self).split(separator: ",").compactMap { UUID(uuidString: String($0)) }
                    Task { @MainActor in receive(ids) }
                }
                return true
            }
    }
}

/// Une carte de la bibliothèque : le contenu, puis sa provenance.
private struct ClipCard: View {
    let clip: Clip
    @ObservedObject var model: AppModel
    let now: Date
    let query: SearchQuery
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
            HStack(spacing: 6) {
                // Le contenu est juste au-dessus : pour une image ou une couleur, la case ne montre que le symbole.
                ClipTile(clip: clip, store: model.store, hidden: model.previewsHidden || clip.kind != .file, side: 22)
                SourceIcon(clip: clip)
                ClipOrigin(clip: clip, now: now, query: model.previewsHidden ? SearchQuery("") : query)
                Spacer(minLength: 0)
                if clip.pinned { Image(systemName: "pin").font(.system(size: 11)).accessibilityLabel("Épinglé") }
            }
            .foregroundStyle(Color.ink2)
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.bottom, 4)
            .frame(height: 40)
        }
        .font(.system(size: 13))
        .frame(height: 172)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(shape)
        .overlay { selected ? shape.strokeBorder(Color.accentColor, lineWidth: 3) : shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(Color.accentColor, in: Circle())
                    .overlay(Circle().stroke(.white, lineWidth: 1.5)).padding(12)
            }
        }
        .shadow(color: .black.opacity(0.06), radius: 1.5, y: 1)
        .contentShape(shape)
    }

    @ViewBuilder
    private var content: some View {
        if model.previewsHidden || clip.isSecret {
            text("••••••••••••")
        } else if clip.kind == .image, let image = Thumbnails.image(clip, store: model.store, pixels: 700) {
            Color.clear.overlay { Image(nsImage: image).resizable().scaledToFill() }.accessibilityLabel(clip.title)
        } else if let color = clip.color {
            color.overlay(alignment: .topLeading) {
                Text(clip.title).font(.system(size: 17)).foregroundStyle(clip.isLightColor ? Color.black : .white).padding(16)
            }
        } else if let kind = clip.fileKind {
            VStack(spacing: 6) {
                PDFLoader(path: clip.pdfPath) { pdf in
                    if let pdf {
                        PDFPageImage(preview: pdf, size: CGSize(width: 150, height: 82))
                            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                            .overlay(alignment: .bottomTrailing) { PDFTag(width: 30, height: 15).offset(x: 8, y: -7) }
                    } else {
                        FileIcon(kind: kind, side: 72)
                    }
                }
                .accessibilityHidden(true)
                highlighted(clip.title, words: query.words).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let named = clip.named == true && clip.kind != .image
            let body = clip.kind == .file || clip.kind == .image ? clip.title : String(clip.text.prefix(400))
            text(named && clip.kind != .file ? "\(clip.title)\n\(body)" : body)
        }
    }

    private func text(_ string: String) -> some View {
        highlighted(string, words: model.previewsHidden ? [] : query.words)
            .font(clip.kind == .code ? .system(size: 11, design: .monospaced) : .system(size: 13))
            .lineSpacing(3)
            .padding(.horizontal, 16).padding(.top, 16)
    }
}

// PROVISOIRE
private struct Under<Footer: View>: ViewModifier {
    let on: Bool
    @ViewBuilder let footer: () -> Footer
    func body(content: Content) -> some View {
        if on { VStack(spacing: 0) { content; footer() } } else { content }
    }
}

private struct Wrap: ViewModifier {
    func body(content: Content) -> some View {
        if Demo.variant == 4 { content.lineLimit(2, reservesSpace: true) } else { content.fixedSize(horizontal: false, vertical: true) }
    }
}
