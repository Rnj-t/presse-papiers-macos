import AppKit
import ServiceManagement

/// Désinstalle l'app, après confirmation. Un script prend le relais, car l'app doit être fermée avant l'effacement.
@MainActor
enum Uninstaller {
    /// Une alerte classique : une feuille SwiftUI encore ouverte empêcherait l'app de quitter.
    static func ask(isOldCopy: Bool) {
        let app = Bundle.main.bundleURL
        let files = FileManager.default
        guard !isOldCopy, files.isWritableFile(atPath: app.path), files.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            explain("L’app ne peut pas se désinstaller d’ici",
                    "Ouvre-la depuis le dossier Applications, avec un compte administrateur, ou suis les étapes à la main de la page GitHub.")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Désinstaller Presse-papiers ?"
        alert.informativeText = """
            L’app se ferme et va dans la corbeille. Ses autorisations et son ouverture à la connexion sont retirées.

            « Tout supprimer » efface aussi tes réglages et tout l’historique, y compris les épinglés et les collections. \
            Cet effacement est définitif.
            """
        let all = alert.addButton(withTitle: "Tout supprimer")
        all.hasDestructiveAction = true
        // Pas de touche Entrée sur un effacement définitif.
        all.keyEquivalent = ""
        alert.addButton(withTitle: "Garder l’historique")
        alert.addButton(withTitle: "Annuler").keyEquivalent = "\u{1b}"
        NSApp.activate()
        let answer = alert.runModal()
        guard answer != .alertThirdButtonReturn, !Demo.isOn else { return }
        run(erasing: answer == .alertFirstButtonReturn)
    }

    private static func run(erasing: Bool) {
        do {
            guard let script = Bundle.main.url(forResource: "desinstaller", withExtension: "sh") else { throw CocoaError(.fileNoSuchFile) }
            // Hors de l'app, qui va partir dans la corbeille. macOS vide ce dossier temporaire tout seul.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("desinstaller-\(UUID().uuidString).sh")
            try FileManager.default.copyItem(at: script, to: copy)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [copy.path, String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath, erasing ? "tout" : "garder"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } catch {
            Log.write("désinstallation : \(error.localizedDescription)")
            explain("Presse-papiers n’a pas été désinstallé", error.localizedDescription)
            return
        }
        // Seule l'app peut retirer sa propre ouverture à la connexion.
        if SMAppService.mainApp.status != .notRegistered { _ = LoginItem.set(false) }
        NSApp.terminate(nil)
    }

    private static func explain(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
