import Foundation

/// One row in Browse Routines: a series, or a routine that isn't in one.
public struct RoutineProgram: Equatable, Sendable, Identifiable {
    /// The series name, or nil for a routine in no series.
    public let series: String?
    /// In file order; never empty.
    public let routines: [FeedRoutine]

    public var id: String { series.map { "series:" + $0 } ?? "routine:" + routines[0].id }

    /// Who made it, e.g. "Athlean-X"; nil when the file credits nobody.
    public var source: String? {
        guard let name = routines.first?.credit?.name, !name.isEmpty else { return nil }
        return name
    }

    /// The name to show: the series without its maker, who goes on the line below.
    public var title: String {
        guard let series else { return routines[0].name }
        return Self.title(series, source: source)
    }

    /// The Browse filter it's under.
    public var group: String? { routines.lazy.compactMap(\.group).first }

    /// True when every word typed is in the program's name, its maker or one of its routines' names.
    public func matches(_ query: String) -> Bool {
        let text = ([series ?? "", source ?? ""] + routines.map(\.name)).joined(separator: "\n")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy {
            text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// Series in the order they first appear, each with all its routines, and the routines in no
    /// series among them.
    public static func programs(in routines: [FeedRoutine]) -> [RoutineProgram] {
        var order: [String] = []
        var buckets: [String: [FeedRoutine]] = [:]
        for routine in routines {
            let key = routine.series.map { "series:" + $0 } ?? "routine:" + routine.id
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(routine)
        }
        return order.compactMap { key in
            buckets[key].map { RoutineProgram(series: $0[0].series, routines: $0) }
        }
    }

    /// A series name without its maker: "Set for Set Bro Split" by Set For Set is "Bro Split".
    public static func title(_ series: String, source: String?) -> String {
        guard let source, !source.isEmpty,
              let range = series.range(of: source + " ", options: [.caseInsensitive, .anchored]) else { return series }
        let rest = series[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? series : rest
    }

    /// Each routine's name by its id, without the words every name in the program starts with:
    /// "12-Week Muscle Gain Wk 1-4: Chest and Abs" is "Wk 1-4: Chest and Abs" on its program's page.
    public var shortNames: [String: String] {
        let short = Self.shortened(routines.map(\.name))
        return Dictionary(zip(routines.map(\.id), short), uniquingKeysWith: { first, _ in first })
    }

    /// Drops the words all the names start with. A word that introduces a number or letter stays,
    /// so "Recording Day 1" becomes "Day 1" and not "1".
    static func shortened(_ names: [String]) -> [String] {
        guard names.count > 1 else { return names }
        let words = names.map { $0.split(separator: " ").map(String.init) }
        func bare(_ word: String) -> String {
            (word.hasSuffix(":") ? String(word.dropLast()) : word).lowercased()
        }
        let first = words[0]
        // Every name keeps at least one word.
        let limit = (words.map(\.count).min() ?? 0) - 1
        var shared = 0
        while shared < limit, words.allSatisfy({ bare($0[shared]) == bare(first[shared]) }) { shared += 1 }
        let counters: Set<String> = ["day", "wk", "week", "workout", "session", "phase", "part"]
        if shared > 0, counters.contains(first[shared - 1].lowercased()) { shared -= 1 }
        return words.map { $0.dropFirst(shared).joined(separator: " ") }
    }
}
