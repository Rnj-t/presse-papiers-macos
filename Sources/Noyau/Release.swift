import Foundation

/// Une version publiée sur GitHub, telle que la décrit l'adresse `releases/latest`.
public struct Release: Equatable, Sendable {
    /// Par exemple « 0.2 ».
    public let version: String
    /// Le numéro de compilation : c'est lui qui dit quelle version est la plus récente.
    public let build: Int
    public let download: URL
    /// Empreinte SHA-256 du fichier, en hexadécimal.
    public let sha256: String
    /// Taille du fichier, en octets. 0 si GitHub ne la donne pas.
    public let size: Int64
    /// Les nouveautés : les puces qui ouvrent la note de version.
    public let news: [String]

    public var label: String { "\(version) (\(build))" }

    private struct Answer: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
            let digest: String?
            let size: Int64?
        }
        let tag_name: String
        let assets: [Asset]
        let body: String?
    }

    /// `nil` si la réponse ne décrit pas une version de l'app : nom inattendu, fichier ou empreinte absents.
    public init?(answer: Data, asset: String = "Presse-papiers.zip") {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: answer),
              let file = answer.assets.first(where: { $0.name == asset }), file.browser_download_url.scheme == "https",
              let digest = file.digest, digest.hasPrefix("sha256:"), digest.count == 71 else { return nil }
        // « v0.2-57 » : version 0.2, compilation 57.
        let parts = answer.tag_name.split(separator: "-")
        guard parts.count == 2, parts[0].hasPrefix("v"), parts[0].count > 1, let build = Int(parts[1]) else { return nil }
        version = String(parts[0].dropFirst())
        self.build = build
        download = file.browser_download_url
        sha256 = String(digest.dropFirst(7)).lowercased()
        size = max(0, file.size ?? 0)
        // Après la première puce, une ligne sans puce termine la liste : la suite explique l'installation.
        news = (answer.body ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .prefix { $0.hasPrefix("- ") }.prefix(5).map { String($0.dropFirst(2)) }
    }

    /// `refused` : la compilation qui n'a pas démarré sur ce Mac, à ne pas réessayer.
    public func isUseful(current: Int, refused: Int?) -> Bool { build > current && build != refused }
}
