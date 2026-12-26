import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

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

    /// Réserve le dossier à cette copie de l'app, jusqu'à sa fermeture ou son arrêt brutal.
    /// Faux si une autre copie s'en sert : deux copies s'écraseraient l'une l'autre.
    public func reserve() -> Bool {
        // O_CLOEXEC : le script de mise à jour, lancé par l'app, ne doit pas garder la réservation.
        let lock = open(folder.appendingPathComponent("en-cours").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // Sans fichier de réservation, mieux vaut ouvrir l'app que la bloquer.
        guard lock >= 0 else { return true }
        // Le fichier reste ouvert exprès : le fermer libérerait la réservation.
        if flock(lock, LOCK_EX | LOCK_NB) == 0 { return true }
        let isTaken = errno == EWOULDBLOCK
        close(lock)
        return !isTaken
    }

    /// Un fichier illisible est mis de côté avec ses images, jamais écrasé.
    public func load() throws -> History {
        guard FileManager.default.fileExists(atPath: file.path) else { return History() }
        let data = try Data(contentsOf: file)
        do {
            return try JSONDecoder().decode(History.self, from: data)
        } catch {
            let files = FileManager.default, name = Self.setAsidePrefix + "\(Int(Date().timeIntervalSince1970))"
            // Les images d'abord : si la suite échoue, le prochain démarrage ne les prendra pas pour des images inutiles.
            try files.moveItem(at: images, to: folder.appendingPathComponent(name + "-images", isDirectory: true))
            try files.createDirectory(at: images, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try files.moveItem(at: file, to: folder.appendingPathComponent(name + ".json"))
            return History()
        }
    }

    private static let setAsidePrefix = "historique-illisible-"

    /// Les historiques illisibles mis de côté, avec leurs images.
    public var setAside: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(Self.setAsidePrefix) }
    }

    public func removeSetAside() throws {
        for name in setAside { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }

    public func save(_ history: History) throws {
        try write(JSONEncoder().encode(history), to: file)
    }

    public func imageURL(_ name: String) -> URL { images.appendingPathComponent(name) }

    public func imageSize(_ name: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: imageURL(name).path)[.size] as? NSNumber)?.intValue
    }

    public func saveImage(_ data: Data) throws -> String {
        let name = UUID().uuidString + ".png"
        try write(data, to: imageURL(name))
        return name
    }

    /// Supprime les images qui ne servent plus à aucun élément. Une image impossible à supprimer n'empêche pas les autres de l'être.
    public func cleanImages(keeping names: Set<String>) throws {
        var failure: Error?
        for name in try FileManager.default.contentsOfDirectory(atPath: images.path) where !names.contains(name) {
            do { try FileManager.default.removeItem(at: imageURL(name)) } catch { failure = error }
        }
        if let failure { throw failure }
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
