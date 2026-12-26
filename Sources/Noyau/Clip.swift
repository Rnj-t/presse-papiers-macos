import Foundation

public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, link, color, code, image, file

    public var label: String {
        switch self {
        case .text: "Texte"
        case .link: "Lien"
        case .color: "Couleur"
        case .code: "Code"
        case .image: "Image"
        case .file: "Fichier"
        }
    }
}

/// Une copie enregistrée. Les images sont dans des fichiers à part, désignés par `imageFile`.
public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    public var title: String
    public var text: String
    public var rtf: Data?
    public var html: Data?
    public var imageFile: String?
    /// Taille du fichier d'image. `nil` dans les anciennes copies, jusqu'à ce qu'elle soit mesurée.
    public var imageBytes: Int?
    public var paths: [String]
    public var appName: String
    /// Identifiant de l'app d'origine, pour retrouver son icône. `nil` dans les anciennes copies.
    public var appID: String?
    public var date: Date
    public var pinned: Bool
    /// Deux copies au contenu identique ont la même empreinte.
    public var fingerprint: String
    /// Vrai si l'utilisateur a choisi le titre.
    public var named: Bool?
    /// Texte lu dans l'image. Vide si elle n'en contient pas, `nil` si elle n'a pas encore été lue.
    public var imageText: String?
    /// Fin de vie d'un mot de passe. Un élément secret n'est jamais écrit sur le disque.
    public var secretUntil: Date?
    /// Partagé par les copies de cette valeur, et libéré avec la dernière.
    let searchCache = SearchCache()

    /// Tout ce qui est enregistré sur le disque : y ajouter chaque nouvelle propriété à conserver.
    enum CodingKeys: String, CodingKey {
        case id, kind, title, text, rtf, html, imageFile, imageBytes, paths, appName, appID, date, pinned, fingerprint, named, imageText, secretUntil
    }

    /// La place prise, sans les fichiers copiés depuis le Finder : l'historique n'en garde que l'emplacement.
    public var bytes: Int {
        text.utf8.count + (rtf?.count ?? 0) + (html?.count ?? 0) + (imageBytes ?? 0) + (imageText?.utf8.count ?? 0)
    }

    public var isSecret: Bool { secretUntil != nil }
    public var isEditable: Bool { !isSecret && [.text, .link, .code].contains(kind) }

    public init(id: UUID = UUID(), kind: ClipKind, title: String, text: String = "", rtf: Data? = nil,
                html: Data? = nil, imageFile: String? = nil, paths: [String] = [], appName: String,
                date: Date, pinned: Bool = false, fingerprint: String) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.rtf = rtf
        self.html = html
        self.imageFile = imageFile
        self.paths = paths
        self.appName = appName
        self.date = date
        self.pinned = pinned
        self.fingerprint = fingerprint
    }

    /// `nil` si le texte ne contient rien de visible.
    public static func from(text: String, rtf: Data? = nil, html: Data? = nil, appName: String, date: Date) -> Clip? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let kind = Detector.kind(of: trimmed)
        return Clip(kind: kind, title: title(for: trimmed, kind: kind), text: text, rtf: rtf, html: html,
                    appName: appName, date: date, fingerprint: "t:" + text)
    }

    public static func from(paths: [String], appName: String, date: Date) -> Clip? {
        guard let first = paths.first else { return nil }
        let name = (first as NSString).lastPathComponent
        let title = paths.count == 1 ? name : "\(name) et \(paths.count - 1) \(paths.count == 2 ? "autre" : "autres")"
        return Clip(kind: .file, title: title, text: paths.joined(separator: "\n"), paths: paths,
                    appName: appName, date: date, fingerprint: "f:" + paths.joined(separator: "\n"))
    }

    static func title(for trimmed: String, kind: ClipKind) -> String {
        let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
        var title = line.trimmingCharacters(in: .whitespaces)
        if kind == .link {
            title = title.replacingOccurrences(of: "^https?://(www\\.)?", with: "", options: .regularExpression)
            if title.hasSuffix("/") { title.removeLast() }
        }
        // Une longue ligne est plus lisible réduite à sa première phrase.
        if kind == .text, title.count > 40, let sentence = PasteFormat.listItems(String(title.prefix(400))).first, sentence.count > 12 {
            title = sentence
        }
        return String(title.prefix(120))
    }
}

public enum Detector {
    /// `trimmed` est déjà débarrassé de ses espaces de début et de fin.
    public static func kind(of trimmed: String) -> ClipKind {
        if ColorValue(trimmed) != nil { return .color }
        if trimmed.range(of: "^https?://\\S+$", options: [.regularExpression, .caseInsensitive]) != nil { return .link }
        return looksLikeCode(trimmed) ? .code : .text
    }

    /// Prudent : il faut deux indices, pour ne pas classer une phrase en code.
    static func looksLikeCode(_ text: String) -> Bool {
        let sample = String(text.prefix(4000))
        let signs = [
            "(?m)[;{}]\\s*$",
            "(?m)^\\s*(let|var|const|func|function|def|class|struct|import|from|return|public|private|if|for|while|#include|SELECT|export)\\b.*[=({:;.\"'<]",
            "\\w+\\([^)\\n]*\\)\\s*(\\{|;|->|=>|:)",
            "(=>|->|==|!=|&&|\\|\\||:=|\\+=)",
            "</?[a-zA-Z][^>\\n]*>",
            "(?m)^\\s*(//|/\\*|#!|<!--)",
            "\\b[a-z]+[A-Z]\\w*\\.\\w+|\\b\\w+\\.\\w+\\(",
            "(?m)^\\s*\\w[\\w. ]* = \\S",
            "(?m)^\\s*(let|var|const) \\w+ = "
        ]
        return signs.filter { sample.range(of: $0, options: .regularExpression) != nil }.count >= 2
    }
}

/// Couleur écrite en texte : #RGB, #RRGGBB, rgb(…) ou hsl(…).
public struct ColorValue: Equatable, Sendable {
    public let red: Int, green: Int, blue: Int

    public init(red: Int, green: Int, blue: Int) {
        self.red = red; self.green = green; self.blue = blue
    }

    public init?(_ string: String) {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("#") {
            var hex = String(s.dropFirst())
            guard hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
            self.init(red: value >> 16, green: value >> 8 & 255, blue: value & 255)
            return
        }
        guard s.hasSuffix(")"), let open = s.firstIndex(of: "(") else { return nil }
        let name = s[..<open]
        let parts = s[s.index(after: open)...].dropLast()
            .split(whereSeparator: { ", /".contains($0) })
            .map { String($0).replacingOccurrences(of: "deg", with: "") }
        guard parts.count >= 3 else { return nil }
        if name == "rgb" || name == "rgba" {
            let v = parts.prefix(3).compactMap { Int($0) }
            guard v.count == 3, v.allSatisfy({ 0...255 ~= $0 }) else { return nil }
            self.init(red: v[0], green: v[1], blue: v[2])
        } else if name == "hsl" || name == "hsla" {
            guard parts[1].hasSuffix("%"), parts[2].hasSuffix("%"), let h = Double(parts[0]),
                  let sat = Double(parts[1].dropLast()), let light = Double(parts[2].dropLast()),
                  h.isFinite, 0...100 ~= sat, 0...100 ~= light else { return nil }
            let l = light / 100, a = sat / 100 * min(l, 1 - l)
            func channel(_ n: Double) -> Int {
                var k = (n + h / 30).truncatingRemainder(dividingBy: 12)
                if k < 0 { k += 12 }
                return Int(((l - a * max(-1, min(k - 3, 9 - k, 1))) * 255).rounded())
            }
            self.init(red: channel(0), green: channel(8), blue: channel(4))
        } else {
            return nil
        }
    }

    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    public var rgb: String { "rgb(\(red), \(green), \(blue))" }

    public var hsl: String {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let high = max(r, g, b), low = min(r, g, b), delta = high - low, l = (high + low) / 2
        var h = 0.0
        if delta > 0 {
            if high == r { h = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if high == g { h = (b - r) / delta + 2 }
            else { h = (r - g) / delta + 4 }
            h *= 60
            if h < 0 { h += 360 }
        }
        let s = delta == 0 ? 0 : delta / (1 - abs(2 * l - 1))
        return "hsl(\(Int(h.rounded()) % 360), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
    }
}
