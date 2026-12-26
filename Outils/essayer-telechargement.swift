// Télécharge un fichier avec le code de l'app, et vérifie que la progression est suivie.
import Foundation

final class Suivi: @unchecked Sendable {
    private let verrou = NSLock()
    private var annonces: [Int64] = []
    func ajouter(_ octets: Int64) { verrou.withLock { annonces.append(octets) } }
    var bilan: (nombre: Int, maximum: Int64) { verrou.withLock { (annonces.count, annonces.max() ?? 0) } }
}

@main
struct Essai {
    static func main() async throws {
        let adresse = URL(string: CommandLine.arguments[1])!
        let suivi = Suivi()
        let session = URLSession(configuration: .ephemeral)
        let (fichier, reponse) = try await Download.file(from: adresse, session: session) { suivi.ajouter($0) }
        let statut = (reponse as? HTTPURLResponse)?.statusCode ?? 0
        let taille = Int64(try Data(contentsOf: fichier).count)
        try await Task.sleep(for: .seconds(1))
        let (nombre, maximum) = suivi.bilan
        print("Réponse \(statut), fichier de \(taille) octets, \(nombre) annonces, \(maximum) octets suivis")
        guard statut == 200 else { exit(2) }
        guard taille > 0, maximum == taille else {
            print("La progression ne suit pas le téléchargement.")
            exit(1)
        }
    }
}
