import Foundation
import Testing
@testable import Noyau

struct NoyauTests {
    let calendar: Calendar = {
        var c = Calendar.french
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        return c
    }()

    /// Mardi 22 décembre 2026, 18 h 26.
    var now: Date { at(22, 18, 26) }

    func at(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func text(_ s: String, app: String = "Notes", date: Date? = nil) -> Clip {
        Clip.from(text: s, appName: app, date: date ?? now)!
    }

    @Test func detection() {
        let cases: [(String, ClipKind)] = [
            ("Bonjour Camille, le devis est validé.", .text),
            ("https://developer.apple.com/design/", .link),
            ("Voir https://apple.com pour la suite", .text),
            ("#4F6F80", .color), ("#fff", .color), ("rgb(79, 111, 128)", .color), ("hsl(201, 24%, 41%)", .color),
            ("#1234", .text), ("#réunion", .text), ("rgb(300, 0, 0)", .text),
            ("let board = NSPasteboard.general\nlet count = board.changeCount", .code),
            ("function add(a, b) {\n  return a + b;\n}", .code),
            ("<div class=\"a\">Bonjour</div>\n<!-- fin -->", .code),
            ("14 rue des Tanneurs, 69005 Lyon", .text),
            ("Réunion reportée à 15 h 30 (salle Garance) ; merci", .text),
            ("Total = 30 € à régler avant vendredi.", .text),
            ("Pour info :\n- point 1 ;\n- point 2 ;", .text)
        ]
        for (string, kind) in cases { #expect(Detector.kind(of: string) == kind, "\(string)") }
    }

    @Test func emptyTextIsIgnored() {
        #expect(Clip.from(text: " \n\t", appName: "Notes", date: now) == nil)
    }

    @Test func titles() {
        #expect(text("https://www.apple.com/mac/").title == "apple.com/mac")
        #expect(text("\n  Première ligne \nSeconde").title == "Première ligne")
        #expect(text("Bonjour Camille, le devis est validé. On peut lancer la production.").title == "Bonjour Camille, le devis est validé.")
        #expect(Clip.from(paths: ["/a/b.pdf", "/c.txt", "/d"], appName: "Finder", date: now)?.title == "b.pdf et 2 autres")
    }

    @Test func colorFormats() {
        let color = ColorValue("#4F6F80")!
        #expect(color.rgb == "rgb(79, 111, 128)")
        #expect(color.hsl == "hsl(201, 24%, 41%)")
        #expect(ColorValue("hsl(0, 100%, 50%)") == ColorValue(red: 255, green: 0, blue: 0))
        #expect(ColorValue("hsl(240 100% 50%)") == ColorValue(red: 0, green: 0, blue: 255))
        #expect(ColorValue(red: 0, green: 0, blue: 0).hsl == "hsl(0, 0%, 0%)")
    }

    @Test func pasteFormats() {
        let formats = PasteFormat.all(for: text("Bonjour. La version 3.5 est prête."))
        #expect(formats.map(\.label) == ["D’origine", "Texte", "MAJUSCULES", "Liste"])
        #expect(formats[0].output == .original)
        #expect(formats[2].output == .text("BONJOUR. LA VERSION 3.5 EST PRÊTE."))
        #expect(formats[3].output == .text("• Bonjour.\n• La version 3.5 est prête."))
        #expect(PasteFormat.all(for: text("Une seule phrase.")).count == 3)
        #expect(PasteFormat.all(for: text("https://apple.com/mac")).last?.output == .text("apple.com"))
    }

    @Test func search() {
        let clip = text("Réunion reportée, salle Garance. L’équipe suit.", app: "Messages", date: at(21, 16, 5))
        func hit(_ q: String, _ p: Period = .any) -> Bool { SearchQuery(q, period: p).matches(clip, now: now, calendar: calendar) }
        #expect(hit("reunion GARANCE"))
        #expect(hit("l'equipe"))
        #expect(hit("messages hier"))
        #expect(hit("", .yesterday))
        #expect(!hit("réunion aujourd’hui"))
        #expect(!hit("reunion semaine dernière"))
        #expect(!hit("hiver"))
        #expect(SearchQuery("hierarchie").words == ["hierarchie"])
        #expect(SearchQuery("  ").isEmpty)
    }

    /// La recherche garde le texte préparé de chaque copie : il doit suivre ses changements.
    @Test func searchFollowsChanges() throws {
        var history = History()
        let id = history.add(text("Réunion reportée")).id
        SearchQuery.prepare(history.clips)
        func hit(_ q: String) -> Bool { SearchQuery(q).matches(history.clips[0], now: now, calendar: calendar) }
        #expect(hit("reunion") && hit("reunion"))
        #expect(!hit("devis") && !hit("devis"))
        history.edit(id, title: "", text: "Devis accepté")
        #expect(hit("devis"))
        #expect(!hit("reunion"))
        history.edit(id, title: "Garance", text: nil)
        #expect(hit("garance devis"))
        history.setImageText(id, "Crêtes du Vercors")
        #expect(hit("cretes"))

        // Le texte préparé n'est pas enregistré, et ne change pas l'égalité.
        let saved = try JSONEncoder().encode(history)
        #expect(!String(decoding: saved, as: UTF8.self).contains("searchCache"))
        #expect(try JSONDecoder().decode(History.self, from: saved).clips == history.clips)

        // Devenue un mot de passe, une copie ne se trouve plus par son texte.
        var secret = history.clips[0]
        secret.secretUntil = now
        #expect(!SearchQuery("devis").matches(secret, now: now, calendar: calendar))
    }

    @Test func datesLabels() {
        func label(_ d: Date) -> String { When.label(for: d, now: now, calendar: calendar) }
        #expect(label(now) == "à l’instant")
        #expect(label(at(22, 18, 24)) == "il y a 2 min")
        #expect(label(at(22, 9, 0)) == "il y a 9 h")
        #expect(label(at(21, 17, 5)) == "hier, 17 h 05")
        #expect(label(at(17, 10, 0)) == "jeu. 17 déc.")
        #expect(label(at(17, 10, 0, year: 2025)) == "mer. 17 déc. 2025")
    }

    @Test func shortDates() {
        func short(_ d: Date, grouped: Bool = true) -> String { When.short(for: d, now: now, grouped: grouped, calendar: calendar) }
        #expect(short(now) == "à l’instant")
        #expect(short(at(22, 18, 24)) == "2 min")
        #expect(short(at(21, 17, 5)) == "17 h 05")
        #expect(short(at(21, 17, 5), grouped: false) == "hier, 17 h 05")
        #expect(short(at(17, 10, 0)) == "jeu. 17 déc.")
    }

    @Test func sections() {
        var pinned = text("épinglé", date: at(1, 8, 0)); pinned.pinned = true
        let clips = [text("a"), text("b", date: at(21, 9, 0)), text("c", date: at(17, 9, 0)), text("d", date: at(1, 9, 0)), pinned]
        #expect(ClipSection.group(clips, now: now, calendar: calendar).map(\.title) == ["Épinglés", "Aujourd’hui", "Hier", "Semaine dernière", "Plus ancien"])
    }

    @Test func copyingAgainMovesToTopWithoutDuplicate() {
        var history = History()
        let first = history.add(text("a"))
        history.add(text("b"))
        history.togglePin(first.id)
        let again = history.add(text("a"))
        #expect(history.clips.map(\.text) == ["a", "b"])
        #expect(again.id == first.id)
        #expect(history.clips[0].pinned)
    }

    @Test func numbersSkipPinned() {
        var history = History()
        for i in 0..<12 { history.add(text("t\(i)")) }
        history.togglePin(history.clips[0].id)
        #expect(history.numbered.map(\.text) == (2...10).reversed().map { "t\($0)" })
    }

    @Test func undoKeepsNewCopies() {
        var history = History()
        history.add(text("ancien", date: at(22, 10, 0)))
        history.add(text("supprimé", date: at(22, 11, 0)))
        history.remove(history.clips[0].id)
        history.add(text("nouveau", date: at(22, 12, 0)))
        history.undo()
        #expect(history.clips.map(\.text) == ["nouveau", "supprimé", "ancien"])
        #expect(!history.canUndo)
    }

    @Test func undoDoesNotDuplicateACopyMadeAgain() {
        var history = History()
        history.add(text("a"))
        history.remove(history.clips[0].id)
        history.add(text("a"))
        history.undo()
        #expect(history.clips.count == 1)
    }

    @Test func clearKeepsPinnedAndOlder() {
        var history = History()
        history.add(text("vieux", date: at(22, 17, 0)))
        let pin = history.add(text("épinglé", date: at(22, 18, 23)))
        history.add(text("récent", date: at(22, 18, 24)))
        history.togglePin(pin.id)
        history.clear(lastMinutes: 5, now: now)
        #expect(history.clips.map(\.text) == ["épinglé", "vieux"])
        history.clear(lastMinutes: nil, now: now)
        #expect(history.clips.map(\.text) == ["épinglé"])
    }

    @Test func prune() {
        var history = History()
        let old = history.add(text("vieux épinglé", date: at(1, 9, 0, month: 1)))
        history.togglePin(old.id)
        history.add(text("trop vieux", date: at(1, 9, 0, month: 2)))
        for i in 0..<5 { history.add(text("t\(i)")) }
        let pruned = history.prune(maxAgeDays: 30, maxCount: 3, maxBytes: nil, now: now)
        #expect(pruned)
        #expect(history.clips.map(\.text) == ["t4", "t3", "t2", "vieux épinglé"])
        let prunedAgain = history.prune(maxAgeDays: 30, maxCount: 3, maxBytes: nil, now: now)
        #expect(!prunedAgain)
        #expect(!history.canUndo)
    }

    @Test func pruneBySize() {
        func image(_ name: String, _ bytes: Int) -> Clip {
            var clip = Clip(kind: .image, title: name, imageFile: name, appName: "Capture", date: now, fingerprint: "i:" + name)
            clip.imageBytes = bytes
            return clip
        }
        func titles(_ history: History) -> [String] { history.clips.map(\.title) }
        var history = History()
        let pin = history.add(image("épinglée", 900))
        history.togglePin(pin.id)
        for (name, bytes) in [("a", 10), ("b", 60), ("c", 30), ("d", 40)] { history.add(image(name, bytes)) }
        #expect(history.usage == History.Usage(count: 4, bytes: 140, keptCount: 1, keptBytes: 900))
        var exact = history
        exact.prune(maxAgeDays: nil, maxCount: nil, maxBytes: 140, now: now)
        #expect(exact.clips.count == 5, "pile à la limite : rien ne part")
        // « a » tiendrait encore, mais elle est plus ancienne que « b ».
        let pruned = history.prune(maxAgeDays: nil, maxCount: nil, maxBytes: 100, now: now)
        #expect(pruned)
        #expect(titles(history) == ["d", "c", "épinglée"])
        // La dernière copie reste, même trop grosse.
        history.add(image("e", 500))
        history.prune(maxAgeDays: nil, maxCount: nil, maxBytes: 100, now: now)
        #expect(titles(history) == ["e", "épinglée"])
        // Recopier une image déjà mesurée garde sa taille.
        history.add(Clip(kind: .image, title: "e", appName: "Capture", date: now, fingerprint: "i:e"))
        #expect(history.usage.bytes == 500)
    }

    @Test func oldImagesAreMeasured() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try HistoryFile(folder: folder)
        var history = History()
        history.add(Clip(kind: .image, title: "Image", imageFile: try file.saveImage(Data(count: 1234)), appName: "Capture", date: now, fingerprint: "i:1"))
        history.add(Clip(kind: .image, title: "Perdue", imageFile: "absente.png", appName: "Capture", date: now, fingerprint: "i:2"))
        history.add(text("été"))
        history.measureImages(file.imageSize)
        #expect(history.usage.bytes == 1234 + 5)
        try file.save(history)
        #expect(try file.load().usage.bytes == 1234 + 5)
    }

    @Test func quota() {
        #expect(Quota(used: 132, limit: 500).percent == 26)
        #expect(Quota(used: 499, limit: 500).percent == 99)
        #expect(Quota(used: 29, limit: 100).percent == 29)
        #expect(Quota(used: 499, limit: 500).note(isSize: false) == nil)
        #expect(Quota(used: 520, limit: 500).fraction == 1)
        #expect(Quota(used: 500, limit: 500).note(isSize: false)?.hasPrefix("Plein") == true)
        #expect(Quota(used: 480, limit: 500).note(isSize: true)?.hasPrefix("Presque plein") == true)
        #expect(Quota(used: 900, limit: nil).note(isSize: true) == nil)
        #expect(Quota(used: 900, limit: nil).percent == 0)
    }

    @Test func sizeLimitNeverDeletesWithoutConsent() throws {
        // Des réglages d'avant la limite, avec un historique léger, puis trop gros.
        let old = Data(#"{"maxCount":0}"#.utf8)
        var light = try JSONDecoder().decode(Preferences.self, from: old), heavy = light
        #expect(!light.choseMaxBytes)
        // Tant que rien n'est choisi, le fichier ne prétend pas le contraire.
        #expect(try !JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(light)).choseMaxBytes)
        let lightSettled = light.settleMaxBytes(used: 1000), heavySettled = heavy.settleMaxBytes(used: 600_000_000)
        #expect(lightSettled && heavySettled)
        #expect(light.maxBytes == 500_000_000 && heavy.maxBytes == nil)
        // Le choix est gardé, même si l'historique grossit ou maigrit ensuite.
        for prefs in [light, heavy] {
            var again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
            #expect(again == prefs)
            let settled = again.settleMaxBytes(used: prefs.maxBytes == nil ? 0 : 900_000_000)
            #expect(!settled && again == prefs)
        }
    }

    @Test func stack() {
        var stack = Stack()
        let a = UUID(), b = UUID()
        stack.received(a)
        #expect(stack.ids.isEmpty, "fermée au départ")
        stack.open()
        stack.received(a)
        stack.toggle(b)
        #expect(stack.ids == [a, b])
        stack.toggle(a)
        #expect(stack.ids == [b])
        stack.close()
        #expect(!stack.isOpen)
        #expect(Stack.joinedText([text("un"), text("deux")]) == "un\ndeux")
        #expect(Stack.joinedText([text("un"), Clip.from(paths: ["/a"], appName: "Finder", date: now)!]) == nil)
    }

    @Test func movedPanelComesBack() throws {
        let size = CGSize(width: 860, height: 712)
        let first = CGRect(x: 0, y: 80, width: 1440, height: 790), second = CGRect(x: -1920, y: 0, width: 1920, height: 1050)
        let offset = Placement.offset(of: CGPoint(x: 200, y: 100), in: first)
        #expect(Placement.restored(offset, size: size, visible: first, shadow: 30) == CGPoint(x: 200, y: 100))
        #expect(Placement.restored(offset, size: size, visible: second, shadow: 30) == CGPoint(x: -1720, y: 20))
        // Laissé en partie hors de l'écran : il revient entier, ombre mise à part.
        #expect(Placement.restored(CGPoint(x: 1300, y: -400), size: size, visible: first, shadow: 30) == CGPoint(x: 610, y: 50))

        var preferences = Preferences()
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)).quickPanelOffset == nil)
        preferences.quickPanelOffset = offset
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)) == preferences)
    }

    @Test func dockPlacement() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956), size = CGSize(width: 360, height: 600)
        let bottom = CGRect(x: 0, y: 80, width: 1470, height: 843)
        #expect(Placement.besideDock(size: size, screen: screen, visible: bottom, mouse: CGPoint(x: 700, y: 40)) == CGPoint(x: 520, y: 88))
        // Près du bord : le panneau reste entier à l'écran.
        #expect(Placement.besideDock(size: size, screen: screen, visible: bottom, mouse: CGPoint(x: 1450, y: 40)).x == 1102)
        // Ouverture au clavier, pointeur loin du Dock.
        #expect(Placement.besideDock(size: size, screen: screen, visible: bottom, mouse: CGPoint(x: 100, y: 700)).x == 555)
        let left = CGRect(x: 70, y: 0, width: 1400, height: 923)
        #expect(Placement.besideDock(size: size, screen: screen, visible: left, mouse: CGPoint(x: 30, y: 450)) == CGPoint(x: 78, y: 150))
        let right = CGRect(x: 0, y: 0, width: 1400, height: 923)
        #expect(Placement.besideDock(size: size, screen: screen, visible: right, mouse: CGPoint(x: 1440, y: 450)) == CGPoint(x: 1032, y: 150))
        // Dock masqué automatiquement : le bord vient du pointeur.
        let hidden = CGRect(x: 0, y: 0, width: 1470, height: 923)
        #expect(Placement.besideDock(size: size, screen: screen, visible: hidden, mouse: CGPoint(x: 700, y: 30)) == CGPoint(x: 520, y: 98))
        // Second écran, à gauche du premier.
        let second = CGRect(x: -1920, y: 0, width: 1920, height: 1080), secondVisible = CGRect(x: -1920, y: 80, width: 1920, height: 975)
        #expect(Placement.besideDock(size: size, screen: second, visible: secondVisible, mouse: CGPoint(x: -900, y: 40)) == CGPoint(x: -1080, y: 88))
    }

    @Test func quickPanelStaysOnScreen() {
        let visible = CGRect(x: 0, y: 80, width: 1470, height: 843), size = CGSize(width: 800, height: 680)
        for mouse in [CGPoint(x: 0, y: 0), CGPoint(x: 1470, y: 956), CGPoint(x: 700, y: 500)] {
            let frame = CGRect(origin: Placement.nearMouse(size: size, visible: visible, mouse: mouse), size: size)
            #expect(visible.contains(frame), "\(mouse)")
        }
    }

    @Test func panelShrinksOnSmallScreen() {
        let visible = CGRect(x: 0, y: 60, width: 1024, height: 677), wanted = CGSize(width: 840, height: 690)
        let size = Placement.fit(wanted, in: visible)
        #expect(size == CGSize(width: 840, height: 653))
        let origin = Placement.nearMouse(size: size, visible: visible, mouse: CGPoint(x: 10, y: 758))
        #expect(visible.contains(CGRect(origin: origin, size: size)))
    }

    @Test func fileRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try HistoryFile(folder: folder)
        #expect(try file.load().clips.isEmpty)
        let used = try file.saveImage(Data([1])), unused = try file.saveImage(Data([2]))
        var history = History()
        history.add(text("é"))
        history.add(Clip(kind: .image, title: "Image", imageFile: used, appName: "Capture", date: now, fingerprint: "i:1"))
        try file.save(history)
        #expect(try file.load().clips == history.clips)
        let mode = try FileManager.default.attributesOfItem(atPath: file.file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        try file.cleanImages(keeping: history.imageFiles)
        #expect(FileManager.default.fileExists(atPath: file.imageURL(used).path))
        #expect(!FileManager.default.fileExists(atPath: file.imageURL(unused).path))
    }

    @Test func unreadableFileIsSetAside() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try HistoryFile(folder: folder)
        try Data("abîmé".utf8).write(to: file.file)
        #expect(try file.load().clips.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("historique-illisible") })
        #expect(file.setAside.count == 2)
        try file.save(History())
        try file.removeSetAside()
        #expect(file.setAside.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.file.path))
    }

    @Test func unreadableFileKeepsItsImages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try HistoryFile(folder: folder)
        let name = try file.saveImage(Data([1, 2, 3]))
        try Data("abîmé".utf8).write(to: file.file)
        let history = try file.load()
        // Ce que fait l'app juste après la lecture.
        try file.cleanImages(keeping: history.imageFiles)
        let aside = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasSuffix("-images") })
        #expect(try Data(contentsOf: folder.appendingPathComponent(aside).appendingPathComponent(name)) == Data([1, 2, 3]))
        // L'app peut de nouveau enregistrer des images.
        #expect(FileManager.default.fileExists(atPath: file.imageURL(try file.saveImage(Data([4]))).path))
    }

    @Test func onlyOneCopyUsesTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try HistoryFile(folder: folder).reserve())
        #expect(try !HistoryFile(folder: folder).reserve())
    }

    // MARK: Réglages, collections, modification

    @Test func oldHistoryFileStillLoads() throws {
        let old = """
        {"clips":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"text","title":"Bonjour","text":"Bonjour","paths":[],
        "appName":"Notes","date":0,"pinned":true,"fingerprint":"t:Bonjour"}]}
        """
        let history = try JSONDecoder().decode(History.self, from: Data(old.utf8))
        #expect(history.clips.map(\.title) == ["Bonjour"])
        #expect(history.collections.isEmpty)
        #expect(history.clips.first?.appID == nil)
    }

    @Test func filesShowTheirType() {
        #expect(FileKind(paths: ["/a/Devis.PDF"])?.name == "Document PDF")
        #expect(FileKind(paths: ["/a.docx", "/b.docx"])?.family == .word)
        #expect(FileKind(paths: ["/a.docx", "/b.pdf"]) == nil)
        #expect(FileKind(paths: ["/Dossier"]) == nil)
        #expect(FileKind(paths: ["/Devis v1.2 final"]) == nil)
        #expect(FileKind(paths: ["/notes.txt"])?.name == "Fichier TXT")
        let clip = Clip.from(paths: ["/a/budget.xlsx"], appName: "Finder", date: now)!
        #expect(SearchQuery("excel").matches(clip, now: now))
    }

    @Test func copiesRememberTheirApp() throws {
        var first = text("un"), again = text("un")
        first.appID = "com.apple.Notes"
        again.appID = "com.apple.mail"
        var history = History()
        history.add(first)
        // Recopié depuis une autre app : l'icône suit la dernière.
        let id = history.add(again).id
        history.edit(id, title: "", text: "deux")
        let saved = try JSONDecoder().decode(History.self, from: JSONEncoder().encode(history))
        #expect(saved.clips.map(\.appID) == ["com.apple.mail"])
    }

    @Test func collectionsKeepTheirClips() throws {
        var history = History()
        let a = history.add(text("rangé", date: at(1, 9, 0))), b = history.add(text("libre", date: at(1, 9, 1)))
        let unnamed = history.addCollection("  ")
        #expect(unnamed == nil)
        let added = history.addCollection("Lyon", with: [a.id, a.id])
        let id = try #require(added)
        #expect(history.clips(in: id).map(\.id) == [a.id])
        history.prune(maxAgeDays: 7, maxCount: 1, maxBytes: nil, now: now)
        #expect(history.clips.map(\.id) == [a.id])
        history.clear(lastMinutes: nil, now: now)
        #expect(history.clips.count == 1)
        // Supprimé exprès puis annulé : l'élément retrouve sa collection.
        history.remove([a.id])
        #expect(history.clips(in: id).isEmpty)
        history.undo()
        #expect(history.clips(in: id).map(\.id) == [a.id])
        let again = try JSONDecoder().decode(History.self, from: JSONEncoder().encode(history))
        #expect(again.collections == history.collections)
        history.unfile([a.id], from: id)
        #expect(!history.isKept(history.clips[0]))
        history.removeCollection(id)
        #expect(history.collections.isEmpty)
        _ = b
    }

    @Test func edit() {
        var history = History()
        var clip = text("Bonjour")
        clip.rtf = Data([1])
        let id = history.add(clip).id
        history.edit(id, title: "Bonjour", text: "https://apple.com/fr")
        #expect(history.clips[0].kind == .link)
        #expect(history.clips[0].title == "apple.com/fr")
        #expect(history.clips[0].rtf == nil)
        history.edit(id, title: "Site d’Apple", text: "https://apple.com/fr")
        history.edit(id, title: "Site d’Apple", text: "  ")
        #expect(history.clips[0].text == "https://apple.com/fr")
        // Recopier le même contenu garde le titre choisi.
        history.add(text("https://apple.com/fr"))
        #expect(history.clips.count == 1)
        #expect(history.clips[0].title == "Site d’Apple")
    }

    @Test func secretsNeverReachTheDiskAndExpire() throws {
        var history = History()
        var secret = text("hunter2")
        secret.title = "Mot de passe"
        secret.secretUntil = now.addingTimeInterval(30)
        history.add(secret)
        #expect(!String(decoding: try JSONEncoder().encode(history), as: UTF8.self).contains("hunter2"))
        #expect(!SearchQuery("hunter2").matches(history.clips[0], now: now, calendar: calendar))
        let expiredEarly = history.expireSecrets(now: now)
        #expect(!expiredEarly)
        let expired = history.expireSecrets(now: now.addingTimeInterval(30))
        #expect(expired)
        #expect(history.clips.isEmpty)
        #expect(!history.canUndo)
    }

    @Test func imageText() {
        var clip = Clip(kind: .image, title: "Image 10 × 10", appName: "Capture", date: now, fingerprint: "i:1")
        #expect(PasteFormat.all(for: clip).count == 2)
        clip.imageText = "Crêtes du Vercors\nDépart 8 h 30"
        #expect(SearchQuery("cretes").matches(clip, now: now, calendar: calendar))
        #expect(SearchQuery("départ").imageLine(in: clip) == "Départ 8 h 30")
        #expect(SearchQuery("capture").imageLine(in: clip) == nil)
        #expect(PasteFormat.all(for: clip).last?.output == .text("Crêtes du Vercors\nDépart 8 h 30"))
    }

    @Test func preferences() throws {
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)) == Preferences())
        var p = Preferences()
        #expect(p.updatesAutomatically)
        p.updatesAutomatically = false
        p.maxAgeDays = nil
        p.maxCount = nil
        p.setShortcut(nil, for: .ignoreNext)
        p.setShortcut(Shortcut(key: "K", keyCode: 40, modifiers: .command), for: .edit)
        let again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        #expect(again == p)
        #expect(again.shortcut(.ignoreNext) == nil)
        #expect(again.shortcut(.edit)?.label == "⌘K")
        #expect(p.excludes("com.apple.keychainaccess"))
        p.excludedApps[1].isOn = false
        #expect(!p.excludes("com.apple.keychainaccess"))
        p.resetShortcuts()
        #expect(p.shortcut(.ignoreNext)?.label == "⌥⌘I")
    }

    @Test func damagedPreferences() throws {
        var p = Preferences()
        p.sound = true
        p.excludedApps.append(ExcludedApp(name: "Banque", bundleIDs: ["essai.banque"]))
        var values = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        values["maxCount"] = "beaucoup"
        let rest = Preferences(damaged: try JSONSerialization.data(withJSONObject: values))
        #expect(rest.sound && rest.excludes("essai.banque") && rest.maxCount == 500)
        #expect(!rest.requiresUnlock)
        // Un verrou illisible reste fermé.
        values["requiresUnlock"] = "oui"
        #expect(Preferences(damaged: try JSONSerialization.data(withJSONObject: values)).requiresUnlock)
        #expect(Preferences(damaged: Data("abîmé".utf8)).requiresUnlock)
    }

    @Test func clipboardMarks() {
        #expect(ClipboardMark(types: ["public.utf8-plain-text"]) == nil)
        #expect(ClipboardMark(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]) == .secret)
        #expect(ClipboardMark(types: ["public.utf8-plain-text", "Pasteboard generator type"]) == .passing)
        // Un mot de passe de passage ne doit pas être gardé 30 secondes.
        #expect(ClipboardMark(types: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]) == .passing)
    }

    @Test func shortcuts() {
        var p = Preferences()
        #expect(ShortcutAction.allCases.allSatisfy { !p.isShared($0) && $0.accepts($0.standard) })
        #expect(p.shortcut(.pasteStack)?.label == "⇧⌘↩")
        p.setShortcut(Shortcut(key: "P", keyCode: 35, modifiers: .command), for: .push)
        #expect(p.isShared(.pin) && p.isShared(.push))
        // En AZERTY, une lettre se reconnaît à son caractère, même si sa position change.
        let a = Shortcut(key: "A", keyCode: 0, modifiers: .command)
        #expect(a.matches(keyCode: 12, characters: "a", modifiers: .command))
        #expect(!a.matches(keyCode: 0, characters: "q", modifiers: .command))
        #expect(!ShortcutAction.quickPanel.accepts(Shortcut(key: "V", keyCode: 9, modifiers: .shift)))
        #expect(!ShortcutAction.pin.accepts(Shortcut(key: "P", keyCode: 35, modifiers: [])))
    }

    // MARK: Mises à jour

    func answer(tag: String = "v0.2-57", name: String = "Presse-papiers.zip", digest: String? = "sha256:" + String(repeating: "AB", count: 32),
                url: String = "https://github.com/a/b/Presse-papiers.zip", more: String = "") -> Data {
        let digest = digest.map { "\"\($0)\"" } ?? "null"
        return Data("{\"tag_name\":\"\(tag)\",\"assets\":[{\"name\":\"\(name)\",\"browser_download_url\":\"\(url)\",\"digest\":\(digest)}]\(more)}".utf8)
    }

    @Test func release() throws {
        let release = try #require(Release(answer: answer()))
        #expect(release.version == "0.2")
        #expect(release.build == 57)
        #expect(release.sha256 == String(repeating: "ab", count: 32))
        #expect(release.isUseful(current: 56, refused: nil))
        #expect(!release.isUseful(current: 57, refused: nil))
        #expect(!release.isUseful(current: 58, refused: nil))
        #expect(!release.isUseful(current: 56, refused: 57))
        #expect(release.isUseful(current: 55, refused: 56))
        #expect(release.size == 0 && release.news.isEmpty)
        let body = "- Première nouveauté.\\n- Deuxième.\\n\\nPour installer : télécharge le fichier.\\n- Autre liste"
        let noted = try #require(Release(answer: answer(more: ",\"body\":\"\(body)\"")))
        #expect(noted.news == ["Première nouveauté.", "Deuxième."])
        #expect(noted.label == "0.2 (57)")
    }

    @Test func updateSteps() {
        func all(_ state: UpdateState) -> [UpdateStep.Status] { UpdateStep.allCases.map(state.status) }
        #expect(all(.searching) == [.running, .waiting, .waiting, .waiting])
        let loading = UpdateState.downloading("0.3 (74)", received: 300, total: 1200)
        #expect(all(loading) == [.done, .running, .waiting, .waiting])
        #expect(loading.fraction == 0.25)
        #expect(UpdateState.downloading("0.3 (74)", received: 300, total: 0).fraction == 0)
        #expect(all(.ready("0.3 (74)")) == [.done, .done, .done, .waiting])
        #expect(all(.restarting("0.3 (74)")) == [.done, .done, .done, .running])
        #expect(all(.installed("0.3 (74)")) == [.done, .done, .done, .done])
        #expect(all(.failed(.download, "")) == [.done, .failed, .waiting, .waiting])
        #expect(all(.rolledBack("0.3 (74)")) == [.done, .done, .done, .failed])
        #expect(!UpdateState.upToDate.showsSteps)
        #expect(loading.isBusy && !UpdateState.ready("0.3 (74)").isBusy)
    }

    @Test func updateMessages() {
        func ready(_ hold: UpdateWait?, stack: Int = 0, automatic: Bool = true) -> String {
            UpdateState.ready("0.3 (74)").message(hold: hold, stackCount: stack, automatic: automatic, current: "0.3 (73)")
        }
        #expect(ready(.stack, stack: 2) == "Elle s’installera quand la pile sera vide. Redémarrer maintenant effacerait les 2 éléments en attente.")
        #expect(ready(.ignoreNext, automatic: false) == "Installe-la après la prochaine copie. Redémarrer maintenant ferait enregistrer la prochaine copie.")
        #expect(ready(.windows) == ready(nil))
        for wait in [UpdateWait.stack, .pause, .ignoreNext, .editing, .library, .settings, .windows] {
            #expect(wait.allowsInstall == (wait.loss(stackCount: 1) == nil))
        }
    }

    @Test func updateOutcome() {
        let note = UpdateNote(version: "0.3", build: 74, news: [], asked: true)
        #expect(note.outcome(current: 74, refused: nil) == .installed("0.3 (74)"))
        #expect(note.outcome(current: 73, refused: 74) == .rolledBack("0.3 (74)"))
        #expect(note.outcome(current: 73, refused: 60) == nil)
        #expect(note.outcome(current: 75, refused: nil) == nil)
    }

    @Test func updateWaits() {
        func wait(stackIsEmpty: Bool = true, paused: Bool = false, ignoresNext: Bool = false, editing: Bool = false, library: Bool = false,
                  settings: Bool = false, others: Bool = false) -> UpdateWait? {
            UpdateWait(stackIsEmpty: stackIsEmpty, paused: paused, ignoresNext: ignoresNext, editing: editing, library: library,
                       settings: settings, others: others)
        }
        #expect(wait() == nil)
        #expect(wait(stackIsEmpty: false, paused: true, library: true) == .stack)
        #expect(wait(paused: true, settings: true) == .pause)
        #expect(wait(ignoresNext: true, library: true) == .ignoreNext)
        #expect(wait(editing: true, library: true) == .editing)
        #expect(wait(library: true) == .library)
        #expect(wait(settings: true) == .settings)
        #expect(wait(library: true, settings: true) == .windows)
        #expect(wait(others: true) == .windows)
        // Relancer l'app ne doit rien faire perdre sans prévenir.
        for lost in [UpdateWait.stack, .pause, .ignoreNext, .editing] { #expect(!lost.allowsInstall) }
        for open in [UpdateWait.library, .settings, .windows] { #expect(open.allowsInstall) }
        #expect(UpdateWait.library.when() == "quand tu fermeras la bibliothèque")
        #expect(UpdateWait.library.when(inside: .library) == "quand tu fermeras cette fenêtre")
        #expect(UpdateWait.windows.when(inside: .library) == "quand tu fermeras les fenêtres de l’app")
    }

    @Test func unusableReleases() {
        #expect(Release(answer: answer(tag: "captures")) == nil)
        #expect(Release(answer: answer(tag: "v0.2")) == nil)
        #expect(Release(answer: answer(name: "autre.zip")) == nil)
        #expect(Release(answer: answer(digest: nil)) == nil)
        #expect(Release(answer: answer(digest: "sha256:abc")) == nil)
        #expect(Release(answer: answer(url: "http://github.com/a")) == nil)
        #expect(Release(answer: Data("{\"message\":\"Not Found\"}".utf8)) == nil)
    }
}
