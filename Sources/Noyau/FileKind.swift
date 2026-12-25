import Foundation

/// Type d'un fichier copié, déduit de son extension.
public struct FileKind: Equatable, Sendable {
    public enum Family: Sendable {
        case pdf, word, sheet, slides, archive, video, sound, other
    }

    /// En minuscules.
    public let ext: String
    public let family: Family
    /// « Document PDF »
    public let name: String

    /// `nil` sans extension reconnaissable, comme pour un dossier, ou si les fichiers sont de types différents.
    public init?(paths: [String]) {
        let all = Set(paths.map { ($0 as NSString).pathExtension.lowercased() })
        guard all.count == 1, let ext = all.first, 1...10 ~= ext.count,
              ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        self.ext = ext
        let upper = ext.uppercased()
        (family, name) = switch ext {
        case "pdf": (.pdf, "Document PDF")
        case "doc", "docx": (.word, "Document Word")
        case "pages": (.word, "Document Pages")
        case "xls", "xlsx": (.sheet, "Feuille de calcul Excel")
        case "numbers": (.sheet, "Feuille de calcul Numbers")
        case "csv": (.sheet, "Tableau CSV")
        case "ppt", "pptx": (.slides, "Présentation PowerPoint")
        case "key": (.slides, "Présentation Keynote")
        case "zip", "rar", "7z", "tar", "gz", "tgz": (.archive, "Archive \(upper)")
        case "mov", "mp4", "m4v", "avi", "mkv", "webm": (.video, "Vidéo \(upper)")
        case "m4a", "mp3", "wav", "aac", "aif", "aiff", "flac": (.sound, "Son \(upper)")
        default: (.other, "Fichier \(upper)")
        }
    }
}

public extension Clip {
    var fileKind: FileKind? { kind == .file ? FileKind(paths: paths) : nil }
    /// « Document PDF » pour un fichier reconnu, sinon « Texte », « Lien »…
    var typeLabel: String { fileKind?.name ?? kind.label }
}
