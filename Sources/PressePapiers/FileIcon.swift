import Noyau
import SwiftUI

/// Une page au coin plié, avec un petit dessin et l'extension sur un bandeau de couleur.
struct FileIcon: View {
    let kind: FileKind
    var side: CGFloat = 32

    var body: some View {
        // Le dessin est décrit sur une grille de 32.
        Canvas { context, size in
            context.scaleBy(x: size.width / 32, y: size.height / 32)
            let edge = GraphicsContext.Shading.color(Color(red: 0.08, green: 0.12, blue: 0.14).opacity(0.28))
            context.fill(Self.page, with: .color(.white))
            context.stroke(Self.page, with: edge, lineWidth: 0.8)
            context.fill(Self.fold, with: .color(Color(red: 0.85, green: 0.87, blue: 0.88)))
            context.stroke(Self.fold, with: edge, style: StrokeStyle(lineWidth: 0.8, lineJoin: .round))
            // En petit, un bandeau agrandi et sans dessin garde l'extension lisible.
            let small = side <= 26
            if !small {
                context.stroke(kind.family.drawing, with: .color(kind.family.ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            let band = small ? CGRect(x: 0, y: 13, width: 32, height: 14.5) : CGRect(x: 1.5, y: 17, width: 29, height: 11.5)
            context.fill(Path(roundedRect: band, cornerRadius: small ? 3.5 : 3), with: .color(kind.family.ink))
            let text = kind.ext.uppercased().prefix(small ? 3 : 4)
            context.draw(Text(text).font(.system(size: small ? 13 : text.count > 3 ? 8.8 : 10, weight: .bold)).foregroundStyle(.white),
                         at: CGPoint(x: band.midX, y: band.midY))
        }
        .frame(width: side, height: side)
    }

    private static let page = Path { path in
        path.move(to: CGPoint(x: 7, y: 0.8))
        path.addLine(to: CGPoint(x: 19.5, y: 0.8))
        path.addLine(to: CGPoint(x: 27.2, y: 8.5))
        path.addArc(tangent1End: CGPoint(x: 27.2, y: 31.2), tangent2End: CGPoint(x: 4.5, y: 31.2), radius: 2.5)
        path.addArc(tangent1End: CGPoint(x: 4.5, y: 31.2), tangent2End: CGPoint(x: 4.5, y: 0.8), radius: 2.5)
        path.addArc(tangent1End: CGPoint(x: 4.5, y: 0.8), tangent2End: CGPoint(x: 19.5, y: 0.8), radius: 2.5)
        path.closeSubpath()
    }

    private static let fold = Path { path in
        path.move(to: CGPoint(x: 19.5, y: 0.8))
        path.addArc(tangent1End: CGPoint(x: 19.5, y: 8.5), tangent2End: CGPoint(x: 27.2, y: 8.5), radius: 2)
        path.addLine(to: CGPoint(x: 27.2, y: 8.5))
        path.closeSubpath()
    }
}

extension FileKind.Family {
    var ink: Color {
        let hex = switch self {
        case .pdf: 0xD3302F
        case .word: 0x2A5DB8
        case .sheet: 0x1D7A45
        case .slides: 0xC55A11
        case .archive, .other: 0x5D666C
        case .video: 0x4A55B8
        case .sound: 0xB8317C
        }
        return Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    var drawing: Path {
        func lines(_ strokes: [[(CGFloat, CGFloat)]]) -> Path {
            Path { path in strokes.forEach { path.addLines($0.map { CGPoint(x: $0.0, y: $0.1) }) } }
        }
        switch self {
        case .pdf, .other: return lines([[(9, 6.5), (15.5, 6.5)], [(9, 10), (23, 10)], [(9, 13.5), (19, 13.5)]])
        case .word: return lines([[(9, 6), (11.2, 14), (13.7, 7.5), (16.2, 14), (18.4, 6)]])
        case .sheet:
            return lines([[(9, 9.6), (23, 9.6), (23, 14.6), (9, 14.6), (9, 9.6)], [(9, 12.1), (23, 12.1)], [(13.7, 9.6), (13.7, 14.6)], [(9, 6), (15, 6)]])
        case .slides: return lines([[(10, 14.2), (10, 11.2)], [(14, 14.2), (14, 7)], [(18, 14.2), (18, 9.7)], [(22, 14.2), (22, 11.7)]])
        case .archive:
            return lines([[(14.5, 4), (14.5, 5.5)], [(17, 6), (17, 7.5)], [(14.5, 8), (14.5, 9.5)], [(17, 10), (17, 11.5)], [(14.5, 12), (14.5, 13.5)]])
        case .video: return lines([[(12.5, 5.5), (12.5, 14.3), (19.5, 9.9), (12.5, 5.5)]])
        case .sound: return lines([[(9, 9.3), (9, 11.3)], [(12, 7.3), (12, 13.3)], [(15, 5.3), (15, 14.8)], [(18, 9), (18, 13)], [(21, 9.7), (21, 11.7)]])
        }
    }
}

/// Pour la barre des menus : une page au trait et l'extension, dans la couleur du texte comme les autres symboles.
struct FileGlyph: View {
    let kind: FileKind
    let side: CGFloat

    var body: some View {
        // Le dessin est décrit sur une grille de 32.
        let unit = side / 32
        let text = kind.ext.uppercased().prefix(4)
        ZStack {
            Self.page.applying(CGAffineTransform(scaleX: unit, y: unit))
                .stroke(style: StrokeStyle(lineWidth: 1.7 * unit, lineCap: .round, lineJoin: .round))
            Text(text)
                .font(.system(size: (text.count > 3 ? 8.4 : 10) * unit, weight: .bold))
                .fixedSize()
                .position(x: 16 * unit, y: 22.6 * unit)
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
                    FileIcon(kind: kind, side: 128)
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
