import Foundation

/// Une combinaison de touches. `key` est affiché ; les lettres se comparent par caractère, les autres touches par position.
public struct Shortcut: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public let key: String
    public let keyCode: UInt16
    public let modifiers: Modifiers

    public init(key: String, keyCode: UInt16, modifiers: Modifiers) {
        self.key = key
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Dans l'ordre d'Apple : ⌃⌥⇧⌘.
    public var label: String {
        let signs: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return signs.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    var isLetter: Bool { key.count == 1 && key.first?.isLetter == true }

    public func matches(keyCode: UInt16, characters: String?, modifiers: Modifiers) -> Bool {
        guard modifiers == self.modifiers else { return false }
        return isLetter ? characters?.uppercased() == key : keyCode == self.keyCode
    }

    public func collides(with other: Shortcut) -> Bool {
        other.matches(keyCode: keyCode, characters: key, modifiers: modifiers)
    }
}

/// Les actions dont le raccourci se change dans les réglages, dans l'ordre d'affichage.
public enum ShortcutAction: String, Codable, CaseIterable, Sendable {
    case quickPanel, paste, copy, push, pasteStack, edit, pin, remove, ignoreNext, library

    public var label: String {
        switch self {
        case .quickPanel: "Ouvrir le panneau rapide"
        case .paste: "Coller l’élément choisi"
        case .copy: "Copier sans coller"
        case .push: "Ajouter à la pile"
        case .pasteStack: "Coller la pile dans l’ordre"
        case .edit: "Renommer ou modifier"
        case .pin: "Épingler"
        case .remove: "Supprimer"
        case .ignoreNext: "Ignorer la prochaine copie"
        case .library: "Ouvrir la bibliothèque"
        }
    }

    /// Actif dans toutes les apps, et pas seulement dans nos fenêtres.
    public var isGlobal: Bool { [.quickPanel, .ignoreNext, .library].contains(self) }

    public var standard: Shortcut {
        switch self {
        case .quickPanel: Shortcut(key: "V", keyCode: 9, modifiers: [.shift, .command])
        case .paste: Shortcut(key: "↩", keyCode: 36, modifiers: [])
        case .copy: Shortcut(key: "C", keyCode: 8, modifiers: .command)
        case .push: Shortcut(key: "E", keyCode: 14, modifiers: .command)
        case .pasteStack: Shortcut(key: "↩", keyCode: 36, modifiers: [.shift, .command])
        case .edit: Shortcut(key: "R", keyCode: 15, modifiers: .command)
        case .pin: Shortcut(key: "P", keyCode: 35, modifiers: .command)
        case .remove: Shortcut(key: "⌫", keyCode: 51, modifiers: .command)
        case .ignoreNext: Shortcut(key: "I", keyCode: 34, modifiers: [.option, .command])
        case .library: Shortcut(key: "B", keyCode: 11, modifiers: [.option, .command])
        }
    }

    /// Une touche seule écrirait dans la recherche, et un raccourci global sans ⌘, ⌥ ou ⌃ bloquerait la frappe partout.
    public func accepts(_ shortcut: Shortcut) -> Bool {
        if !shortcut.modifiers.isDisjoint(with: [.command, .option, .control]) { return true }
        return !isGlobal && shortcut.key == "↩"
    }
}
