import Foundation

// MARK: - File

/// `exercises.json`: the shared exercise database.
public struct ExerciseFile: VersionedFile, Codable, Equatable {
    public var format: Int
    public var minFormat: Int
    public var revision: String
    public var credits: [String]
    public var muscles: [Muscle]
    public var equipment: [Equipment]
    public var patterns: [Pattern]
    public var exercises: [ExerciseEntry]
    /// WorkoutRandomizer's focus-area and level order, for rebuilding its catalog.
    public var workoutRandomizer: WorkoutRandomizerLists?

    enum CodingKeys: String, CodingKey {
        case format, minFormat, revision, credits, muscles, equipment, patterns, exercises, workoutRandomizer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        minFormat = try c.decode(Int.self, forKey: .minFormat)
        revision = try c.decode(String.self, forKey: .revision)
        credits = try c.decodeIfPresent([String].self, forKey: .credits) ?? []
        muscles = try c.decodeIfPresent(LossyArray<Muscle>.self, forKey: .muscles)?.elements ?? []
        equipment = try c.decodeIfPresent(LossyArray<Equipment>.self, forKey: .equipment)?.elements ?? []
        patterns = try c.decodeIfPresent(LossyArray<Pattern>.self, forKey: .patterns)?.elements ?? []
        exercises = try c.decode(LossyArray<ExerciseEntry>.self, forKey: .exercises).elements
        workoutRandomizer = try? c.decodeIfPresent(WorkoutRandomizerLists.self, forKey: .workoutRandomizer)
    }

    public init(format: Int = 1, minFormat: Int = 1, revision: String, credits: [String] = [],
                muscles: [Muscle] = [], equipment: [Equipment] = [], patterns: [Pattern] = [],
                exercises: [ExerciseEntry], workoutRandomizer: WorkoutRandomizerLists? = nil) {
        self.format = format
        self.minFormat = minFormat
        self.revision = revision
        self.credits = credits
        self.muscles = muscles
        self.equipment = equipment
        self.patterns = patterns
        self.exercises = exercises
        self.workoutRandomizer = workoutRandomizer
    }
}

public struct Muscle: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// A coarse body region, such as `shoulders`.
    public var region: String?
}

public struct Equipment: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// `weight`, `cable` or `gear`.
    public var kind: String?
    /// Other equipment that also counts as this item (a squat rack counts as a pull-up bar).
    public var satisfiedBy: [String]?
}

public struct Pattern: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
}

public struct Credit: Codable, Equatable, Sendable {
    public var name: String
    public var url: String?
    /// Link text, e.g. "Watch on YouTube".
    public var label: String?
}

public struct ExerciseSwap: Codable, Equatable, Sendable {
    /// The id of the exercise to swap to.
    public var to: String
    /// When the swap applies, e.g. "no bench".
    public var when: String?
}

public struct ExerciseEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var pattern: String?
    public var primary: [String]
    public var secondary: [String]
    /// Equipment ids needed. Empty means none.
    public var equipment: [String]
    /// Other equipment sets that can stand in for `equipment` (a band for a cable machine).
    public var alternatives: [[String]]?
    public var level: String?
    public var unilateral: Bool
    public var cues: [String]?
    public var variationOf: String?
    public var variations: [String]?
    public var swaps: [ExerciseSwap]?
    public var tags: [String]?
    public var aliases: [String]?
    /// A path on the site, such as `/resources/SquatFold.mp4`.
    public var video: String?
    public var credit: Credit?
    /// The apps that can use this exercise.
    public var apps: [FitnessApp]
    public var workoutRandomizer: WorkoutRandomizerFields?

    enum CodingKeys: String, CodingKey {
        case id, name, pattern, primary, secondary, equipment, alternatives, level, unilateral, cues
        case variationOf, variations, swaps, tags, aliases, video, credit, apps, workoutRandomizer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        pattern = try c.decodeIfPresent(String.self, forKey: .pattern)
        primary = try c.decodeIfPresent([String].self, forKey: .primary) ?? []
        secondary = try c.decodeIfPresent([String].self, forKey: .secondary) ?? []
        equipment = try c.decodeIfPresent([String].self, forKey: .equipment) ?? []
        alternatives = try c.decodeIfPresent([[String]].self, forKey: .alternatives)
        level = try c.decodeIfPresent(String.self, forKey: .level)
        unilateral = try c.decodeIfPresent(Bool.self, forKey: .unilateral) ?? false
        cues = try c.decodeIfPresent([String].self, forKey: .cues)
        variationOf = try c.decodeIfPresent(String.self, forKey: .variationOf)
        variations = try c.decodeIfPresent([String].self, forKey: .variations)
        swaps = try c.decodeIfPresent(LossyArray<ExerciseSwap>.self, forKey: .swaps)?.elements
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases)
        video = try c.decodeIfPresent(String.self, forKey: .video)
        credit = try? c.decodeIfPresent(Credit.self, forKey: .credit)
        // An app id this build doesn't know is skipped, not an error.
        let rawApps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        apps = rawApps.compactMap(FitnessApp.init(rawValue:))
        workoutRandomizer = try? c.decodeIfPresent(WorkoutRandomizerFields.self, forKey: .workoutRandomizer)
    }

    public init(id: String, name: String, pattern: String? = nil, primary: [String] = [], secondary: [String] = [],
                equipment: [String] = [], alternatives: [[String]]? = nil, level: String? = nil,
                unilateral: Bool = false, swaps: [ExerciseSwap]? = nil, aliases: [String]? = nil,
                video: String? = nil, apps: [FitnessApp] = FitnessApp.allCases,
                workoutRandomizer: WorkoutRandomizerFields? = nil) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.primary = primary
        self.secondary = secondary
        self.equipment = equipment
        self.alternatives = alternatives
        self.level = level
        self.unilateral = unilateral
        self.swaps = swaps
        self.aliases = aliases
        self.video = video
        self.apps = apps
        self.workoutRandomizer = workoutRandomizer
    }
}

// MARK: - Library

/// Lookups, filters and swaps over an `ExerciseFile`.
public struct ExerciseLibrary: Sendable {
    public let file: ExerciseFile
    private let byID: [String: ExerciseEntry]
    private let byName: [String: String]
    private let satisfiedBy: [String: Set<String>]

    public init(_ file: ExerciseFile) {
        self.file = file
        var ids: [String: ExerciseEntry] = [:]
        var names: [String: String] = [:]
        for entry in file.exercises where ids[entry.id] == nil {
            ids[entry.id] = entry
            for name in [entry.name] + (entry.aliases ?? []) {
                let key = Self.nameKey(name)
                if names[key] == nil { names[key] = entry.id }
            }
        }
        byID = ids
        byName = names
        satisfiedBy = Dictionary(file.equipment.map { ($0.id, Set($0.satisfiedBy ?? [])) }, uniquingKeysWith: { a, _ in a })
    }

    public var exercises: [ExerciseEntry] { file.exercises }

    public func exercise(id: String) -> ExerciseEntry? { byID[id] }

    /// Finds an exercise by name or alias, ignoring case and spacing.
    public func exercise(named name: String) -> ExerciseEntry? {
        byName[Self.nameKey(name)].flatMap { byID[$0] }
    }

    /// The exercises an app can use.
    public func exercises(for app: FitnessApp) -> [ExerciseEntry] {
        file.exercises.filter { $0.apps.contains(app) }
    }

    /// Equipment an exercise can go without: jump rope moves work just as well with an imaginary rope.
    public static let optionalEquipment: Set<String> = ["jump-rope"]

    /// True when `owned` covers the exercise's equipment, or one of its alternative sets.
    /// An item counts as owned when it's in `owned` or any item that satisfies it is.
    /// Optional equipment never rules an exercise out.
    public func canDo(_ entry: ExerciseEntry, with owned: Set<String>) -> Bool {
        ([entry.equipment] + (entry.alternatives ?? [])).contains { needed in
            needed.allSatisfy { item in
                Self.optionalEquipment.contains(item) || owned.contains(item)
                    || !(satisfiedBy[item] ?? []).isDisjoint(with: owned)
            }
        }
    }

    /// The names to show for equipment ids, with optional items marked.
    public func equipmentNames(_ ids: [String]) -> [String] {
        ids.map { id in
            let name = file.equipment.first { $0.id == id }?.name ?? id
            return Self.optionalEquipment.contains(id) ? "\(name) (optional)" : name
        }
    }

    /// A swap suggestion.
    public struct Suggestion: Equatable, Sendable {
        public let exercise: ExerciseEntry
        /// Why it's offered: the file's own reason for an explicit swap, nil for a ranked match.
        public let reason: String?
    }

    /// Swaps for an exercise: the file's explicit swaps first, then other exercises with the
    /// same movement pattern, ranked by how many primary muscles they share. Only exercises the
    /// app can use, and (when `owned` is given) that the person's equipment allows.
    public func swaps(for id: String, app: FitnessApp, owned: Set<String>? = nil, limit: Int = 8) -> [Suggestion] {
        guard let source = byID[id] else { return [] }
        func usable(_ e: ExerciseEntry) -> Bool {
            e.id != source.id && e.apps.contains(app) && (owned.map { canDo(e, with: $0) } ?? true)
        }
        var out: [Suggestion] = []
        var seen: Set<String> = [source.id]
        for swap in source.swaps ?? [] {
            if let target = byID[swap.to], usable(target), seen.insert(target.id).inserted {
                out.append(Suggestion(exercise: target, reason: swap.when))
            }
        }
        guard let pattern = source.pattern else { return Array(out.prefix(limit)) }
        let primary = Set(source.primary)
        var ranked: [(entry: ExerciseEntry, shared: Int)] = []
        for e in file.exercises where e.pattern == pattern && usable(e) && !seen.contains(e.id) {
            let shared = primary.intersection(e.primary).count
            if shared > 0 || primary.isEmpty { ranked.append((e, shared)) }
        }
        ranked.sort { a, b in
            if a.shared != b.shared { return a.shared > b.shared }
            return a.entry.name.localizedCaseInsensitiveCompare(b.entry.name) == .orderedAscending
        }
        out += ranked.map { Suggestion(exercise: $0.entry, reason: nil) }
        return Array(out.prefix(limit))
    }

    /// Other ways to do the same move: its variations and its parent's.
    public func variations(of id: String) -> [ExerciseEntry] {
        guard let source = byID[id] else { return [] }
        let root = source.variationOf ?? source.id
        return file.exercises.filter { ($0.variationOf == root || $0.id == root) && $0.id != source.id }
    }

    static func nameKey(_ name: String) -> String {
        name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    // MARK: Search

    /// One result of `search`.
    public struct NameMatch: Equatable, Sendable {
        public let exercise: ExerciseEntry
        /// The name or alias that matched: the exercise's own name unless only an alias did.
        public let matchedName: String
    }

    /// Exercises whose name or an alias matches `query` as someone types it, best first:
    /// the whole name, then names that start with the query, then names where every typed word
    /// starts a word of the name, then names that contain the query anywhere. Case, accents,
    /// spacing and punctuation don't matter, so "push up" finds Push-Ups. Only exercises
    /// `app` can use, each at most once.
    public func search(_ query: String, app: FitnessApp, limit: Int = 8) -> [NameMatch] {
        let typed = SearchKey(query)
        guard !typed.compact.isEmpty else { return [] }
        var best: [(match: NameMatch, rank: Int, isAlias: Bool)] = []
        for entry in file.exercises where entry.apps.contains(app) {
            var found: (name: String, rank: Int, isAlias: Bool)?
            for (offset, name) in ([entry.name] + (entry.aliases ?? [])).enumerated() {
                guard let rank = SearchKey(name).rank(for: typed) else { continue }
                if found == nil || rank < found!.rank { found = (name, rank, offset > 0) }
            }
            if let found {
                best.append((NameMatch(exercise: entry, matchedName: found.name), found.rank, found.isAlias))
            }
        }
        best.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if a.isAlias != b.isAlias { return !a.isAlias }
            if a.match.exercise.name.count != b.match.exercise.name.count {
                return a.match.exercise.name.count < b.match.exercise.name.count
            }
            return a.match.exercise.name.localizedCaseInsensitiveCompare(b.match.exercise.name) == .orderedAscending
        }
        return best.prefix(limit).map { $0.match }
    }
}

/// A name reduced for matching: lower case, no accents, punctuation as spaces. Apps use it to
/// rank their own names (such as custom exercises) the same way `search` ranks the file's.
public struct SearchKey: Equatable, Sendable {
    public let words: [String]
    /// The words run together, so "pushups" and "push-ups" compare equal.
    public let compact: String

    public init(_ text: String) {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        words = folded.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        compact = words.joined()
    }

    /// How well this name matches what was typed (lower is better), or nil when it doesn't.
    public func rank(for typed: SearchKey) -> Int? {
        if compact == typed.compact { return 0 }
        if compact.hasPrefix(typed.compact) { return 1 }
        if typed.words.allSatisfy({ t in words.contains { $0.hasPrefix(t) } }) { return 2 }
        if compact.contains(typed.compact) { return 3 }
        return nil
    }
}
