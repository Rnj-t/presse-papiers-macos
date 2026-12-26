import Foundation

public enum Period: String, CaseIterable, Sendable {
    case any, today, yesterday, thisWeek, lastWeek

    public var label: String {
        switch self {
        case .any: "Toutes dates"
        case .today: "Aujourd’hui"
        case .yesterday: "Hier"
        case .thisWeek: "Cette semaine"
        case .lastWeek: "Semaine dernière"
        }
    }

    func contains(_ date: Date, now: Date, calendar: Calendar) -> Bool {
        let days = calendar.daysBetween(date, now)
        switch self {
        case .any: return true
        case .today: return days <= 0
        case .yesterday: return days == 1
        case .thisWeek: return calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear)
        case .lastWeek:
            guard let week = calendar.date(byAdding: .weekOfYear, value: -1, to: now) else { return false }
            return calendar.isDate(date, equalTo: week, toGranularity: .weekOfYear)
        }
    }
}

public extension Calendar {
    /// Semaine commençant le lundi, comme en France, quel que soit le réglage du Mac.
    static var french: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "fr_FR")
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    func daysBetween(_ date: Date, _ now: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: date), to: startOfDay(for: now)).day ?? 0
    }
}

/// Recherche sans accents ni majuscules. « hier » ou « semaine dernière » filtrent par date.
public struct SearchQuery: Sendable {
    public let words: [String]
    public let periods: [Period]

    static let phrases: [(String, Period)] = [("aujourd'hui", .today), ("cette semaine", .thisWeek),
                                              ("semaine derniere", .lastWeek), ("hier", .yesterday)]

    public init(_ string: String, period: Period = .any) {
        var rest = " " + SearchQuery.fold(string).split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "
        var periods = period == .any ? [] : [period]
        for (phrase, value) in SearchQuery.phrases where rest.contains(" \(phrase) ") {
            periods.append(value)
            rest = rest.replacingOccurrences(of: " \(phrase) ", with: " ")
        }
        words = rest.split(separator: " ").map(String.init)
        self.periods = periods
    }

    public var isEmpty: Bool { words.isEmpty && periods.isEmpty }

    public func matches(_ clip: Clip, now: Date, calendar: Calendar = .french) -> Bool {
        guard periods.allSatisfy({ $0.contains(clip.date, now: now, calendar: calendar) }) else { return false }
        guard !words.isEmpty else { return true }
        return clip.searchCache.matches(words, in: clip)
    }

    /// Prépare la recherche d'avance, hors du fil principal : la première lettre tapée n'attend pas.
    public static func prepare(_ clips: [Clip]) {
        for clip in clips { clip.searchCache.prepare(clip) }
    }

    /// La ligne de l'image où se trouve le mot cherché, quand rien d'autre ne le montre.
    public func imageLine(in clip: Clip) -> String? {
        guard let text = clip.imageText, let word = words.first(where: { !SearchQuery.fold(clip.title + " " + clip.appName).contains($0) }) else { return nil }
        return text.split(whereSeparator: \.isNewline).first { SearchQuery.fold(String($0)).contains(word) }.map(String.init)
    }

    public static func fold(_ string: String) -> String {
        string.replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}

/// Le texte d'une copie, déjà sans accents ni majuscules, et sa dernière réponse.
/// Les écrans refont la même recherche plusieurs fois par affichage : sans cela, un gros historique fige l'app.
final class SearchCache: Equatable, @unchecked Sendable {
    /// Comparer ces valeurs est immédiat tant que la copie n'a pas changé : elles partagent la même mémoire.
    private struct Source: Equatable {
        let title, appName, text, imageText: String
        let kind: ClipKind
        let paths: [String]

        init(_ clip: Clip) {
            title = clip.title
            appName = clip.appName
            // Un mot de passe ne se cherche pas, et ne doit pas rester ici.
            text = clip.isSecret ? "" : clip.text
            imageText = clip.imageText ?? ""
            kind = clip.kind
            paths = clip.paths
        }
    }

    private let lock = NSLock()
    private var source: Source?
    private var folded = ""
    private var last: (words: [String], found: Bool)?

    /// Ne compte pas dans la comparaison de deux copies.
    static func == (a: SearchCache, b: SearchCache) -> Bool { true }

    func prepare(_ clip: Clip) { lock.withLock { update(clip) } }

    func matches(_ words: [String], in clip: Clip) -> Bool {
        lock.withLock {
            update(clip)
            if let last, last.words == words { return last.found }
            let found = words.allSatisfy { folded.contains($0) }
            last = (words, found)
            return found
        }
    }

    private func update(_ clip: Clip) {
        let new = Source(clip)
        guard new != source else { return }
        source = new
        folded = SearchQuery.fold([new.title, new.appName, clip.typeLabel, new.text, new.imageText].joined(separator: "\n"))
        last = nil
    }
}

public enum When {
    /// Forme courte pour une liste classée par date : « 2 min », « 17 h 20 » ou « jeu. 17 déc. »
    /// Hors de son groupe « Hier », une date d'hier garde son jour.
    public static func short(for date: Date, now: Date, grouped: Bool = true, calendar: Calendar = .french) -> String {
        let text = Self.label(for: date, now: now, calendar: calendar)
        if text.hasPrefix("il y a ") { return String(text.dropFirst("il y a ".count)) }
        if grouped, text.hasPrefix("hier, ") { return String(text.dropFirst("hier, ".count)) }
        return text
    }

    /// « il y a 2 min », « hier, 17 h 20 » ou « jeu. 17 déc. »
    public static func label(for date: Date, now: Date, calendar: Calendar = .french) -> String {
        let days = calendar.daysBetween(date, now)
        if days <= 0 {
            let minutes = Int(now.timeIntervalSince(date) / 60)
            if minutes < 1 { return "à l’instant" }
            return minutes < 60 ? "il y a \(minutes) min" : "il y a \(minutes / 60) h"
        }
        let parts = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: date)
        if days == 1 {
            return String(format: "hier, %d h %02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        let weekdays = ["dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam."]
        let months = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."]
        let day = "\(weekdays[(parts.weekday ?? 1) - 1]) \(parts.day ?? 1) \(months[(parts.month ?? 1) - 1])"
        return parts.year == calendar.component(.year, from: now) ? day : "\(day) \(parts.year ?? 0)"
    }
}
