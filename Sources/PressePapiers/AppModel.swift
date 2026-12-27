import AppKit
import Combine
import Noyau

/// L'état de l'app, partagé par le panneau rapide, le panneau du Dock et le menu du Dock.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var history = History()
    @Published private(set) var stack = Stack()
    @Published private(set) var message = ""
    @Published var paused = false { didSet { say(paused ? "En pause" : "Enregistrement repris") } }
    @Published var ignoreNext = false
    @Published var prefs: Preferences { didSet { if prefs != oldValue { preferencesChanged(from: oldValue) } } }
    @Published private(set) var locked: Bool
    /// Touch ID est affiché : les panneaux restent ouverts.
    @Published private(set) var authenticating = false
    /// Raccourcis globaux déjà réservés par une autre app.
    @Published var takenShortcuts: Set<ShortcutAction> = []
    /// macOS refuse la lecture du presse-papiers.
    @Published private(set) var readDenied = false
    /// L'app dans laquelle on colle : la dernière app active, hors la nôtre.
    @Published private(set) var target: NSRunningApplication?
    /// Apps pour lesquelles macOS a refusé le dernier collage.
    @Published private(set) var refusedApps: Set<String> = []

    let store: HistoryFile
    let monitor: ClipboardMonitor
    let paster: Paster
    /// Ferme les panneaux avant un collage.
    var closePanels: (() -> Void)?
    var openQuickPanel: (() -> Void)?
    var openLibrary: (() -> Void)?
    var openSettings: (() -> Void)?
    /// Une fenêtre montre encore l'historique : ne pas le verrouiller.
    var showsHistory: (() -> Bool)?
    var onUnlock: (() -> Void)?
    var onPreferences: ((_ old: Preferences) -> Void)?
    /// Suspend les raccourcis globaux pendant la saisie d'un nouveau raccourci.
    var recordingShortcut: ((Bool) -> Void)?

    var previewsHidden: Bool {
        get { prefs.previewsHidden }
        set { prefs.previewsHidden = newValue }
    }

    private var saveTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?
    private var isReadingImages = false
    private var undoTask: Task<Void, Never>?
    /// L'historique n'a pas pu être lu à l'ouverture : il a été mis de côté.
    let historyWasSetAside: Bool
    private var pruneTimer: Timer?

    init(store: HistoryFile) throws {
        self.store = store
        monitor = ClipboardMonitor()
        paster = Paster(monitor: monitor, store: store)
        let setAside = store.setAside.count
        var loaded = try store.load()
        historyWasSetAside = store.setAside.count > setAside
        loaded.measureImages(store.imageSize)
        var prefs = PreferencesStore.load()
        if !prefs.choseMaxBytes {
            // Les limites déjà choisies s'appliquent d'abord.
            var trial = loaded
            trial.prune(maxAgeDays: prefs.maxAgeDays, maxCount: prefs.maxCount, maxBytes: nil, now: Date())
            // Au premier lancement, l'absence de réglages enregistrés fait montrer la bienvenue.
            if prefs.settleMaxBytes(used: trial.usage.bytes), !PreferencesStore.isFirstLaunch { PreferencesStore.save(prefs) }
        }
        self.prefs = prefs
        locked = prefs.requiresUnlock || Demo.isLocked
        history = loaded
        cleanImages()
        prune()
        prepareSearch()

        monitor.preferences = { [weak self] in self?.prefs ?? Preferences() }
        monitor.onEvent = { [weak self] in self?.handle($0) }
        monitor.start()
        track(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.track(app) }
        }
        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lock() }
        }
        readImages()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
    }

    private func track(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        target = app
    }

    // MARK: Copies reçues

    private func handle(_ event: ClipboardMonitor.Event) {
        switch event {
        case .denied:
            readDenied = true
            Log.write("lecture du presse-papiers refusée par macOS")
        case .skipped(let reason):
            Log.write("copie non enregistrée : \(reason)")
        case .captured(var capture):
            readDenied = false
            if paused { return }
            if ignoreNext {
                ignoreNext = false
                say("Copie ignorée")
                return
            }
            if capture.isSecret {
                keepSecret(capture.clip)
                return
            }
            if let png = capture.png, !history.clips.contains(where: { $0.fingerprint == capture.clip.fingerprint }) {
                do {
                    capture.clip.imageFile = try store.saveImage(png)
                    capture.clip.imageBytes = png.count
                } catch {
                    fail("Image non enregistrée", error)
                    return
                }
            }
            let clip = history.add(capture.clip)
            if prefs.fillsStack { stack.received(clip.id) }
            prune()
            say(stack.isOpen && prefs.fillsStack ? "Copié et empilé" : "Copié")
            if prefs.sound { NSSound(named: "Pop")?.play() }
            save()
            readImages()
            prepareSearch()
        }
    }

    private func prepareSearch() {
        let clips = history.clips
        Task.detached(priority: .utility) { SearchQuery.prepare(clips) }
    }

    /// Un mot de passe reste 30 secondes en mémoire, jamais sur le disque.
    private func keepSecret(_ clip: Clip) {
        guard clip.kind != .image, clip.kind != .file else { return }
        var clip = clip
        clip.kind = .text
        clip.title = "Mot de passe"
        clip.rtf = nil
        clip.html = nil
        clip.fingerprint = "s:" + UUID().uuidString
        clip.secretUntil = Date().addingTimeInterval(30)
        let id = history.add(clip).id
        say("Mot de passe gardé 30 secondes")
        Task {
            try? await Task.sleep(for: .seconds(30.1))
            self.history.expireSecrets(now: Date())
            if self.history.clip(id) == nil { self.stack.drop(id) }
        }
    }

    /// Lit une à une les images qui ne l'ont pas encore été.
    private func readImages() {
        guard prefs.readsImages, !isReadingImages else { return }
        isReadingImages = true
        Task {
            var failed: Set<UUID> = []
            while self.prefs.readsImages, let clip = self.history.clips.first(where: { $0.kind == .image && $0.imageText == nil && !failed.contains($0.id) }) {
                if let file = clip.imageFile, let text = await ImageReader.text(in: self.store.imageURL(file)) {
                    self.history.setImageText(clip.id, text)
                    Log.write("texte d’une image lu : \(text.count) caractères")
                    self.save()
                } else {
                    failed.insert(clip.id)
                }
            }
            self.isReadingImages = false
        }
    }

    // MARK: Réglages

    private func preferencesChanged(from old: Preferences) {
        PreferencesStore.save(prefs)
        if prefs.readsImages, !old.readsImages { readImages() }
        onPreferences?(old)
    }

    /// Une limite plus basse supprime des copies pour de bon : demander avant.
    func setLimits(days: Int?, count: Int?, bytes: Int?) {
        var trial = history
        trial.prune(maxAgeDays: days, maxCount: count, maxBytes: bytes, now: Date())
        let lost = history.clips.count - trial.clips.count
        if lost > 0 {
            let alert = NSAlert()
            alert.messageText = lost == 1 ? "Supprimer 1 copie ?" : "Supprimer \(lost) copies ?"
            alert.informativeText = (lost == 1 ? "Elle dépasse" : "Elles dépassent") + " la nouvelle limite. Cette suppression ne peut pas être annulée."
            alert.addButton(withTitle: "Supprimer").hasDestructiveAction = true
            alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else {
                objectWillChange.send() // Remet le menu sur l'ancienne valeur.
                return
            }
        }
        var new = prefs
        new.maxAgeDays = days
        new.maxCount = count
        new.maxBytes = bytes
        prefs = new
        prune()
    }

    // MARK: Verrouillage

    func lock() {
        if prefs.requiresUnlock, !authenticating { locked = true }
    }

    /// Verrouille quand plus aucune fenêtre ne montre l'historique.
    func lockIfHidden() {
        // Une fenêtre peut en ouvrir une autre avant de se fermer.
        DispatchQueue.main.async { if self.showsHistory?() != true { self.lock() } }
    }

    func unlock() {
        guard locked, !authenticating, !Demo.isLocked else { return }
        Task {
            if await self.authenticate("afficher ton historique") { self.locked = false }
            self.onUnlock?()
        }
    }

    private func authenticate(_ reason: String) async -> Bool {
        authenticating = true
        defer { authenticating = false }
        return await Authentication.ask(reason)
    }

    /// Désactiver le verrou demande Touch ID, sinon il ne protégerait rien.
    func setRequiresUnlock(_ on: Bool) {
        if on {
            guard Authentication.isAvailable else {
                say("Ajoute d’abord un mot de passe à ta session", keep: true)
                return
            }
            prefs.requiresUnlock = true
            lockIfHidden()
            return
        }
        Task {
            guard await self.authenticate("désactiver le verrouillage") else { return }
            self.prefs.requiresUnlock = false
            self.locked = false
        }
    }

    private func prune() {
        if history.prune(maxAgeDays: prefs.maxAgeDays, maxCount: prefs.maxCount, maxBytes: prefs.maxBytes, now: Date()) { save() }
    }

    // MARK: Actions

    var targetIcon: NSImage? { Demo.isOn ? AppIcons.icon(ids: ["com.apple.Notes"], name: "Notes") : target?.icon }
    var targetName: String { Demo.isOn ? "Notes" : target?.localizedName ?? "l’app active" }

    /// Faux si on sait que macOS refusera : le bouton « Coller » devient alors « Copier ».
    var canPaste: Bool {
        if Demo.isOn { return true }
        guard let id = target?.bundleIdentifier, AXIsProcessTrusted() else { return false }
        return !refusedApps.contains(id)
    }

    var verb: String { canPaste ? "Coller" : "Copier" }

    /// Le format utilisé quand l'utilisateur n'en choisit pas.
    func defaultOutput(_ clip: Clip) -> PasteFormat.Output {
        prefs.plainText && clip.kind == .text ? .text(clip.text) : .original
    }

    /// Faux si le contenu a disparu, par exemple un fichier supprimé.
    @discardableResult
    func copy(_ clip: Clip, as output: PasteFormat.Output) -> Bool {
        let found = paster.write(clip, as: output)
        say(found ? "Copié, colle avec ⌘V" : "Contenu introuvable")
        return found
    }

    /// Copie plusieurs éléments : leurs textes à la suite, ou leurs fichiers.
    func copy(_ clips: [Clip]) {
        if clips.count == 1 {
            copy(clips[0], as: defaultOutput(clips[0]))
            return
        }
        if let text = Stack.joinedText(clips) {
            paster.write(text: text, isSecret: clips.contains(where: \.isSecret))
        } else if clips.allSatisfy({ $0.kind == .file }) {
            paster.write(files: clips.flatMap(\.paths))
        } else {
            say("Textes et images ne se copient pas ensemble. Tu peux les empiler.")
            return
        }
        say("\(clips.count) éléments copiés, colle avec ⌘V")
    }

    func paste(_ clips: [Clip]) {
        if clips.count == 1 { return paste(clips[0], as: defaultOutput(clips[0])) }
        pasteAll(clips) { _ in }
    }

    func paste(_ clip: Clip, as output: PasteFormat.Output) {
        guard paster.write(clip, as: output) else {
            say("Contenu introuvable")
            return
        }
        Task { await self.pasteBoard(orSay: "Copié, colle avec ⌘V") }
    }

    /// Colle toute la pile dans l'ordre, puis la ferme.
    func pasteStack() {
        guard !locked else { return }
        pasteAll(stack.ids.compactMap(history.clip)) { pasted in
            // Au premier refus, la pile garde ce qui n'a pas été collé.
            if let pasted { for _ in 0..<pasted { self.stack.remove(at: 0) } } else { self.stack.close() }
        }
    }

    /// `done` reçoit `nil` si tout est fait, ou le nombre d'éléments collés avant un refus de macOS.
    private func pasteAll(_ clips: [Clip], done: @escaping (_ pasted: Int?) -> Void) {
        guard !clips.isEmpty else { return }
        if let text = Stack.joinedText(clips) {
            paster.write(text: text, isSecret: clips.contains(where: \.isSecret))
            Task {
                await self.pasteBoard(orSay: "Textes copiés, colle avec ⌘V")
                done(nil)
            }
            return
        }
        Task {
            for (index, clip) in clips.enumerated() {
                guard self.paster.write(clip, as: self.defaultOutput(clip)) else { continue }
                guard await self.pasteBoard(orSay: "« \(clip.title) » copié, colle avec ⌘V") else { return done(index) }
                // L'app visée lit le presse-papiers après ⌘V : trop vite, elle collerait l'élément suivant.
                try? await Task.sleep(for: .milliseconds(250))
            }
            done(nil)
        }
    }

    @discardableResult
    private func pasteBoard(orSay fallback: String) async -> Bool {
        guard let target else {
            say(fallback)
            return false
        }
        let id = target.bundleIdentifier ?? ""
        // Sonder avant de fermer : en cas de refus, le panneau reste ouvert et l'explique.
        guard paster.probe(target).access == .allowed else {
            refusedApps.insert(id)
            say(fallback)
            return false
        }
        refusedApps.remove(id)
        closePanels?()
        let outcome = await paster.paste(into: target)
        say(outcome == .pasted ? "Collé dans \(targetName)" : fallback)
        return outcome == .pasted
    }

    func togglePin(_ clip: Clip) {
        history.togglePin(clip.id)
        say(clip.pinned ? "Désépinglé" : "Épinglé")
        save()
    }

    func setPinned(_ clips: [Clip], _ pinned: Bool) {
        history.setPinned(Set(clips.map(\.id)), pinned)
        say(pinned ? "Épinglé" : "Désépinglé")
        save()
    }

    func remove(_ clip: Clip) { remove([clip]) }

    func remove(_ clips: [Clip]) {
        guard !clips.isEmpty else { return }
        history.remove(Set(clips.map(\.id)))
        clips.forEach { stack.drop($0.id) }
        say(clips.count == 1 ? "Supprimé" : "\(clips.count) éléments supprimés", keep: true)
        save()
        limitUndo()
    }

    func edit(_ draft: Draft) {
        let editable = history.clip(draft.id)?.isEditable == true
        history.edit(draft.id, title: draft.title, text: editable ? draft.text : nil)
        say("Modifié")
        save()
    }

    // MARK: Collections

    func addCollection(_ name: String, with ids: [UUID]) -> UUID? {
        defer { save() }
        return history.addCollection(name, with: ids)
    }

    func renameCollection(_ id: UUID, _ name: String) {
        history.renameCollection(id, name)
        save()
    }

    func removeCollection(_ collection: ClipCollection) {
        history.removeCollection(collection.id)
        save()
    }

    func file(_ ids: [UUID], in collection: ClipCollection) {
        history.file(ids, in: collection.id)
        say(ids.count > 1 ? "\(ids.count) éléments rangés dans \(collection.name)" : "Rangé dans \(collection.name)")
        save()
    }

    func unfile(_ ids: [UUID], from id: UUID) {
        history.unfile(Set(ids), from: id)
        say("Retiré de la collection")
        save()
    }

    func clear(lastMinutes minutes: Int?) {
        history.clear(lastMinutes: minutes, now: Date())
        for id in stack.ids where history.clip(id) == nil { stack.drop(id) }
        say(minutes.map { "\($0) dernières minutes effacées" } ?? "Historique effacé", keep: true)
        save()
        limitUndo()
        guard minutes == nil else { return }
        do { try store.removeSetAside() } catch { fail("Ancien historique non supprimé", error) }
    }

    /// Les éléments supprimés, et leurs images, ne restent récupérables que quelques minutes.
    private func limitUndo() {
        undoTask?.cancel()
        let shown = message
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60 * Self.undoMinutes))
            guard !Task.isCancelled, let self, history.canUndo else { return }
            history.forgetRemoved()
            if message == shown { message = "" }
            saveNow()
        }
    }

    static let undoMinutes = 5

    /// Ce que « Effacer » va faire, pour la demande de confirmation.
    func clearWarning(everything: Bool) -> String {
        "Les éléments épinglés ou rangés dans une collection sont conservés. Tu pourras annuler pendant \(Self.undoMinutes) minutes."
            + (everything && !store.setAside.isEmpty ? " Un ancien historique illisible, mis de côté, sera aussi supprimé, pour de bon." : "")
    }

    func undo() {
        guard history.canUndo else { return }
        history.undo()
        say("Suppression annulée")
        save()
    }

    func push(_ clip: Clip) { stack.add(clip.id); say("Empilé") }
    func toggleInStack(_ clip: Clip) { stack.toggle(clip.id) }
    func removeFromStack(at index: Int) { stack.remove(at: index) }
    func openStack() { stack.open() }
    func closeStack() { stack.close() }

    // MARK: Messages et disque

    /// `keep` : le message reste affiché, car il propose « Annuler ».
    private func say(_ text: String, keep: Bool = false) {
        message = text
        messageTask?.cancel()
        guard !keep else { return }
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.message = "" }
        }
    }

    private func fail(_ text: String, _ error: Error) {
        Log.write("\(text) : \(error.localizedDescription)")
        say(text, keep: true)
    }

    private func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    func saveNow() {
        do {
            try store.save(history)
        } catch {
            fail("Historique non enregistré", error)
            return
        }
        cleanImages()
    }

    /// Une image inutile qui reste sur le disque ne doit ni bloquer l'app, ni passer pour un historique non enregistré.
    private func cleanImages() {
        do { try store.cleanImages(keeping: history.imageFiles) } catch {
            Log.write("image inutile non supprimée : \((error as NSError).code)")
        }
    }
}
