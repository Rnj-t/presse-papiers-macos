import AppKit
import Noyau

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var quick: QuickPanel!
    private var dock: DockPanel!
    private var diagnostic: DiagnosticWindow!
    private var menuBar: MenuBar!
    private var library: LibraryWindow!
    private var updater: Updater!
    private var settings: ContentWindow?
    private var updateWindow: UpdateWindow?
    private var welcome: ContentWindow?
    private var hotKeys: [HotKey] = []
    private var launched = false
    private var stopSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIcons.prepare()
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = makeMainMenu()
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true)
            let store = try Demo.isOn ? Demo.makeStore()
                : HistoryFile(folder: support.appendingPathComponent("Presse-papiers", isDirectory: true))
            guard reserve(store) else {
                explainOtherCopy()
                NSApp.terminate(nil)
                return
            }
            model = try AppModel(store: store)
            updater = Updater(folder: support.appendingPathComponent("Presse-papiers-mises-a-jour", isDirectory: true))
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        quick = QuickPanel(model: model)
        dock = DockPanel(model: model, updater: updater)
        menuBar = MenuBar(model: model, updater: updater)
        library = LibraryWindow(model: model, updater: updater)
        diagnostic = DiagnosticWindow(model: model)
        connect()
        quitOnSignal()
        bindShortcuts()
        menuBar.setVisible(model.prefs.showsMenuBarIcon)
        updater.start()
        launched = true
        Log.write("démarrage, macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        DispatchQueue.main.async { self.explainDamage() }
        if CommandLine.arguments.contains("--diagnostic") {
            diagnostic.show()
        } else if Demo.isOn {
            Demo.showBackdrop()
            showDemoScreen()
        } else if PreferencesStore.isFirstLaunch {
            // Une version sans réglages a pu servir avant celle-ci : ne pas refaire l'accueil.
            if model.history.clips.isEmpty { showWelcome() } else { PreferencesStore.save(model.prefs) }
        }
    }

    /// Un historique ou des réglages illisibles changent ce que l'app protège et garde : le dire, une fois.
    private func explainDamage() {
        var parts: [String] = []
        if model.historyWasSetAside {
            parts.append("L’historique ne peut plus être lu. Il est mis de côté sur ton Mac, et l’app repart d’un historique vide. "
                + "Pour supprimer aussi l’ancien, efface « Tout l’historique ».")
        }
        if PreferencesStore.wereDamaged {
            parts.append("Des réglages illisibles ont repris leur valeur de départ. Vérifie Touch ID et les apps jamais enregistrées dans Confidentialité.")
        }
        guard !parts.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Des données de Presse-papiers étaient abîmées"
        alert.informativeText = parts.joined(separator: "\n\n")
        NSApp.activate()
        alert.runModal()
    }

    /// Une copie qui vient de quitter met parfois un instant à libérer l'historique.
    private func reserve(_ store: HistoryFile) -> Bool {
        for _ in 0..<15 {
            if store.reserve() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    private func explainOtherCopy() {
        Log.write("une autre copie de l'app est déjà ouverte, celle-ci se ferme")
        let own = ProcessInfo.processInfo.processIdentifier
        let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first { $0.processIdentifier != own }
        let alert = NSAlert()
        alert.messageText = "Presse-papiers est déjà ouvert"
        alert.informativeText = "Une autre copie de l’app utilise ton historique"
            + (other?.bundleURL.map { " :\n\($0.path)" } ?? ".") + "\n\nCelle-ci va se fermer. Garde une seule copie, dans Applications."
        NSApp.activate()
        alert.runModal()
    }

    /// Une app fermée par un signal, avec « killall » par exemple, doit quitter normalement, pour enregistrer l'historique.
    private func quitOnSignal() {
        signal(SIGTERM, SIG_IGN)
        stopSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        stopSignal?.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        stopSignal?.resume()
    }

    private func connect() {
        model.closePanels = { [weak self] in
            self?.quick.close()
            self?.dock.close()
            self?.menuBar.panel.close()
        }
        model.openQuickPanel = { [weak self] in
            self?.dock.close()
            self?.menuBar.panel.close()
            self?.quick.toggle()
        }
        // La fenêtre s'ouvre avant que les panneaux se ferment : l'historique reste déverrouillé.
        model.openLibrary = { [weak self] in
            self?.library.show()
            self?.model.closePanels?()
        }
        model.openSettings = { [weak self] in
            self?.showSettings()
            self?.model.closePanels?()
        }
        model.showsHistory = { [weak self] in
            guard let self else { return false }
            return quick.isVisible || dock.isVisible || menuBar.panel.isVisible || library.isVisible
        }
        model.onUnlock = { [weak self] in
            self?.quick.regainFocus()
            self?.dock.regainFocus()
            self?.menuBar.panel.regainFocus()
        }
        quick.onClose = { [weak self] in self?.model.lockIfHidden() }
        dock.onClose = { [weak self] in self?.model.lockIfHidden() }
        menuBar.panel.onClose = { [weak self] in
            self?.menuBar.didClose()
            self?.model.lockIfHidden()
        }
        library.onClose = { [weak self] in self?.model.lockIfHidden() }
        updater.isAutomatic = { [weak self] in self?.model.prefs.updatesAutomatically == true }
        // La pile, la pause et « ignorer la prochaine copie » ne survivent pas à un redémarrage.
        updater.canRestart = { [weak self] in
            guard let self else { return false }
            return updateWait == nil && !model.authenticating && !NSApp.isActive && model.showsHistory?() != true && NSApp.modalWindow == nil
        }
        updater.findWait = { [weak self] in self?.updateWait }
        updater.openWindow = { [weak self] in
            self?.showUpdate()
            self?.model.closePanels?()
        }
        updater.closeWindow = { [weak self] in self?.updateWindow?.window.close() }
        updater.follow(model)
        model.onPreferences = { [weak self] old in
            guard let self else { return }
            menuBar.setVisible(model.prefs.showsMenuBarIcon)
            if ShortcutAction.allCases.contains(where: { old.shortcut($0) != self.model.prefs.shortcut($0) }) { bindShortcuts() }
        }
        model.recordingShortcut = { [weak self] recording in
            if recording { self?.unbindShortcuts() } else { self?.bindShortcuts() }
        }
    }

    private var updateWait: UpdateWait? {
        let known = [library.window, settings?.window]
        let others = NSApp.windows.contains { window in
            window.isVisible && window.styleMask.contains(.titled) && !known.contains(window) && !Demo.windows.contains(window)
        }
        return UpdateWait(stackIsEmpty: model.stack.ids.isEmpty, paused: model.paused, ignoresNext: model.ignoreNext, editing: library.isEditing,
                          library: library.isVisible, settings: settings?.isVisible == true, others: others)
    }

    // MARK: Raccourcis globaux

    private func unbindShortcuts() {
        hotKeys.forEach { $0.invalidate() }
        hotKeys = []
    }

    private func bindShortcuts() {
        unbindShortcuts()
        var taken: Set<ShortcutAction> = []
        for action in ShortcutAction.allCases where action.isGlobal {
            guard let shortcut = model.prefs.shortcut(action) else { continue }
            if let hotKey = HotKey(shortcut, action: { [weak self] in self?.run(action) }) {
                hotKeys.append(hotKey)
            } else {
                taken.insert(action)
                Log.write("raccourci déjà pris par une autre app : \(shortcut.label)")
            }
        }
        model.takenShortcuts = taken
        diagnostic.hotKeyAvailable = !taken.contains(.quickPanel)
    }

    private func run(_ action: ShortcutAction) {
        switch action {
        case .quickPanel: quick.toggle()
        case .library: showLibrary()
        case .ignoreNext: model.ignoreNext.toggle()
        default: break
        }
    }

    // MARK: Fenêtres

    @objc private func showLibrary() { model.openLibrary?() }
    @objc private func checkForUpdates() {
        showUpdate()
        updater.check()
    }
    @objc private func openSettings() { model.openSettings?() }
    @objc private func openQuickPanel() { model.openQuickPanel?() }

    private func showSettings(_ tab: SettingsTab = .general) {
        if settings == nil {
            settings = ContentWindow(title: "Réglages", size: CGSize(width: 848, height: 760), minSize: CGSize(width: 680, height: 420),
                                     name: "reglages", content: SettingsView(model: model, updater: updater, tab: tab))
        }
        settings?.show()
    }

    private func showUpdate() {
        if updateWindow == nil {
            updateWindow = UpdateWindow(model: model, updater: updater)
            updateWindow?.onClose = { [weak self] in self?.updater.windowClosed() }
        }
        updateWindow?.show()
        if updater.state == .idle { updater.check() }
    }

    private func showWelcome() {
        welcome = ContentWindow(title: "", size: CGSize(width: 568, height: 704), minSize: CGSize(width: 568, height: 704), name: "bienvenue",
                                content: WelcomeView(model: model) { [weak self] in self?.welcome?.window.close() })
        // Aussi quand la fenêtre est fermée par son bouton rouge.
        welcome?.onClose = { [weak self] in if let self { PreferencesStore.save(model.prefs) } }
        welcome?.window.titlebarSeparatorStyle = .none
        welcome?.show()
    }

    /// `--ecran nom` : l'écran à montrer pour les captures.
    private func showDemoScreen() {
        let arguments = CommandLine.arguments
        let name = arguments.firstIndex(of: "--ecran").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        switch name {
        case "bibliotheque":
            library.selectFirst()
            library.show()
        case "reglages": showSettings()
        case "raccourcis": showSettings(.shortcuts)
        case "confidentialite":
            showSettings(.privacy)
            Demo.lowerLimit(model)
        case "autorisations": showSettings(.permissions)
        case "bienvenue": showWelcome()
        case "maj": showUpdate()
        case "maj-pile":
            for clip in model.history.clips.prefix(2) { model.push(clip) }
            showUpdate()
        case "rien": break
        // L'icône n'a sa place dans la barre qu'un instant après le lancement.
        case "barre":
            if case .ready = Demo.update { library.show() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.menuBar.toggle() }
        default: if let frame = NSScreen.main?.visibleFrame { quick.toggle(under: CGPoint(x: frame.midX + 130, y: frame.maxY - 60)) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // En quittant, macOS ferme les fenêtres : l'annonce d'une mise à jour n'a pas été vue pour autant.
        updateWindow?.onClose = nil
        model?.saveNow()
    }

    /// Clic sur l'icône du Dock.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard launched else { return true }
        dock.toggle()
        diagnostic.dockWasClicked()
        return false
    }

    // MARK: Menu du Dock (clic droit)

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard launched else { return nil }
        let menu = NSMenu()
        if !model.previewsHidden, !model.locked {
            let recent = Array(model.history.numbered.prefix(5))
            if !recent.isEmpty { menu.addItem(.sectionHeader(title: "Copier un élément récent")) }
            for clip in recent {
                let title = clip.title.count > 44 ? clip.title.prefix(43) + "…" : clip.title
                let item = add(title, #selector(copyRecent(_:)), to: menu)
                item.representedObject = clip.id
            }
            if !recent.isEmpty { menu.addItem(.separator()) }
        }
        let count = model.stack.ids.count
        let stackTitle = count == 0 ? "Pile vide"
            : model.canPaste ? "Coller la pile (\(count)) dans \(model.targetName)" : "Copier la pile (\(count))"
        add(stackTitle, count == 0 || model.locked ? nil : #selector(pasteStack), to: menu)
        add(model.paused ? "Reprendre l’enregistrement" : "Mettre en pause", #selector(togglePause), to: menu)
        add(model.ignoreNext ? "Ne plus ignorer la prochaine copie" : "Ignorer la prochaine copie", #selector(toggleIgnore), to: menu)
        if model.history.canUndo { add("Annuler la suppression", #selector(undo), to: menu) }
        add("Effacer l’historique…", #selector(askClear), to: menu)
        menu.addItem(.separator())
        add("Panneau rapide", #selector(openQuickPanel), to: menu)
        add("Bibliothèque", #selector(showLibrary), to: menu)
        add("Réglages…", #selector(openSettings), to: menu)
        add("Diagnostic…", #selector(showDiagnostic), to: menu)
        return menu
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector?, to menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        menu.addItem(item)
        return item
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID, let clip = model.history.clip(id) { model.copy([clip]) }
    }

    @objc private func pasteStack() { model.pasteStack() }
    @objc private func togglePause() { model.paused.toggle() }
    @objc private func toggleIgnore() { model.ignoreNext.toggle() }
    @objc private func undo() { model.undo() }
    @objc private func showDiagnostic() { diagnostic.show() }

    @objc private func askClear() {
        let alert = NSAlert()
        alert.messageText = "Effacer l’historique ?"
        alert.informativeText = model.clearWarning(everything: true)
        let popup = NSPopUpButton(frame: CGRect(x: 0, y: 0, width: 228, height: 28), pullsDown: false)
        popup.addItems(withTitles: ["5 dernières minutes", "15 dernières minutes", "30 dernières minutes", "Tout l’historique"])
        alert.accessoryView = popup
        alert.addButton(withTitle: "Effacer").hasDestructiveAction = true
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let choices: [Int?] = [5, 15, 30, nil]
        model.clear(lastMinutes: choices[max(0, popup.indexOfSelectedItem)])
    }

    // MARK: Barre des menus de l'app

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            items.forEach { item.submenu?.addItem($0) }
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }
        func own(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let new = item(title, action, key)
            new.target = self
            return new
        }
        submenu("Presse-papiers", [
            item("À propos de Presse-papiers", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            own("Rechercher les mises à jour…", #selector(checkForUpdates)),
            .separator(), own("Réglages…", #selector(openSettings), ","), own("Diagnostic…", #selector(showDiagnostic)), .separator(),
            item("Masquer Presse-papiers", #selector(NSApplication.hide(_:)), "h"),
            item("Quitter Presse-papiers", #selector(NSApplication.terminate(_:)), "q")
        ])
        submenu("Édition", [
            item("Couper", #selector(NSText.cut(_:)), "x"), item("Copier", #selector(NSText.copy(_:)), "c"),
            item("Coller", #selector(NSText.paste(_:)), "v"), item("Tout sélectionner", #selector(NSText.selectAll(_:)), "a")
        ])
        submenu("Fenêtre", [
            item("Fermer", #selector(NSWindow.performClose(_:)), "w"), item("Placer dans le Dock", #selector(NSWindow.performMiniaturize(_:)), "m"),
            .separator(), own("Panneau rapide", #selector(openQuickPanel)), own("Bibliothèque", #selector(showLibrary))
        ])
        return main
    }
}
