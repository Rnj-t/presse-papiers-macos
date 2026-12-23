import Foundation

/// Un choix de « Coller en ». Le premier de la liste est toujours le format d'origine.
public struct PasteFormat: Equatable, Sendable {
    public enum Output: Equatable, Sendable {
        /// Tout ce qui a été copié, mise en forme comprise.
        case original
        case text(String)
        case jpeg
    }

    public let label: String
    public let output: Output

    /// Au-delà, les formats calculés ralentiraient la liste pour rien.
    static let transformLimit = 200_000

    public static func all(for clip: Clip) -> [PasteFormat] {
        if clip.isSecret { return [PasteFormat(label: "D’origine", output: .original)] }
        let text = clip.text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch clip.kind {
        case .text:
            var formats = [PasteFormat(label: "D’origine", output: .original), PasteFormat(label: "Texte", output: .text(text))]
            guard text.utf8.count <= transformLimit else { return formats }
            formats.append(PasteFormat(label: "MAJUSCULES", output: .text(text.uppercased(with: Locale(identifier: "fr_FR")))))
            let lines = listItems(trimmed)
            if lines.count > 1 {
                formats.append(PasteFormat(label: "Liste", output: .text(lines.map { "• " + $0 }.joined(separator: "\n"))))
            }
            return formats
        case .link:
            var formats = [PasteFormat(label: "Lien", output: .original),
                           PasteFormat(label: "Markdown", output: .text("[\(clip.title)](\(trimmed))"))]
            if let host = URL(string: trimmed)?.host { formats.append(PasteFormat(label: "Domaine", output: .text(host))) }
            return formats
        case .color:
            guard let color = ColorValue(trimmed) else { return [PasteFormat(label: "D’origine", output: .original)] }
            return [PasteFormat(label: "D’origine", output: .original), PasteFormat(label: "HEX", output: .text(color.hex)),
                    PasteFormat(label: "RGB", output: .text(color.rgb)), PasteFormat(label: "HSL", output: .text(color.hsl))]
        case .code:
            return [PasteFormat(label: "Code", output: .text(text)),
                    PasteFormat(label: "Bloc Markdown", output: .text("```\n\(text.trimmingCharacters(in: .newlines))\n```"))]
        case .image:
            var formats = [PasteFormat(label: "PNG", output: .original), PasteFormat(label: "JPEG", output: .jpeg)]
            if let found = clip.imageText, !found.isEmpty { formats.append(PasteFormat(label: "Texte de l’image", output: .text(found))) }
            return formats
        case .file:
            return [PasteFormat(label: "Fichier", output: .original), PasteFormat(label: "Chemin", output: .text(text))]
        }
    }

    /// Les lignes s'il y en a plusieurs, sinon les phrases.
    static func listItems(_ trimmed: String) -> [String] {
        let clean: (Substring) -> String? = {
            let item = $0.trimmingCharacters(in: .whitespaces)
            return item.isEmpty ? nil : item
        }
        let lines = trimmed.split(whereSeparator: \.isNewline).compactMap(clean)
        if lines.count > 1 { return lines }
        // Une phrase finit par . ! ? … suivi d'un espace, pour ne pas couper « 3.5 » ni « apple.com ».
        var items: [String] = [], start = trimmed.startIndex, i = start
        while i < trimmed.endIndex {
            let next = trimmed.index(after: i)
            if ".!?…".contains(trimmed[i]), next < trimmed.endIndex, trimmed[next].isWhitespace {
                if let item = clean(trimmed[start..<next]) { items.append(item) }
                start = next
            }
            i = next
        }
        if let item = clean(trimmed[start...]) { items.append(item) }
        return items
    }
}
