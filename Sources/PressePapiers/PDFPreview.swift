import Noyau
import PDFKit
import SwiftUI

/// Première page d'un PDF, et son nombre de pages.
final class PDFPreview: @unchecked Sendable {
    let image: NSImage
    let pages: Int
    let modified: Date?

    init(image: NSImage, pages: Int, modified: Date?) {
        self.image = image
        self.pages = pages
        self.modified = modified
    }
}

/// Miniatures de PDF, préparées en arrière-plan et gardées en mémoire.
@MainActor
enum PDFPreviews {
    private static let cache: NSCache<NSString, PDFPreview> = {
        let cache = NSCache<NSString, PDFPreview>()
        cache.countLimit = 100
        return cache
    }()
    private static var loading: [String: Task<PDFPreview?, Never>] = [:]

    static func cached(_ path: String) -> PDFPreview? { cache.object(forKey: path as NSString) }

    /// `nil` si le fichier est introuvable, protégé par un mot de passe, ou si macOS en refuse la lecture.
    static func load(_ path: String) async -> PDFPreview? {
        if let task = loading[path] { return await task.value }
        let known = cached(path)
        let task = Task.detached(priority: .userInitiated) { read(path, known: known) }
        loading[path] = task
        let preview = await task.value
        loading[path] = nil
        if let preview { cache.setObject(preview, forKey: path as NSString) } else { cache.removeObject(forKey: path as NSString) }
        return preview
    }

    private nonisolated static func read(_ path: String, known: PDFPreview?) -> PDFPreview? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let modified = attributes[.modificationDate] as? Date
        if let known, known.modified == modified { return known }
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)), !document.isLocked, let page = document.page(at: 0) else { return nil }
        return PDFPreview(image: page.thumbnail(of: CGSize(width: 600, height: 600), for: .cropBox), pages: document.pageCount, modified: modified)
    }
}

extension Clip {
    /// Le chemin, si l'élément est un seul fichier PDF.
    var pdfPath: String? { fileKind?.family == .pdf && paths.count == 1 ? paths.first : nil }
}

/// Donne la miniature du PDF à son contenu dès qu'elle est prête, `nil` en attendant ou pour un autre fichier.
struct PDFLoader<Content: View>: View {
    let path: String?
    @ViewBuilder let content: (PDFPreview?) -> Content

    var body: some View {
        if let path { Loaded(path: path, content: content).id(path) } else { content(nil) }
    }

    private struct Loaded: View {
        let path: String
        let content: (PDFPreview?) -> Content
        @State private var preview: PDFPreview?

        var body: some View {
            content(preview ?? PDFPreviews.cached(path))
                .task { preview = await PDFPreviews.load(path) }
        }
    }
}

/// La première page, au format conservé, avec un filet fin autour.
struct PDFPageImage: View {
    let preview: PDFPreview
    let size: CGSize

    var body: some View {
        let page = preview.image.size
        let scale = min(size.width / max(page.width, 1), size.height / max(page.height, 1))
        let shape = RoundedRectangle(cornerRadius: size.height > 60 ? 3 : 1.5)
        Image(nsImage: preview.image).resizable().interpolation(.high)
            .frame(width: page.width * scale, height: page.height * scale)
            .background(.white)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(white: 0.5).opacity(0.5), lineWidth: 0.5))
    }
}

/// Étiquette « PDF », posée sur la première page.
struct PDFTag: View {
    let width: CGFloat, height: CGFloat

    var body: some View {
        Text("PDF").font(.system(size: height * 0.76, weight: .bold)).foregroundStyle(.white).fixedSize()
            .frame(width: width, height: height)
            .background(Color(red: 0.2, green: 0.26, blue: 0.29), in: RoundedRectangle(cornerRadius: height * 0.24))
    }
}
