/// Où en est l'historique par rapport à une limite.
public struct Quota: Equatable, Sendable {
    public let used: Int
    /// `nil` : sans limite.
    public let limit: Int?

    public init(used: Int, limit: Int?) {
        self.used = used
        self.limit = limit
    }

    /// De 0 à 1.
    public var fraction: Double {
        guard let limit, limit > 0 else { return 0 }
        return min(1, Double(used) / Double(limit))
    }

    /// Arrondi en dessous : 100 veut dire « plein ».
    public var percent: Int {
        guard let limit, limit > 0 else { return 0 }
        return min(100, used * 100 / limit)
    }

    /// Une phrase à ajouter après la quantité, ou `nil`.
    /// Une taille atteint rarement sa limite à l'octet près : dès 95 %, la prochaine grosse copie peut en remplacer d'autres.
    public func note(isSize: Bool) -> String? {
        guard limit != nil else { return nil }
        if percent >= 100 { return "Plein : chaque nouvelle copie remplace les plus anciennes." }
        return isSize && percent >= 95 ? "Presque plein : les copies les plus anciennes vont être remplacées." : nil
    }
}
