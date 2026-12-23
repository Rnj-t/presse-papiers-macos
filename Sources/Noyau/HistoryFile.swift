import Foundation

/// Lecture et écriture de l'historique. Le dossier n'est lisible que par la session de l'utilisateur.
public struct HistoryFile: Sendable {
    public let folder: URL
    var file: URL { folder.appendingPathComponent("historique.json") }
    var images: URL { folder.appendingPathComponent("Images", isDirectory: true) }

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    /// Un fichier illisible est mis de côté, jamais écrasé.
    public func load() throws -> History {
        guard FileManager.default.fileExists(atPath: file.path) else { return History() }
        let data = try Data(contentsOf: file)
        do {
            return try JSONDecoder().decode(History.self, from: data)
        } catch {
            let aside = folder.appendingPathComponent("historique-illisible-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: file, to: aside)
            return History()
        }
    }

    public func save(_ history: History) throws {
        try write(JSONEncoder().encode(history), to: file)
    }

    public func imageURL(_ name: String) -> URL { images.appendingPathComponent(name) }

    public func saveImage(_ data: Data) throws -> String {
        let name = UUID().uuidString + ".png"
        try write(data, to: imageURL(name))
        return name
    }

    /// Supprime les images qui ne servent plus à aucun élément.
    public func cleanImages(keeping names: Set<String>) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: images.path) where !names.contains(name) {
            try FileManager.default.removeItem(at: imageURL(name))
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
