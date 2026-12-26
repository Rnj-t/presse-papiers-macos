import Foundation

/// Un dossier nommé. Ranger un élément ne le déplace pas : il reste aussi dans l'historique.
public struct ClipCollection: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var clipIDs: [UUID]

    public init(id: UUID = UUID(), name: String, clipIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.clipIDs = clipIDs
    }
}

/// L'historique, de la copie la plus récente à la plus ancienne.
public struct History: Codable, Sendable {
    public private(set) var clips: [Clip] = []
    /// Ce que « Annuler » remettra. Non enregistré sur le disque.
    public private(set) var removed: [Clip] = []

    public private(set) var collections: [ClipCollection] = []

    enum CodingKeys: String, CodingKey { case clips, collections }

    public init(clips: [Clip] = []) { self.clips = clips }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        clips = try box.decode([Clip].self, forKey: .clips)
        let known = Set(clips.map(\.id))
        // Absent des fichiers écrits avant la bibliothèque.
        collections = (try box.decodeIfPresent([ClipCollection].self, forKey: .collections) ?? []).map {
            ClipCollection(id: $0.id, name: $0.name, clipIDs: $0.clipIDs.filter(known.contains))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(clips.filter { !$0.isSecret }, forKey: .clips)
        try box.encode(collections, forKey: .collections)
    }

    /// Recopier un contenu déjà présent le remonte en tête, sans doublon et sans perdre son épingle.
    @discardableResult
    public mutating func add(_ clip: Clip) -> Clip {
        var clip = clip
        if let index = clips.firstIndex(where: { $0.fingerprint == clip.fingerprint }) {
            let old = clips.remove(at: index)
            clip.id = old.id
            clip.pinned = old.pinned
            if old.imageFile != nil {
                clip.imageFile = old.imageFile
                clip.imageBytes = old.imageBytes
            }
            clip.imageText = old.imageText
            if old.named == true {
                clip.named = true
                clip.title = old.title
            }
        }
        clips.insert(clip, at: 0)
        return clip
    }

    public func clip(_ id: UUID) -> Clip? { clips.first { $0.id == id } }

    private mutating func change(_ id: UUID, _ body: (inout Clip) -> Void) {
        if let index = clips.firstIndex(where: { $0.id == id }) { body(&clips[index]) }
    }

    public mutating func togglePin(_ id: UUID) { change(id) { $0.pinned.toggle() } }
    public mutating func setPinned(_ ids: Set<UUID>, _ pinned: Bool) { ids.forEach { change($0) { $0.pinned = pinned } } }
    public mutating func setImageText(_ id: UUID, _ text: String) { change(id) { $0.imageText = text } }

    public mutating func remove(_ id: UUID) { remove([id]) }
    public mutating func remove(_ ids: Set<UUID>) { take { ids.contains($0.id) } }

    /// Change le titre, et le texte s'il est donné. Un texte modifié perd sa mise en forme d'origine.
    public mutating func edit(_ id: UUID, title: String, text: String?) {
        change(id) { clip in
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let renamed = !title.isEmpty && title != clip.title
            if let text, text != clip.text, clip.isEditable,
               let new = Clip.from(text: text, appName: clip.appName, date: clip.date) {
                clip.kind = new.kind
                clip.text = text
                clip.rtf = nil
                clip.html = nil
                clip.fingerprint = new.fingerprint
                if clip.named != true { clip.title = new.title }
            }
            if renamed {
                clip.title = title
                clip.named = true
            }
        }
    }

    /// Supprime les mots de passe arrivés à terme, sans « Annuler ».
    @discardableResult
    public mutating func expireSecrets(now: Date) -> Bool {
        let before = clips.count
        clips.removeAll { $0.secretUntil.map { $0 <= now } ?? false }
        removed.removeAll(where: \.isSecret)
        return clips.count != before
    }

    // MARK: Collections

    public func isKept(_ clip: Clip) -> Bool { clip.pinned || collections.contains { $0.clipIDs.contains(clip.id) } }

    public func clips(in id: UUID) -> [Clip] {
        guard let ids = collections.first(where: { $0.id == id }).map({ Set($0.clipIDs) }) else { return [] }
        return clips.filter { ids.contains($0.id) }
    }

    @discardableResult
    public mutating func addCollection(_ name: String, with ids: [UUID] = []) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let new = ClipCollection(name: name)
        collections.append(new)
        file(ids, in: new.id)
        return new.id
    }

    public mutating func renameCollection(_ id: UUID, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, let index = collections.firstIndex(where: { $0.id == id }) { collections[index].name = name }
    }

    /// Les éléments restent dans l'historique.
    public mutating func removeCollection(_ id: UUID) { collections.removeAll { $0.id == id } }

    public mutating func file(_ ids: [UUID], in id: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        for clip in ids where !collections[index].clipIDs.contains(clip) && self.clip(clip)?.isSecret == false {
            collections[index].clipIDs.append(clip)
        }
    }

    public mutating func unfile(_ ids: Set<UUID>, from id: UUID) {
        if let index = collections.firstIndex(where: { $0.id == id }) { collections[index].clipIDs.removeAll(where: ids.contains) }
    }

    /// Efface tout, ou seulement les dernières minutes. Les éléments épinglés ou rangés sont conservés.
    public mutating func clear(lastMinutes minutes: Int?, now: Date) {
        let kept = Set(clips.filter(isKept).map(\.id))
        take { clip in
            guard !kept.contains(clip.id) else { return false }
            guard let minutes else { return true }
            return clip.date > now.addingTimeInterval(-Double(minutes) * 60)
        }
    }

    private mutating func take(_ condition: (Clip) -> Bool) {
        let out = clips.filter(condition)
        guard !out.isEmpty else { return }
        removed = out
        clips.removeAll(where: condition)
    }

    public var canUndo: Bool { !removed.isEmpty }

    /// Remet les éléments supprimés à leur place, sans toucher aux copies arrivées depuis.
    public mutating func undo() {
        let known = Set(clips.map(\.fingerprint))
        clips = (clips + removed.filter { !known.contains($0.fingerprint) }).sorted { $0.date > $1.date }
        removed = []
    }

    public mutating func forgetRemoved() { removed = [] }

    /// Mesure les images qui ne l'ont pas encore été.
    public mutating func measureImages(_ size: (String) -> Int?) {
        for index in clips.indices where clips[index].imageBytes == nil {
            if let file = clips[index].imageFile { clips[index].imageBytes = size(file) }
        }
    }

    /// La place occupée. Les éléments épinglés ou rangés sont comptés à part : aucune limite ne les supprime.
    public struct Usage: Equatable, Sendable {
        public var count = 0
        public var bytes = 0
        public var keptCount = 0
        public var keptBytes = 0
    }

    public var usage: Usage {
        var usage = Usage()
        for clip in clips {
            if isKept(clip) {
                usage.keptCount += 1
                usage.keptBytes += clip.bytes
            } else {
                usage.count += 1
                usage.bytes += clip.bytes
            }
        }
        return usage
    }

    /// Applique la durée, le nombre et la taille maximum. Les éléments épinglés ou rangés ne comptent pas et restent.
    /// La dernière copie reste, même si elle dépasse à elle seule la taille.
    @discardableResult
    public mutating func prune(maxAgeDays: Int?, maxCount: Int?, maxBytes: Int?, now: Date) -> Bool {
        let before = clips.count
        let limit = maxAgeDays.map { now.addingTimeInterval(-Double($0) * 86_400) }
        let safe = Set(clips.filter(isKept).map(\.id))
        let latest = clips.first?.id
        var kept = 0, bytes = 0
        // Dès qu'une copie ne tient plus, toutes celles qui la précèdent partent aussi : la plus ancienne d'abord.
        var isFull = false
        clips = clips.filter { clip in
            if safe.contains(clip.id) { return true }
            if let limit, clip.date < limit { return false }
            if let maxCount, kept >= maxCount { return false }
            if let maxBytes, clip.id != latest, isFull || bytes + clip.bytes > maxBytes {
                isFull = true
                return false
            }
            kept += 1
            bytes += clip.bytes
            return true
        }
        return clips.count != before
    }

    /// Les neuf dernières copies, sans les épinglés : ⌘1 est toujours la dernière copie.
    public var numbered: [Clip] { Array(clips.lazy.filter { !$0.pinned }.prefix(9)) }

    /// Fichiers d'image encore utiles, y compris pour « Annuler ».
    public var imageFiles: Set<String> { Set((clips + removed).compactMap(\.imageFile)) }
}

public struct ClipSection: Identifiable, Equatable, Sendable {
    public let title: String
    public let clips: [Clip]
    public var id: String { title }

    public init(title: String, clips: [Clip]) {
        self.title = title
        self.clips = clips
    }

    /// Épinglés d'abord, puis par date.
    public static func group(_ clips: [Clip], now: Date, calendar: Calendar = .french) -> [ClipSection] {
        var sections = [ClipSection(title: "Épinglés", clips: clips.filter(\.pinned))]
        var rest = clips.filter { !$0.pinned }
        for period in [Period.today, .yesterday, .thisWeek, .lastWeek] {
            let isIn: (Clip) -> Bool = { period.contains($0.date, now: now, calendar: calendar) }
            sections.append(ClipSection(title: period.label, clips: rest.filter(isIn)))
            rest.removeAll(where: isIn)
        }
        sections.append(ClipSection(title: "Plus ancien", clips: rest))
        return sections.filter { !$0.clips.isEmpty }
    }
}

/// La pile : fermée au départ, elle reçoit chaque copie quand elle est ouverte, puis se ferme après le collage.
public struct Stack: Equatable, Sendable {
    public private(set) var isOpen = false
    public private(set) var ids: [UUID] = []

    public init() {}

    public mutating func open() { isOpen = true }
    public mutating func close() { isOpen = false; ids = [] }
    public mutating func add(_ id: UUID) { isOpen = true; ids.append(id) }
    public mutating func toggle(_ id: UUID) { ids.contains(id) ? drop(id) : add(id) }
    public mutating func received(_ id: UUID) { if isOpen { ids.append(id) } }
    public mutating func remove(at index: Int) { if ids.indices.contains(index) { ids.remove(at: index) } }
    public mutating func drop(_ id: UUID) { ids.removeAll { $0 == id } }

    /// Un seul texte si toute la pile est du texte. Sinon `nil` : il faut coller élément par élément.
    public static func joinedText(_ clips: [Clip]) -> String? {
        guard !clips.isEmpty, clips.allSatisfy({ $0.kind != .image && $0.kind != .file }) else { return nil }
        return clips.map(\.text).joined(separator: "\n")
    }
}
