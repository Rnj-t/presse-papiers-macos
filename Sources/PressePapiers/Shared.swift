import AppKit
import ImageIO
import Noyau
import SwiftUI

extension ClipKind {
    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .color: "drop"
        case .code: "chevron.left.chevron.right"
        case .image: "photo"
        case .file: "doc"
        }
    }
}

extension Clip {
    /// Couleur de l'élément, s'il en est une.
    var color: Color? {
        guard kind == .color, let value = ColorValue(text) else { return nil }
        return Color(red: Double(value.red) / 255, green: Double(value.green) / 255, blue: Double(value.blue) / 255)
    }

    /// Vrai s'il faut écrire en noir sur cette couleur.
    var isLightColor: Bool {
        guard kind == .color, let value = ColorValue(text) else { return false }
        return 0.299 * Double(value.red) + 0.587 * Double(value.green) + 0.114 * Double(value.blue) > 160
    }
}

/// Miniatures gardées en mémoire, pour ne pas relire les images à chaque affichage.
@MainActor
enum Thumbnails {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ clip: Clip, store: HistoryFile, pixels: Int) -> NSImage? {
        guard let file = clip.imageFile else { return nil }
        let key = "\(file)-\(pixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithURL(store.imageURL(file) as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: thumbnail, size: .zero)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Icônes des apps installées, gardées en mémoire.
@MainActor
enum AppIcons {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for clip: Clip) -> NSImage? { icon(ids: clip.appID.map { [$0] } ?? [], name: clip.appName) }

    /// Cherche par identifiant, puis par nom. `nil` si l'app n'est plus installée.
    static func icon(ids: [String], name: String) -> NSImage? {
        let key = (ids + [name]).joined(separator: "\n") as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let byID = ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }.first
        guard let path = byID ?? pathsByName[name] else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(icon, forKey: key)
        return icon
    }

    /// Les anciennes copies ne gardent que le nom de l'app, dans la langue du Mac.
    private static let pathsByName: [String: String] = {
        let files = FileManager.default
        func apps(in folder: String, depth: Int) -> [String] {
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).flatMap { name -> [String] in
                let path = folder + "/" + name
                if name.hasSuffix(".app") { return [path] }
                return depth > 0 && !name.hasPrefix(".") ? apps(in: path, depth: depth - 1) : []
            }
        }
        let paths = apps(in: "/Applications", depth: 1) + apps(in: NSHomeDirectory() + "/Applications", depth: 1)
            + apps(in: "/System/Applications", depth: 1) + apps(in: "/System/Library/CoreServices", depth: 0)
        var found: [String: String] = [:]
        for path in paths {
            let shown = files.displayName(atPath: path)
            let name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
            if found[name] == nil { found[name] = path }
        }
        return found
    }()
}

/// L'icône d'une app, à côté de son nom.
struct AppIcon: View {
    let image: NSImage
    let side: CGFloat

    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

/// L'app d'origine d'un élément : son icône, ou un symbole neutre si elle est introuvable.
struct AppTile: View {
    let clip: Clip
    var side: CGFloat = 32

    var body: some View {
        if let icon = AppIcons.icon(for: clip) {
            AppIcon(image: icon, side: side)
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: side * 0.5))
                .frame(width: side, height: side)
                .background(Color.fill, in: RoundedRectangle(cornerRadius: side / 4))
                .accessibilityHidden(true)
        }
    }
}

/// Le type du contenu copié : un petit symbole, ou une pastille de la couleur copiée.
struct KindMark: View {
    let clip: Clip
    let hidden: Bool
    var side: CGFloat = 13

    var body: some View {
        Group {
            if !hidden, !clip.isSecret, let color = clip.color {
                Circle().fill(color).overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5)).padding(1)
            } else {
                Image(systemName: clip.kind.symbol).resizable().scaledToFit().fontWeight(.medium).padding(side * 0.08)
            }
        }
        .frame(width: side, height: side)
        .help(clip.kind.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(clip.kind.label)
    }
}

/// Vignette d'une image, à droite de sa ligne.
struct ClipThumbnail: View {
    let image: NSImage
    let size: CGSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Image(nsImage: image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// Titre, type et provenance d'un élément.
struct ClipLabel: View {
    let clip: Clip
    let hidden: Bool
    let now: Date
    var selected = false
    var query = SearchQuery("")

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            highlighted(hidden ? "••••••••••••" : clip.title, words: hidden ? [] : query.words).fontWeight(.medium)
            HStack(spacing: 5) {
                KindMark(clip: clip, hidden: hidden)
                ClipOrigin(clip: clip, now: now, query: hidden ? SearchQuery("") : query)
            }
            .foregroundStyle(selected ? Color.white : Color.ink2)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// « Mail, il y a 2 min », ou la ligne de l'image qui contient le mot cherché.
struct ClipOrigin: View {
    let clip: Clip
    let now: Date
    let query: SearchQuery

    var body: some View {
        highlighted(text, words: query.words).font(.system(size: 11)).lineLimit(1)
    }

    private var text: String {
        if clip.isSecret { return "\(clip.appName), effacé après 30 secondes" }
        if let line = query.imageLine(in: clip) { return "Dans l’image : \(line)" }
        return "\(clip.appName), \(When.label(for: clip.date, now: now))"
    }
}

/// Champ de recherche qui prend le clavier dès l'ouverture du panneau.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let placeholder: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusedTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.placeholderString = placeholder
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }

    final class FocusedTextField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
        }
    }
}

extension View {
    /// Verre du système. `tint` ajoute un voile de la couleur des fenêtres, pour les zones où l'on lit du texte.
    func glassCard(_ radius: CGFloat, tint: Double = 0) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let glass = tint == 0 ? Glass.regular : Glass.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(tint))
        return clipShape(shape).glassEffect(glass, in: shape)
    }
}

/// Bandeau « autorisation manquante » ou « en pause ».
struct Notice: View {
    let text: String
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(text)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(button, action: action).buttonStyle(.pill)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.fill, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Aperçu d'un texte copié avec sa mise en forme.
@MainActor
enum RichText {
    private static var last: (id: UUID, text: AttributedString?)?

    static func preview(_ clip: Clip) -> AttributedString? {
        guard clip.kind == .text, let rtf = clip.rtf, rtf.count < 200_000 else { return nil }
        if let last, last.id == clip.id { return last.text }
        let text = NSAttributedString(rtf: rtf, documentAttributes: nil).map { source in
            let copy = NSMutableAttributedString(attributedString: source)
            let all = NSRange(location: 0, length: copy.length)
            // Les couleurs d'origine seraient illisibles en mode sombre.
            copy.removeAttribute(.foregroundColor, range: all)
            copy.removeAttribute(.backgroundColor, range: all)
            return AttributedString(copy)
        }
        last = (clip.id, text)
        return text
    }
}
