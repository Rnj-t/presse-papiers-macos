/// Ce qui retient une mise à jour prête : l'app ne se relance pas tant que cela gênerait.
public enum UpdateWait: Equatable, Sendable {
    case stack, pause, ignoreNext, editing
    case library, settings, windows

    /// Ce qu'un redémarrage ferait perdre passe avant les fenêtres ouvertes. `nil` : rien ne retient la mise à jour.
    public init?(stackIsEmpty: Bool, paused: Bool, ignoresNext: Bool, editing: Bool, library: Bool, settings: Bool, others: Bool) {
        if !stackIsEmpty {
            self = .stack
        } else if paused {
            self = .pause
        } else if ignoresNext {
            self = .ignoreNext
        } else if editing {
            self = .editing
        } else if others || library && settings {
            self = .windows
        } else if library {
            self = .library
        } else if settings {
            self = .settings
        } else {
            return nil
        }
    }

    /// Faux si relancer l'app viderait la pile, reprendrait l'enregistrement ou perdrait une modification.
    public var allowsInstall: Bool { self == .library || self == .settings || self == .windows }

    /// Ce que relancer l'app ferait perdre : suite de « Redémarrer maintenant… ». `nil` si rien ne serait perdu.
    public func loss(stackCount: Int) -> String? {
        switch self {
        case .stack: stackCount == 1 ? "effacerait l’élément en attente" : "effacerait les \(stackCount) éléments en attente"
        case .pause: "ferait reprendre l’enregistrement"
        case .ignoreNext: "ferait enregistrer la prochaine copie"
        case .editing: "ferait perdre ta modification"
        case .library, .settings, .windows: nil
        }
    }

    /// Suite de « Elle s'installera… ». `inside` : la phrase s'affiche dans la fenêtre qui retient la mise à jour.
    public func when(inside: UpdateWait? = nil) -> String {
        if self == inside { return "quand tu fermeras cette fenêtre" }
        return switch self {
        case .stack: "quand la pile sera vide"
        case .pause: "quand tu reprendras l’enregistrement"
        case .ignoreNext: "après la prochaine copie"
        case .editing: "quand ta modification sera terminée"
        case .library: "quand tu fermeras la bibliothèque"
        case .settings: "quand tu fermeras les réglages"
        case .windows: "quand tu fermeras les fenêtres de l’app"
        }
    }
}
