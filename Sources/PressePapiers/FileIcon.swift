import Noyau
import SwiftUI

/// Une page au trait et l'extension, dans la couleur du texte comme les autres symboles.
struct FileGlyph: View {
    let kind: FileKind
    let side: CGFloat

    var body: some View {
        // Le dessin est décrit sur une grille de 32. En très petit, l'extension seule reste lisible.
        let unit = side / 32, small = side <= 22, large = side >= 60
        let text = kind.ext.uppercased().prefix(small ? 3 : 4)
        ZStack {
            if !small {
                Self.page.applying(CGAffineTransform(scaleX: unit, y: unit))
                    .stroke(style: StrokeStyle(lineWidth: (large ? 1.3 : 1.7) * unit, lineCap: .round, lineJoin: .round))
            }
            Text(text)
                .font(.system(size: (small ? 12 : text.count > 3 ? 8.4 : 10) * unit, weight: large ? .semibold : .bold))
                .fixedSize()
                .position(x: 16 * unit, y: (small ? 16 : 22.6) * unit)
        }
        .frame(width: side, height: side)
    }

    private static let page = Path { path in
        path.move(to: CGPoint(x: 9, y: 15))
        path.addLine(to: CGPoint(x: 9, y: 7))
        path.addArc(tangent1End: CGPoint(x: 9, y: 5), tangent2End: CGPoint(x: 18.5, y: 5), radius: 2)
        path.addLine(to: CGPoint(x: 18.5, y: 5))
        path.addLine(to: CGPoint(x: 23, y: 9.5))
        path.addLine(to: CGPoint(x: 23, y: 15))
        path.move(to: CGPoint(x: 18.5, y: 5))
        path.addLine(to: CGPoint(x: 18.5, y: 9.5))
        path.addLine(to: CGPoint(x: 23, y: 9.5))
    }
}

/// Grande icône de fichier, sur sa case grise.
struct FileIcon: View {
    let kind: FileKind
    let side: CGFloat

    var body: some View {
        FileGlyph(kind: kind, side: side)
            .foregroundStyle(Color.primary)
            .background(Color.fill, in: RoundedRectangle(cornerRadius: side * 0.2))
    }
}

/// Aperçu d'un ou de plusieurs fichiers : grande icône, nom et taille.
struct FilePreview: View {
    let clip: Clip

    var body: some View {
        let sizes = clip.paths.map(Self.size)
        let missing = sizes.allSatisfy { $0 == nil }
        PDFLoader(path: clip.pdfPath) { pdf in content(sizes: sizes, missing: missing, pdf: pdf) }
    }

    private func content(sizes: [Int?], missing: Bool, pdf: PDFPreview?) -> some View {
        VStack(spacing: 6) {
            Group {
                if let pdf, !missing {
                    PDFPageImage(preview: pdf, size: CGSize(width: 300, height: 232)).shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                } else if let kind = clip.fileKind {
                    FileIcon(kind: kind, side: 112)
                } else {
                    Image(systemName: missing ? "doc.badge.ellipsis" : clip.paths.count > 1 ? "doc.on.doc" : "doc").font(.system(size: 64, weight: .light))
                }
            }
            .opacity(missing ? 0.45 : 1)
            .accessibilityHidden(true)
            .padding(.bottom, 8)
            Text(clip.title).font(.system(size: 15, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
            if missing {
                Text("Fichier introuvable. Il a été déplacé ou supprimé. Tu peux encore coller son ancien chemin.")
                    .multilineTextAlignment(.center)
            } else {
                Text(details(sizes, pages: pdf?.pages)).font(.system(size: 11)).foregroundStyle(Color.ink2)
            }
        }
        .padding(20)
    }

    private func details(_ sizes: [Int?], pages: Int?) -> String {
        var parts = [clip.typeLabel]
        if let pages { parts.append(pages > 1 ? "\(pages) pages" : "1 page") }
        if clip.paths.count > 1 { parts.append("\(clip.paths.count) fichiers") }
        let total = sizes.compactMap { $0 }.reduce(0, +)
        if total > 0 { parts.append(Int64(total).formatted(.byteCount(style: .file).locale(Locale(identifier: "fr_FR")))) }
        return parts.joined(separator: ", ")
    }

    /// `nil` si le fichier n'existe plus, 0 pour un dossier.
    private static func size(_ path: String) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return attributes[.type] as? FileAttributeType == .typeRegular ? (attributes[.size] as? Int ?? 0) : 0
    }
}
