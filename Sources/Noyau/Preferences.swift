import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Une app dont les copies ne sont pas enregistrées.
public struct ExcludedApp: Codable, Equatable, Identifiable, Sendable {
    public let name: String
    public let bundleIDs: [String]
    public var isOn: Bool
    public var id: String { bundleIDs.first ?? name }

    public init(name: String, bundleIDs: [String], isOn: Bool = true) {
        self.name = name
        self.bundleIDs = bundleIDs
        self.isOn = isOn
    }

    public static let standard = [
        ExcludedApp(name: "Mots de passe", bundleIDs: ["com.apple.Passwords"]),
        ExcludedApp(name: "Trousseau", bundleIDs: ["com.apple.keychainaccess"]),
        ExcludedApp(name: "1Password", bundleIDs: ["com.1password.1password", "com.agilebits.onepassword7"]),
        ExcludedApp(name: "Bitwarden", bundleIDs: ["com.bitwarden.desktop"])
    ]
}

/// Les réglages. Un réglage absent du fichier garde sa valeur de départ, pour rester lisible d'une version à l'autre.
public struct Preferences: Codable, Equatable, Sendable {
    public var sound = false
    public var plainText = false
    public var readsImages = true
    public var fillsStack = true
    public var opensNearCursor = true
    /// Où l'utilisateur a laissé le panneau rapide, depuis le coin en bas à gauche de l'écran. `nil` : jamais déplacé.
    public var quickPanelOffset: CGPoint?
    public var showsMenuBarIcon = true
    public var usesNumbers = true
    public var previewsHidden = false
    public var requiresUnlock = false
    /// Garde 30 secondes les copies marquées confidentielles, au lieu de les ignorer.
    public var keepsSecrets = false
    /// Cherche et installe les nouvelles versions publiées sur GitHub.
    public var updatesAutomatically = true
    /// `nil` : toujours.
    public var maxAgeDays: Int? = 30
    /// `nil` : sans limite.
    public var maxCount: Int? = 500
    /// En octets. `nil` : sans limite.
    public var maxBytes: Int? = Preferences.standardMaxBytes { didSet { choseMaxBytes = true } }
    /// Faux dans les réglages écrits avant cette limite.
    public private(set) var choseMaxBytes = false
    public static let standardMaxBytes = 500_000_000
    public var excludedApps = ExcludedApp.standard
    /// Raccourcis changés. Une valeur `nil` veut dire « aucun raccourci ».
    public private(set) var customShortcuts: [String: Shortcut?] = [:]

    public init() {}

    /// Relit des réglages abîmés : seuls ceux qui sont illisibles reprennent leur valeur de départ.
    /// Le verrou, lui, est activé s'il est illisible : mieux vaut demander Touch ID pour rien que ne plus protéger l'historique.
    public init(damaged data: Data) {
        let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        func decode(_ values: [String: Any]) -> Preferences? {
            (try? JSONSerialization.data(withJSONObject: values)).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) }
        }
        let readable = values.filter { decode([$0.key: $0.value]) != nil }
        self = decode(readable) ?? Preferences()
        let lock = CodingKeys.requiresUnlock.rawValue
        if values.isEmpty || (values[lock] != nil && readable[lock] == nil) { requiresUnlock = true }
    }

    enum CodingKeys: String, CodingKey {
        case sound, plainText, readsImages, fillsStack, opensNearCursor, showsMenuBarIcon, usesNumbers, previewsHidden
        case requiresUnlock, keepsSecrets, updatesAutomatically, maxAgeDays, maxCount, maxBytes, excludedApps, customShortcuts
        case quickPanelOffset
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ standard: T) throws -> T { try box.decodeIfPresent(T.self, forKey: key) ?? standard }
        sound = try read(.sound, sound)
        plainText = try read(.plainText, plainText)
        readsImages = try read(.readsImages, readsImages)
        fillsStack = try read(.fillsStack, fillsStack)
        opensNearCursor = try read(.opensNearCursor, opensNearCursor)
        quickPanelOffset = try box.decodeIfPresent(CGPoint.self, forKey: .quickPanelOffset)
        showsMenuBarIcon = try read(.showsMenuBarIcon, showsMenuBarIcon)
        usesNumbers = try read(.usesNumbers, usesNumbers)
        previewsHidden = try read(.previewsHidden, previewsHidden)
        requiresUnlock = try read(.requiresUnlock, requiresUnlock)
        keepsSecrets = try read(.keepsSecrets, keepsSecrets)
        updatesAutomatically = try read(.updatesAutomatically, updatesAutomatically)
        // 0 : sans limite. Une clé absente, elle, veut dire « valeur de départ ».
        let days = try read(.maxAgeDays, 30), count = try read(.maxCount, 500)
        maxAgeDays = days == 0 ? nil : days
        maxCount = count == 0 ? nil : count
        if let bytes = try box.decodeIfPresent(Int.self, forKey: .maxBytes) {
            maxBytes = bytes == 0 ? nil : bytes
            choseMaxBytes = true
        }
        excludedApps = try read(.excludedApps, excludedApps)
        customShortcuts = try read(.customShortcuts, customShortcuts)
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(sound, forKey: .sound)
        try box.encode(plainText, forKey: .plainText)
        try box.encode(readsImages, forKey: .readsImages)
        try box.encode(fillsStack, forKey: .fillsStack)
        try box.encode(opensNearCursor, forKey: .opensNearCursor)
        try box.encodeIfPresent(quickPanelOffset, forKey: .quickPanelOffset)
        try box.encode(showsMenuBarIcon, forKey: .showsMenuBarIcon)
        try box.encode(usesNumbers, forKey: .usesNumbers)
        try box.encode(previewsHidden, forKey: .previewsHidden)
        try box.encode(requiresUnlock, forKey: .requiresUnlock)
        try box.encode(keepsSecrets, forKey: .keepsSecrets)
        try box.encode(updatesAutomatically, forKey: .updatesAutomatically)
        try box.encode(maxAgeDays ?? 0, forKey: .maxAgeDays)
        try box.encode(maxCount ?? 0, forKey: .maxCount)
        if choseMaxBytes { try box.encode(maxBytes ?? 0, forKey: .maxBytes) }
        try box.encode(excludedApps, forKey: .excludedApps)
        try box.encode(customShortcuts, forKey: .customShortcuts)
    }

    /// Fixe la limite de taille la première fois : un historique déjà plus gros reste sans limite, pour ne rien supprimer sans accord.
    /// Vrai si le réglage est à enregistrer.
    public mutating func settleMaxBytes(used: Int) -> Bool {
        guard !choseMaxBytes else { return false }
        maxBytes = used > Self.standardMaxBytes ? nil : Self.standardMaxBytes
        return true
    }

    public func excludes(_ bundleID: String) -> Bool {
        excludedApps.contains { $0.isOn && $0.bundleIDs.contains(bundleID) }
    }

    // MARK: Raccourcis

    public func shortcut(_ action: ShortcutAction) -> Shortcut? {
        if let custom = customShortcuts[action.rawValue] { return custom }
        return action.standard
    }

    public mutating func setShortcut(_ shortcut: Shortcut?, for action: ShortcutAction) {
        if shortcut == action.standard {
            customShortcuts.removeValue(forKey: action.rawValue)
        } else {
            customShortcuts.updateValue(shortcut, forKey: action.rawValue)
        }
    }

    public mutating func resetShortcuts() { customShortcuts = [:] }

    /// Vrai si une autre action de l'app a la même combinaison.
    public func isShared(_ action: ShortcutAction) -> Bool {
        guard let own = shortcut(action) else { return false }
        return ShortcutAction.allCases.contains { $0 != action && shortcut($0)?.collides(with: own) == true }
    }
}
