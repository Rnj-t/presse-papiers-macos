import AppKit
import Noyau
import SwiftUI

/// `--demo` : historique d'exemple dans un dossier temporaire, pour les captures d'écran. Le vrai historique n'est pas lu.
@MainActor
enum Demo {
    static let isOn = CommandLine.arguments.contains("--demo")
    /// Montre l'écran verrouillé, sans demander Touch ID.
    static let isLocked = isOn && CommandLine.arguments.contains("--verrou")

    /// Fait comme si une mise à jour était prête (`--maj`), ou en était à une autre étape (`--etape nom`).
    static var update: UpdateState? {
        guard isOn else { return nil }
        let arguments = CommandLine.arguments, new = "\(Updater.version) (\(Updater.build + 1))"
        let name = arguments.firstIndex(of: "--etape").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        switch name {
        case "ajour": return .upToDate
        case "recherche": return .searching
        case "telechargement": return .downloading(new, received: 636_000, total: 1_200_000)
        case "verification": return .verifying(new)
        case "redemarrage": return .restarting(new)
        case "installee": return .installed(Updater.label)
        case "erreur": return .failed(.download, "Pas de réponse de GitHub. Vérifie ta connexion.")
        case "retour": return .rolledBack(new)
        default: return arguments.contains("--maj") ? .ready(new) : nil
        }
    }

    /// `--limites sans` retire les limites. Les autres noms remplissent l'historique, voir `filling`.
    private static var limits: String? {
        let arguments = CommandLine.arguments
        return arguments.firstIndex(of: "--limites").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    /// Les vieilles copies à ajouter, et la place que tout l'historique doit occuper.
    private static var filling: (clips: Int, bytes: Int?) {
        switch limits {
        case "plein", "confirmation": (500, nil)
        case "moitie": (248, 320_000_000)
        case "presque": (373, 480_000_000)
        case "taille": (208, 500_000_000)
        default: (0, nil)
        }
    }

    /// `--limites confirmation` : choisit une limite plus basse, pour montrer la demande d'accord.
    static func lowerLimit(_ model: AppModel) {
        guard limits == "confirmation" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            model.setLimits(days: model.prefs.maxAgeDays, count: 100, bytes: model.prefs.maxBytes)
        }
    }

    static var preferences: Preferences {
        var preferences = Preferences()
        if limits == "sans" {
            preferences.maxCount = nil
            preferences.maxBytes = nil
        }
        return preferences
    }

    static let news = ["Affiche chaque étape d’une mise à jour, et la version de l’app."]

    static func makeStore() throws -> HistoryFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Presse-papiers-demo", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        let store = try HistoryFile(folder: folder)
        let now = Date()
        let texts: [(String, String, Double)] = [
            ("Contrat de maintenance de l’atelier. Le prestataire assure deux visites par an.", "Pages", 26 * 60),
            ("Acompte de 30 % à la commande, solde à la livraison.", "Notes", 25 * 60),
            ("14 rue des Tanneurs, 69005 Lyon", "Plans", 60), ("#4F6F80", "Figma", 14),
            ("let board = NSPasteboard.general\nlet count = board.changeCount", "Xcode", 12),
            ("https://developer.apple.com/design/", "Safari", 6),
            ("Bonjour Camille, le devis est validé. On peut lancer la production dès lundi.", "Mail", 2)
        ]
        // Notes n'est pas ici : son icône doit se retrouver par le nom, comme pour les anciennes copies.
        let ids = ["Pages": "com.apple.iWork.Pages", "Plans": "com.apple.Maps", "Figma": "com.figma.Desktop", "Xcode": "com.apple.dt.Xcode",
                   "Safari": "com.apple.Safari", "Mail": "com.apple.mail"]
        var history = History()
        for index in 0..<filling.clips {
            Clip.from(text: "Note \(index + 1)", appName: "Notes", date: now.addingTimeInterval(Double(index - 5000) * 60)).map { _ = history.add($0) }
        }
        for (index, (text, app, minutes)) in texts.enumerated() {
            guard var clip = Clip.from(text: text, rtf: app == "Mail" ? georgia(text) : nil, appName: app, date: now.addingTimeInterval(-minutes * 60)) else { continue }
            clip.appID = ids[app]
            history.add(clip)
            if [2, 3].contains(index) { history.togglePin(clip.id) }
            if index == 3, let png = picture() {
                var image = Clip(kind: .image, title: "Capture d’écran, crêtes", imageFile: try store.saveImage(png), appName: "Capture",
                                 date: now.addingTimeInterval(-13 * 60), fingerprint: "i:demo")
                image.appID = "com.apple.screenshot.launcher"
                history.add(image)
            }
        }
        let documents = store.folder.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let files: [(String, Int, String)] = [
            ("Note-vocale.m4a", 610_000, "com.apple.MobileSMS"), ("Photos-Vercors.zip", 18_000_000, "com.apple.MobileSMS"),
            ("Projet-client.pptx", 3_200_000, "com.apple.finder"), ("Planning-chantier.xlsx", 68_000, "com.apple.mail"),
            ("Compte-rendu.docx", 42_000, "com.apple.mail"), ("Devis-atelier.pdf", 184_000, "com.apple.finder")
        ]
        for (index, (name, bytes, app)) in files.enumerated() where CommandLine.arguments.contains("--fichiers") {
            let url = documents.appendingPathComponent(name)
            try (name.hasSuffix(".pdf") ? quote() : Data(count: bytes)).write(to: url)
            let appName = ["com.apple.MobileSMS": "Messages", "com.apple.finder": "Finder"][app] ?? "Mail"
            guard var clip = Clip.from(paths: [url.path], appName: appName, date: now.addingTimeInterval(Double(index - 7) * 10)) else { continue }
            clip.appID = app
            history.add(clip)
        }
        let clipIDs = history.clips.map(\.id)
        history.addCollection("Réponses types", with: [clipIDs[0]])
        history.addCollection("Chantier Lyon", with: Array(clipIDs.suffix(3)))
        history.addCollection("Charte graphique", with: history.clips.filter { $0.kind == .color || $0.kind == .image }.map(\.id))
        // Une seule copie prend toute la place qui manque : seule sa taille compte pour les barres.
        if let bytes = filling.bytes, var clip = Clip.from(text: "Affiche", appName: "Notes", date: now) {
            clip.imageBytes = bytes - history.usage.bytes - clip.bytes
            history.add(clip)
        }
        try store.save(history)
        return store
    }

    /// Le fond et la fausse fenêtre Notes.
    private(set) static var windows: [NSWindow] = []

    /// Le fond d'écran de la maquette (`--fond fichier.svg`) et une fausse fenêtre Notes, pour juger le verre.
    static func showBackdrop() {
        let arguments = CommandLine.arguments
        if arguments.contains("--sombre") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        guard let screen = NSScreen.main, let index = arguments.firstIndex(of: "--fond"), arguments.indices.contains(index + 1),
              let image = NSImage(contentsOfFile: arguments[index + 1]) else { return }
        let dark = arguments.contains("--sombre")
        show(screen.frame, style: .borderless) {
            Image(nsImage: image).resizable().scaledToFill().brightness(dark ? -0.35 : 0)
        }
        let area = screen.visibleFrame
        show(CGRect(x: area.minX + 40, y: area.minY + 40, width: area.width * 0.46, height: area.height - 90), style: [.titled, .closable]) {
            VStack(alignment: .leading, spacing: 11) {
                Text("Compte rendu atelier").font(.system(size: 22, weight: .bold))
                Text("Points à transmettre à l’équipe avant la fin de journée :")
                Text("Réunion reportée à 15 h 30, salle Garance")
            }
            .font(.system(size: 14))
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
        }
        Log.write("écran \(screen.frame.size) x\(screen.backingScaleFactor), transparence réduite : \(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)")
    }

    private static func show(_ frame: CGRect, style: NSWindow.StyleMask, @ViewBuilder content: () -> some View) {
        let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: content())
        hosting.sizingOptions = []
        window.title = "Notes"
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFront(nil)
        windows.append(window)
    }

    /// L'affiche de la maquette.
    private static func picture() -> Data? {
        let size = CGSize(width: 1280, height: 800)
        let image = NSImage(size: size, flipped: true) { rect in
            func color(_ hex: Int) -> NSColor {
                NSColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
            }
            func hill(_ hex: Int, _ start: CGFloat, _ points: [(CGFloat, CGFloat, CGFloat)]) {
                let path = NSBezierPath()
                path.move(to: CGPoint(x: 0, y: size.height))
                path.line(to: CGPoint(x: 0, y: start))
                for (x, y, bend) in points {
                    let from = path.currentPoint, middle = (from.x + x) / 2
                    path.curve(to: CGPoint(x: x, y: y), controlPoint1: CGPoint(x: middle, y: from.y - bend), controlPoint2: CGPoint(x: middle, y: y + bend))
                }
                path.line(to: CGPoint(x: size.width, y: size.height))
                color(hex).setFill()
                path.fill()
            }
            color(0xDCE2E2).setFill()
            rect.fill()
            color(0xF8F9F7).setFill()
            NSBezierPath(ovalIn: CGRect(x: 888, y: 192, width: 240, height: 240)).fill()
            hill(0x7C8C93, 448, [(600, 384, 90), (1280, 384, 70)])
            hill(0x334147, 600, [(760, 552, 80), (1280, 568, 40)])
            func write(_ text: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight) {
                (text as NSString).draw(at: CGPoint(x: 80, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(0x0B3641)])
            }
            write("Crêtes du Vercors", 140, 84, .bold)
            write("Départ 8 h 30, refuge des Aiguilles", 256, 50, .semibold)
            return true
        }
        return image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }

    /// Un devis de deux pages.
    private static func quote() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for page in 1...2 {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSColor(red: 0.31, green: 0.44, blue: 0.5, alpha: 1).setFill()
            CGRect(x: 0, y: 816, width: 595, height: 26).fill()
            CGRect(x: 50, y: 530, width: 495, height: 40).fill()
            ((page == 1 ? "Devis" : "Conditions") as NSString).draw(at: CGPoint(x: 50, y: 715), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 54)])
            for (index, line) in ["Établi en chêne  1 480 €", "Rayonnages  920 €", "Pose et réglages  640 €", "Livraison à Lyon  160 €"].enumerated() {
                (line as NSString).draw(at: CGPoint(x: 60, y: 485 - CGFloat(index) * 46), withAttributes: [.font: NSFont.systemFont(ofSize: 22)])
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private static func georgia(_ text: String) -> Data? {
        guard let font = NSFont(name: "Georgia", size: 15) else { return nil }
        let string = NSAttributedString(string: text, attributes: [.font: font])
        return string.rtf(from: NSRange(location: 0, length: string.length))
    }
}
