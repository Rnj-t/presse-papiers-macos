import AppKit
import LocalAuthentication
import Noyau
import ServiceManagement
import Vision

/// Lecture et écriture des réglages. La démo part toujours des valeurs de départ et n'écrit rien.
@MainActor
enum PreferencesStore {
    private static let key = "reglages"

    static var isFirstLaunch: Bool { UserDefaults.standard.data(forKey: key) == nil }

    /// Vrai si une partie des réglages était illisible à l'ouverture.
    private(set) static var wereDamaged = false

    static func load() -> Preferences {
        if Demo.isOn { return Demo.preferences }
        guard let data = UserDefaults.standard.data(forKey: key) else { return Preferences() }
        do {
            return try JSONDecoder().decode(Preferences.self, from: data)
        } catch {
            Log.write("réglages illisibles : \(error.localizedDescription)")
            wereDamaged = true
            var rest = Preferences(damaged: data)
            // Sans mot de passe de session, le verrou ne pourrait plus s'ouvrir.
            if !Authentication.isAvailable { rest.requiresUnlock = false }
            save(rest)
            return rest
        }
    }

    static func save(_ preferences: Preferences) {
        guard !Demo.isOn, let data = try? JSONEncoder().encode(preferences) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

/// Ouverture à la connexion. macOS garde ce réglage, et l'utilisateur peut aussi le changer dans Réglages Système.
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// Le message d'erreur, ou `nil` si tout va bien.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return SMAppService.mainApp.status == .requiresApproval
                ? "À confirmer dans Réglages Système, Général, Ouverture." : nil
        } catch {
            Log.write("ouverture à la connexion : \(error.localizedDescription)")
            return "macOS a refusé : \(error.localizedDescription)"
        }
    }
}

enum Authentication {
    static var isAvailable: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    /// Touch ID, ou le mot de passe de la session.
    static func ask(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Lecture du texte des images, sur le Mac.
enum ImageReader {
    static func text(in url: URL) async -> String? {
        await Task.detached(priority: .utility) {
            // Le mode rapide se passe du moteur neuronal, absent de certaines machines.
            for level in [VNRequestTextRecognitionLevel.accurate, .fast] {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = level
                request.recognitionLanguages = ["fr-FR", "en-US"]
                do {
                    try VNImageRequestHandler(url: url).perform([request])
                    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                } catch {
                    Log.write("texte de l’image non lu (\(level == .accurate ? "précis" : "rapide")) : \(error.localizedDescription)")
                }
            }
            return nil
        }.value
    }
}

extension Shortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}

extension Shortcut {
    private static let names: [UInt16: String] = [36: "↩", 48: "⇥", 49: "Espace", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                                  115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5",
                                                  97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]

    init?(_ event: NSEvent) {
        let code = event.keyCode == Key.enter ? Key.returnKey : event.keyCode
        guard let key = Self.names[code] ?? event.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return nil }
        self.init(key: key, keyCode: code, modifiers: Modifiers(event.modifierFlags))
    }
}

extension Preferences {
    /// L'action dont `event` est le raccourci, parmi celles qui valent dans une fenêtre.
    func action(for event: NSEvent) -> ShortcutAction? {
        let code = event.keyCode == Key.enter ? Key.returnKey : event.keyCode
        return ShortcutAction.allCases.first {
            !$0.isGlobal && shortcut($0)?.matches(keyCode: code, characters: event.charactersIgnoringModifiers,
                                                 modifiers: .init(event.modifierFlags)) == true
        }
    }

    func label(_ action: ShortcutAction) -> String { shortcut(action)?.label ?? "" }
}
