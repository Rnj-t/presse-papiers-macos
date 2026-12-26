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

    /// Parcourt les apps à l'avance, pour ne pas ralentir la première ouverture d'un panneau.
    static func prepare() { Task.detached(priority: .utility) { _ = pathsByName } }

    /// Les anciennes copies ne gardent que le nom de l'app, dans la langue du Mac.
    private nonisolated static let pathsByName: [String: String] = {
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

/// L'icône de l'app d'origine, à côté du texte. Rien si l'app est introuvable : son nom suffit.
struct SourceIcon: View {
    let clip: Clip
    var side: CGFloat = 15

    var body: some View {
        if let icon = AppIcons.icon(for: clip) {
            // Les icônes de macOS ont une marge transparente.
            AppIcon(image: icon, side: side * 1.2).frame(width: side, height: side)
        }
    }
}

/// Case carrée du type de contenu : symbole, couleur copiée, miniature ou type de fichier.
struct ClipTile: View {
    let clip: Clip
    let store: HistoryFile
    /// Vrai pour montrer seulement le symbole.
    let hidden: Bool
    var selected = false
    var side: CGFloat = 32
    /// Vrai pour dessiner un fichier au trait et sans couleur, comme les autres symboles.
    var plain = false

    var body: some View {
        Group {
            if !hidden, !plain, let kind = clip.fileKind { FileIcon(kind: kind, side: side) } else { square }
        }
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String { hidden ? clip.kind.label : clip.typeLabel }

    private var square: some View {
        Group {
            if !hidden, let image = Thumbnails.image(clip, store: store, pixels: 96) {
                Image(nsImage: image).resizable().scaledToFill()
            } else if !hidden, let kind = clip.fileKind {
                FileGlyph(kind: kind, side: side)
            } else {
                Image(systemName: clip.kind.symbol).font(.system(size: side * 0.46, weight: .medium))
            }
        }
        .foregroundStyle(clip.isLightColor && !hidden ? Color.black : selected || (clip.color != nil && !hidden) ? Color.white : Color.primary)
        .frame(width: side, height: side)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: side / 4))
    }

    private var background: Color {
        if !hidden, let color = clip.color { return color }
        return selected ? .white.opacity(0.2) : .fill
    }
}

/// Titre et provenance d'un élément.
struct ClipLabel: View {
    let clip: Clip
    let hidden: Bool
    let now: Date
    var selected = false
    var query = SearchQuery("")

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            highlighted(hidden ? "••••••••••••" : clip.title, words: hidden ? [] : query.words).fontWeight(.medium)
            HStack(spacing: 6) {
                SourceIcon(clip: clip)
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
    /// Vrai pour le champ complet du système. Faux dans une capsule qui a déjà sa loupe.
    var framed = false

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField
        if framed {
            let search = FocusedSearchField()
            // Le bouton qui vide le champ passe par l'action, pas par le délégué.
            search.target = context.coordinator
            search.action = #selector(Coordinator.searched)
            search.controlSize = .extraLarge
            field = search
        } else {
            field = FocusedTextField()
            field.isBordered = false
            field.drawsBackground = false
        }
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

        @objc func searched(_ field: NSSearchField) { text.wrappedValue = field.stringValue }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }

    final class FocusedSearchField: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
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
    /// Verre du système, sans teinte : son opacité suit le réglage « Liquid Glass » du Mac.
    func glassCard(_ radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return clipShape(shape).glassEffect(.regular, in: shape)
    }
}

/// Bandeau « autorisation manquante » ou « en pause ».
struct Notice: View {
    var title: String?
    let text: String
    let button: String?
    let action: () -> Void
    /// Un bouton pour fermer le bandeau, s'il peut l'être.
    var close: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let title { Text(title).fontWeight(.semibold) }
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 11))
            .frame(maxWidth: .infinity, alignment: .leading)
            if let button { Button(button, action: action).buttonStyle(.pill) }
            if let close {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).frame(width: 20, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help("Fermer")
                    .accessibilityLabel("Fermer")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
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
