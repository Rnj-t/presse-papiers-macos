import AppKit
import Noyau
import SwiftUI
import UniformTypeIdentifiers

/// Fenêtre classique dont le contenu est en SwiftUI, avec sa barre d'outils et son titre.
@MainActor
class ContentWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    var onClose: (() -> Void)?
    /// La fenêtre prend la taille de son contenu, et ne se redimensionne pas à la main.
    private let fits: Bool

    init(title: String, size: CGSize, minSize: CGSize, name: String, fits: Bool = false, content: some View) {
        self.fits = fits
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                          styleMask: fits ? [.titled, .closable, .miniaturizable] : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: true)
        super.init()
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = fits ? [.preferredContentSize] : []
        hosting.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = hosting
        window.title = title
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        if !fits {
            window.contentMinSize = minSize
            window.setContentSize(size)
        }
        window.center()
        if !Demo.isOn, !fits { window.setFrameAutosaveName(name) }
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        if fits, !window.isVisible {
            window.layoutIfNeeded()
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, shortcuts, privacy, permissions

    var id: Self { self }

    var label: String {
        switch self {
        case .general: "Général"
        case .shortcuts: "Raccourcis"
        case .privacy: "Confidentialité"
        case .permissions: "Autorisations"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .shortcuts: "keyboard"
        case .privacy: "shield"
        case .permissions: "checkmark"
        }
    }

    var intro: String {
        switch self {
        case .general: "Le comportement de l’app au quotidien."
        case .shortcuts: "Tout se fait sans quitter le clavier."
        case .privacy: "Ton historique reste sur ton Mac."
        case .permissions: "Ce que macOS doit autoriser."
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let updater: Updater
    @State private var tab: SettingsTab

    init(model: AppModel, updater: Updater, tab: SettingsTab = .general) {
        self.model = model
        self.updater = updater
        _tab = State(initialValue: tab)
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsTab.allCases, selection: Binding(get: { tab }, set: { if let new = $0 { tab = new } })) {
                Label($0.label, systemImage: $0.symbol)
            }
            .navigationSplitViewColumnWidth(220)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { model.openLibrary?() } label: {
                        Label("Bibliothèque", systemImage: "square.grid.2x2").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .padding(16)
                    VersionLabel()
                }
            }
        } detail: {
            Form {
                switch tab {
                case .general: GeneralSettings(model: model, updater: updater)
                case .shortcuts: ShortcutSettings(model: model)
                case .privacy: PrivacySettings(model: model)
                case .permissions: PermissionSettings(model: model)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(tab.label)
            .navigationSubtitle(tab.intro)
        }
    }
}

/// Interrupteur avec une explication dessous.
private struct Option: View {
    let title: String
    let help: String
    @Binding var isOn: Bool

    init(_ title: String, _ help: String, _ isOn: Binding<Bool>) {
        self.title = title
        self.help = help
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
            Text(help)
        }
        .padding(.vertical, 3)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: Updater
    @State private var login = LoginItem.isOn
    @State private var loginNote: String?

    var body: some View {
        Section {
            Option("Ouvrir à la connexion", loginNote ?? "L’app démarre avec ton Mac.", Binding(get: { login }, set: {
                loginNote = LoginItem.set($0)
                login = LoginItem.isOn
            }))
            Option("Afficher dans la barre des menus", "Tes copies récentes restent à un clic, en haut de l’écran.", $model.prefs.showsMenuBarIcon)
            Option("Son à chaque copie", "Un signal discret confirme l’enregistrement.", $model.prefs.sound)
        }
        Section {
            Option("Coller sans mise en forme par défaut", "Le format d’origine reste disponible dans « Coller en ».", $model.prefs.plainText)
            Option("Reconnaître le texte dans les images", "Tes captures se retrouvent par leurs mots. L’analyse reste sur ton Mac.", $model.prefs.readsImages)
            Option("Remplir la pile quand elle est ouverte", "La pile est fermée au départ, et se referme après le collage.", $model.prefs.fillsStack)
            Option("Ouvrir le panneau près du curseur", "Sinon, il s’ouvre là où tu l’as déplacé, ou au centre de l’écran.", $model.prefs.opensNearCursor)
        }
        Section {
            Option("Installer les mises à jour automatiquement", "L’app interroge GitHub toutes les six heures, sans rien envoyer sur toi ni tes copies.",
                   $model.prefs.updatesAutomatically)
            LabeledContent {
                if case .ready = updater.state, updater.hold?.allowsInstall != false {
                    Button("Installer et relancer") { updater.installNow() }
                } else if updater.state.isBusy || updater.readyVersion != nil {
                    Button("Voir les étapes") { updater.openWindow?() }
                } else {
                    Button("Rechercher") {
                        updater.openWindow?()
                        updater.check()
                    }
                }
            } label: {
                Text("Version \(Updater.label)")
                if let note { Text(note) }
                if case .downloading = updater.state {
                    ProgressView(value: updater.state.fraction).progressViewStyle(.linear).accessibilityLabel("Téléchargement")
                }
            }
        }
        Section {
            LabeledContent {
                Button("Désinstaller…") { Uninstaller.ask(isOldCopy: updater.isOldCopy) }
                    // L'essai automatique retrouve le bouton par cet identifiant : son nom lu par macOS dépend de SwiftUI.
                    .accessibilityIdentifier("desinstaller")
            } label: {
                Text("Désinstaller Presse-papiers")
                Text("Tu choisis de garder ou de supprimer ton historique.")
            }
        }
    }

    private var note: String? {
        switch updater.state {
        case .idle: nil
        case .searching: "Recherche en cours…"
        case .downloading(let version, _, _): "Téléchargement de la version \(version), \(updater.state.amount)."
        case .verifying(let version): "Vérification de la version \(version)."
        case .restarting: "Installation, l’app se relance…"
        case .installed: "Mise à jour installée."
        case .rolledBack(let version): "La version \(version) n’a pas pu s’installer. Celle-ci est restée en place."
        case .upToDate: "Tu as la dernière version."
        case .ready(let version):
            model.prefs.updatesAutomatically
                ? "La version \(version) s’installera \(updater.wait?.when(inside: .settings) ?? "quand l’app ne servira pas")."
                : "La version \(version) est prête."
        case .failed(_, let message): message
        }
    }
}

private struct ShortcutSettings: View {
    @ObservedObject var model: AppModel
    @State private var recording: ShortcutAction?
    @State private var refused: ShortcutAction?
    @State private var monitor: Any?

    var body: some View {
        Section {
            Option("Utiliser ⌘1 à ⌘9", "⌘1 est toujours la dernière copie. Les épinglés n’ont pas de numéro.", $model.prefs.usesNumbers)
        }
        Section {
            ForEach(ShortcutAction.allCases, id: \.self) { action in
                LabeledContent {
                    Button { recording == action ? stop() : record(action) } label: {
                        Text(recording == action ? "Appuie…" : model.prefs.shortcut(action)?.label ?? "Aucun").frame(minWidth: 70)
                    }
                    .accessibilityLabel("Modifier le raccourci : \(action.label)")
                } label: {
                    Text(action.label)
                    if let note = note(action) { Text(note) }
                }
            }
        } footer: {
            HStack {
                Text("Clique sur un raccourci, puis tape le nouveau. ⌫ le retire, Échap annule.").foregroundStyle(.secondary)
                Spacer()
                Button("Rétablir les raccourcis d’origine") {
                    stop()
                    model.prefs.resetShortcuts()
                }
            }
        }
        .onDisappear(perform: stop)
    }

    private func note(_ action: ShortcutAction) -> String? {
        if refused == action { return "Ajoute ⌘, ⌥ ou ⌃ à ce raccourci." }
        if model.prefs.isShared(action) { return "Déjà utilisé par une autre action de l’app." }
        if model.takenShortcuts.contains(action) { return "Déjà pris par une autre app." }
        guard model.prefs.shortcut(action) == action.standard else { return nil }
        switch action {
        case .quickPanel: return "Certaines apps l’utilisent pour coller sans mise en forme."
        case .ignoreNext: return "Les navigateurs l’utilisent pour leurs outils de développement."
        default: return nil
        }
    }

    private func record(_ action: ShortcutAction) {
        stop()
        recording = action
        refused = nil
        // Sinon, nos propres raccourcis globaux avaleraient la frappe.
        model.recordingShortcut?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let bare = Shortcut.Modifiers(event.modifierFlags).isEmpty
            if bare, event.keyCode == Key.escape {
                stop()
            } else if bare, event.keyCode == Key.delete {
                model.prefs.setShortcut(nil, for: action)
                stop()
            } else if let shortcut = Shortcut(event) {
                if action.accepts(shortcut) { model.prefs.setShortcut(shortcut, for: action) } else { refused = action }
                stop()
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        recording = nil
        model.recordingShortcut?(false)
    }
}

private struct PrivacySettings: View {
    @ObservedObject var model: AppModel
    @State private var window = 5
    @State private var confirming = false

    private static let kept = "Les éléments épinglés ou rangés dans une collection sont conservés."

    var body: some View {
        Section {
            Option("Masquer les aperçus", "À activer avant de partager ton écran. Le bouton en forme d’œil du panneau rapide fait la même chose.",
                   $model.prefs.previewsHidden)
            Option("Demander Touch ID", "Avant d’afficher l’historique dans l’app. Le mot de passe de ta session marche aussi. L’historique est caché, pas chiffré : "
                   + "un autre programme de ta session peut lire ses fichiers.",
                   Binding(get: { model.prefs.requiresUnlock }, set: { model.setRequiresUnlock($0) }))
        }
        Section {
            Picker(selection: $model.prefs.keepsSecrets) {
                Text("Ne jamais enregistrer").tag(false)
                Text("Garder 30 secondes").tag(true)
            } label: {
                Text("Mots de passe copiés")
                Text(model.prefs.keepsSecrets ? "Masqués, jamais écrits sur le disque, puis supprimés. Les apps ci-dessous restent exclues."
                     : "Les copies marquées confidentielles ne sont jamais enregistrées.")
            }
            Picker(selection: Binding(get: { model.prefs.maxAgeDays }, set: { model.setLimits(days: $0, count: model.prefs.maxCount, bytes: model.prefs.maxBytes) })) {
                Text("7 jours").tag(Int?.some(7))
                Text("30 jours").tag(Int?.some(30))
                Text("6 mois").tag(Int?.some(182))
                Text("Toujours").tag(Int?.none)
            } label: {
                Text("Garder l’historique pendant")
                Text(Self.kept)
            }
        }
        HistoryLimits(model: model)
        Section("Apps jamais enregistrées") {
            ForEach($model.prefs.excludedApps) { $app in
                Toggle(isOn: $app.isOn) {
                    HStack(spacing: 8) {
                        if let icon = AppIcons.icon(ids: app.bundleIDs, name: app.name) {
                            AppIcon(image: icon, side: 20)
                        } else {
                            Image(systemName: "app.dashed").foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                        }
                        Text(app.name)
                    }
                }
                    .contextMenu { Button("Retirer de la liste") { model.prefs.excludedApps.removeAll { $0.id == app.id } } }
            }
            Button("Ajouter une app…", systemImage: "plus", action: addApp)
        }
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Effacer l’historique")
                    Text(model.history.canUndo ? "Effacé. Tu peux encore annuler." : Self.kept).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if model.history.canUndo {
                    Button("Annuler") { model.undo() }
                } else {
                    Picker("Période à effacer", selection: $window) {
                        ForEach([5, 15, 30], id: \.self) { Text("\($0) dernières minutes").tag($0) }
                        Text("Tout l’historique").tag(0)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Effacer…") { confirming = true }
                }
            }
        }
        .confirmationDialog(window == 0 ? "Effacer tout l’historique ?" : "Effacer les \(window) dernières minutes ?", isPresented: $confirming) {
            Button("Effacer", role: .destructive) { model.clear(lastMinutes: window == 0 ? nil : window) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(model.clearWarning(everything: window == 0))
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Ajouter"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if let index = model.prefs.excludedApps.firstIndex(where: { $0.bundleIDs.contains(id) }) {
            model.prefs.excludedApps[index].isOn = true
        } else {
            model.prefs.excludedApps.append(ExcludedApp(name: url.deletingPathExtension().lastPathComponent, bundleIDs: [id]))
        }
    }
}

/// Les deux limites de l'historique, avec la place déjà prise.
private struct HistoryLimits: View {
    @ObservedObject var model: AppModel

    private static let french = Locale(identifier: "fr_FR")
    private static func number(_ value: Int) -> String { value.formatted(.number.locale(french)) }
    private static func size(_ bytes: Int) -> String {
        Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false).locale(french))
    }

    var body: some View {
        let usage = model.history.usage, prefs = model.prefs
        Section {
            LimitRow(title: "Nombre maximum de copies", quota: Quota(used: usage.count, limit: prefs.maxCount), isSize: false,
                     amount: "\(Self.number(usage.count)) \(usage.count > 1 ? "copies" : "copie")", limit: prefs.maxCount.map(Self.number),
                     selection: Binding(get: { prefs.maxCount }, set: { model.setLimits(days: prefs.maxAgeDays, count: $0, bytes: prefs.maxBytes) })) {
                Text("100 éléments").tag(Int?.some(100))
                Text("500 éléments").tag(Int?.some(500))
                Text("1 000 éléments").tag(Int?.some(1000))
                Text("Sans limite").tag(Int?.none)
            }
            LimitRow(title: "Taille maximum", quota: Quota(used: usage.bytes, limit: prefs.maxBytes), isSize: true,
                     amount: Self.size(usage.bytes), limit: prefs.maxBytes.map(Self.size),
                     selection: Binding(get: { prefs.maxBytes }, set: { model.setLimits(days: prefs.maxAgeDays, count: prefs.maxCount, bytes: $0) })) {
                Text("250 Mo").tag(Int?.some(250_000_000))
                Text("500 Mo").tag(Int?.some(500_000_000))
                Text("1 Go").tag(Int?.some(1_000_000_000))
                Text("Sans limite").tag(Int?.none)
            }
        } header: {
            Text("Place occupée par l’historique")
        } footer: {
            Text("Au-delà d’une limite, les copies les plus anciennes sont supprimées. " + kept(usage))
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func kept(_ usage: History.Usage) -> String {
        switch usage.keptCount {
        case 0: "Les copies épinglées ou rangées dans une collection sont conservées et ne comptent pas."
        case 1: "Ta copie épinglée ou rangée dans une collection (\(Self.size(usage.keptBytes))) est conservée et ne compte pas."
        default: "Tes \(Self.number(usage.keptCount)) copies épinglées ou rangées dans une collection (\(Self.size(usage.keptBytes))) sont conservées et ne comptent pas."
        }
    }
}

/// Une limite, sa barre et la quantité dessous. Sans limite, il n'y a rien à mesurer : la barre disparaît.
private struct LimitRow<Choices: View>: View {
    let title: String
    let quota: Quota
    let isSize: Bool
    let amount: String
    let limit: String?
    let selection: Binding<Int?>
    @ViewBuilder let choices: Choices

    private var text: String {
        guard let limit else { return "\(amount), sans limite" }
        let used = "\(amount) sur \(limit)"
        return quota.note(isSize: isSize).map { "\(used). \($0)" } ?? used
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Picker(title, selection: selection) { choices }.labelsHidden().fixedSize()
            }
            if limit != nil {
                ProgressView(value: quota.fraction).progressViewStyle(.linear).accessibilityLabel(title)
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(text)
                Spacer(minLength: 0)
                if limit != nil { Text("\(quota.percent) %").accessibilityHidden(true) }
            }
            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// État de l'autorisation de coller, relu à chaque retour dans l'app.
struct PastePermission<Label: View>: View {
    var prominent = false
    @ViewBuilder let label: Label
    @State private var granted = AXIsProcessTrusted()

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) { label }
            Spacer(minLength: 0)
            if granted {
                SwiftUI.Label("Autorisé", systemImage: "checkmark").foregroundStyle(.secondary)
            } else if prominent {
                Button("Autoriser…", action: SystemSettings.openPastePermission).buttonStyle(.pill(.prominent))
            } else {
                Button("Autoriser…", action: SystemSettings.openPastePermission)
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in granted = AXIsProcessTrusted() }
    }
}

private struct PermissionSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section {
            PastePermission {
                Text("Coller dans les autres apps")
                Text("Dans « Ignorer les protections du système et des apps ». Sans cela, l’app copie l’élément et tu colles avec ⌘V.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            LabeledContent {
                switch NSPasteboard.general.accessBehavior {
                case .alwaysDeny, .ask: Button("Autoriser…", action: SystemSettings.openPastePermission)
                default: Label("Autorisé", systemImage: "checkmark").foregroundStyle(.secondary)
                }
            } label: {
                Text("Accès au presse-papiers")
                Text("Pour enregistrer tes copies sans que macOS te le demande à chaque fois.")
            }
        } footer: {
            Text("macOS peut demander l’autorisation de coller app par app.").foregroundStyle(.secondary)
        }
    }
}

/// Premier lancement.
struct WelcomeView: View {
    @ObservedObject var model: AppModel
    let done: () -> Void
    @State private var login = true

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("Bienvenue dans Presse-papiers").font(.system(size: 22, weight: .bold)).padding(.init(top: 20, leading: 0, bottom: 8, trailing: 0))
            Text("Tout ce que tu copies est gardé ici, sur ton Mac. L’historique commence à ta prochaine copie.").lineSpacing(3).multilineTextAlignment(.center)
                .padding(.bottom, 10)
            Form {
                PastePermission(prominent: true) {
                    Text("Coller directement dans tes apps").fontWeight(.semibold)
                    Text("macOS demande ton accord dans « Ignorer les protections du système et des apps ». Sans cela, l’app copie et tu colles avec ⌘V.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Toggle(isOn: $login) {
                    Text("Ouvrir à la connexion").fontWeight(.semibold)
                    Text("Pour ne manquer aucune copie.").font(.subheadline)
                }
                LabeledContent {
                    Text(model.prefs.label(.quickPanel))
                } label: {
                    Text("Ouvrir le panneau rapide").fontWeight(.semibold)
                    Text("Depuis n’importe quelle app. Tu peux aussi cliquer sur l’icône du Dock.").font(.subheadline)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            Text("Les mots de passe marqués confidentiels ne sont jamais enregistrés. Tu peux changer ces choix dans les réglages.")
                .font(.system(size: 11)).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            Button {
                if login, !Demo.isOn { _ = LoginItem.set(true) }
                done()
            } label: { Text("Commencer").frame(width: 150) }
                .buttonStyle(.pill(.prominent, size: .extraLarge))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 20)
        }
        .font(.system(size: 13))
        .padding(.init(top: 24, leading: 36, bottom: 36, trailing: 36))
    }
}
