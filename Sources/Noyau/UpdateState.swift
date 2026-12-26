/// Les quatre étapes d'une mise à jour, dans l'ordre.
public enum UpdateStep: Int, CaseIterable, Sendable {
    case search, download, verify, restart

    public enum Status: Equatable, Sendable { case done, running, waiting, failed }

    public var label: String {
        switch self {
        case .search: "Recherche"
        case .download: "Téléchargement"
        case .verify: "Vérification"
        case .restart: "Redémarrage de l’app"
        }
    }
}

/// Où en est la mise à jour. Les versions s'écrivent « 0.3 (66) ».
public enum UpdateState: Equatable, Sendable {
    case idle, searching, upToDate
    case downloading(String, received: Int64, total: Int64)
    case verifying(String)
    case ready(String)
    case restarting(String)
    /// Première ouverture après une mise à jour.
    case installed(String)
    case failed(UpdateStep, String)
    /// La nouvelle version n'a pas pu s'installer ou démarrer : la précédente est toujours en place.
    case rolledBack(String)

    /// L'étape atteinte. `nil` si aucune mise à jour n'est en cours.
    public var step: UpdateStep? {
        switch self {
        case .idle, .upToDate, .installed: nil
        case .searching: .search
        case .downloading: .download
        case .verifying: .verify
        case .ready, .restarting, .rolledBack: .restart
        case .failed(let step, _): step
        }
    }

    public var isBusy: Bool {
        switch self {
        case .searching, .downloading, .verifying, .restarting: true
        default: false
        }
    }

    public var showsSteps: Bool { self != .idle && self != .upToDate }

    public func status(of other: UpdateStep) -> UpdateStep.Status {
        guard let step else { return showsSteps ? .done : .waiting }
        if other.rawValue != step.rawValue { return other.rawValue < step.rawValue ? .done : .waiting }
        return switch self {
        case .failed, .rolledBack: .failed
        case .ready: .waiting
        default: .running
        }
    }

    /// Part téléchargée, de 0 à 1.
    public var fraction: Double {
        guard case .downloading(_, let received, let total) = self, total > 0 else { return 0 }
        return min(1, max(0, Double(received) / Double(total)))
    }

    public var title: String {
        switch self {
        case .idle: "Presse-papiers"
        case .searching: "Recherche d’une mise à jour…"
        case .upToDate, .installed: "Presse-papiers est à jour"
        case .downloading(let version, _, _): "Téléchargement de la version \(version)"
        case .verifying(let version): "Vérification de la version \(version)"
        case .ready(let version): "La version \(version) est prête"
        case .restarting: "Redémarrage de l’app…"
        case .failed(.download, _): "Le téléchargement a échoué"
        case .failed: "La mise à jour n’a pas abouti"
        case .rolledBack(let version): "La version \(version) n’a pas pu s’installer"
        }
    }

    /// `hold` : ce qui retient la mise à jour. `automatic` : elle s'installera seule ensuite. `current` : la version en place.
    public func message(hold: UpdateWait?, stackCount: Int, automatic: Bool, current: String) -> String {
        switch self {
        case .idle: "Tu utilises la version \(current)."
        case .searching: "L’app interroge GitHub, sans rien envoyer sur toi ni tes copies."
        case .upToDate: "Tu as la dernière version."
        case .downloading: "Tu peux continuer à copier et à coller."
        case .verifying: "L’app contrôle que le fichier est complet et bien signé."
        case .ready:
            if let hold, let loss = hold.loss(stackCount: stackCount) {
                "\(automatic ? "Elle s’installera" : "Installe-la") \(hold.when()). Redémarrer maintenant \(loss)."
            } else {
                "Redémarre l’app pour l’installer. Cela prend quelques secondes, et ton historique est conservé."
            }
        case .restarting: "Presse-papiers se ferme, puis se rouvre tout seul dans quelques secondes."
        case .installed(let version): "La version \(version) est installée. Ton historique et tes réglages sont conservés."
        case .failed(_, let message): "\(message) Ta version actuelle continue de fonctionner."
        case .rolledBack: "La version \(current) est toujours en place, avec ton historique. L’autre ne sera plus proposée."
        }
    }
}

/// Laissé par l'app juste avant de se remplacer, pour que la suivante dise ce qui s'est passé.
public struct UpdateNote: Codable, Equatable, Sendable {
    public var version: String
    public var build: Int
    public var news: [String]
    /// Vrai si l'utilisateur a demandé l'installation : la fenêtre s'ouvre alors après le redémarrage.
    public var asked: Bool

    public init(version: String, build: Int, news: [String], asked: Bool) {
        self.version = version
        self.build = build
        self.news = news
        self.asked = asked
    }

    public var label: String { "\(version) (\(build))" }

    /// `nil` si l'app ne s'est pas remplacée, ou si une autre version a été installée depuis.
    public func outcome(current: Int, refused: Int?) -> UpdateState? {
        if build == current { return .installed(label) }
        return build == refused ? .rolledBack(label) : nil
    }
}
