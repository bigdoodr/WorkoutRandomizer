import Foundation

/// `routines.json`: the hosted routine list both apps read.
public struct RoutineFile: VersionedFile, Codable, Equatable {
    public var format: Int
    public var minFormat: Int
    public var revision: String
    /// The Browse Routines filters, in order. Empty in files from before there were any.
    public var groups: [String]
    public var routines: [FeedRoutine]

    enum CodingKeys: String, CodingKey { case format, minFormat, revision, groups, routines }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        minFormat = try c.decode(Int.self, forKey: .minFormat)
        revision = try c.decode(String.self, forKey: .revision)
        groups = (try? c.decodeIfPresent([String].self, forKey: .groups)) ?? []
        routines = try c.decode(LossyArray<FeedRoutine>.self, forKey: .routines).elements
    }

    public init(format: Int = 1, minFormat: Int = 1, revision: String, groups: [String] = [], routines: [FeedRoutine]) {
        self.format = format
        self.minFormat = minFormat
        self.revision = revision
        self.groups = groups
        self.routines = routines
    }

    /// The routines an app can play, in file order. WorkoutRandomizer gets timed routines only.
    public func routines(for app: FitnessApp) -> [FeedRoutine] {
        routines.filter { $0.isPlayable(in: app) }
    }
}

public enum RoutineStyle: String, Codable, Sendable {
    /// Fixed seconds per step, like WorkoutRandomizer's saved routines.
    case timed
    /// Sets, reps and supersets, like ExpandableExerciseTimer's routines.
    case sets
}

public struct FeedRoutine: Codable, Equatable, Sendable, Identifiable {
    /// Stable id; apps remember routines by it.
    public var id: String
    /// Raised when the steps change.
    public var revision: Int
    public var name: String
    public var apps: [FitnessApp]
    public var style: RoutineStyle
    /// `workout`, `stretch`, `core` or `cardio`.
    public var kind: String?
    public var series: String?
    /// The Browse Routines filter its program is under, one of the file's `groups`.
    public var group: String?
    public var category: String?
    public var description: String?
    public var credit: Credit?
    public var accent: String?
    public var icon: String?
    /// Per app, the id of that app's own compiled-in copy of this routine.
    public var builtIn: [String: String]?
    public var steps: [FeedStep]

    enum CodingKeys: String, CodingKey {
        case id, revision, name, apps, style, kind, series, group, category, description, credit, accent, icon, builtIn, steps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 1
        name = try c.decode(String.self, forKey: .name)
        apps = (try c.decodeIfPresent([String].self, forKey: .apps) ?? []).compactMap(FitnessApp.init(rawValue:))
        // An unknown style fails this routine only; LossyArray drops it.
        style = try c.decode(RoutineStyle.self, forKey: .style)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        series = try c.decodeIfPresent(String.self, forKey: .series)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        credit = try? c.decodeIfPresent(Credit.self, forKey: .credit)
        accent = try c.decodeIfPresent(String.self, forKey: .accent)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        builtIn = try c.decodeIfPresent([String: String].self, forKey: .builtIn)
        // Unlike the lists, a routine with a step this build can't read is skipped whole:
        // playing it with a step missing would be wrong.
        steps = try c.decode([FeedStep].self, forKey: .steps)
    }

    public init(id: String, revision: Int = 1, name: String, apps: [FitnessApp], style: RoutineStyle,
                kind: String? = nil, series: String? = nil, group: String? = nil, category: String? = nil, description: String? = nil,
                credit: Credit? = nil, accent: String? = nil, icon: String? = nil,
                builtIn: [String: String]? = nil, steps: [FeedStep]) {
        self.id = id
        self.revision = revision
        self.name = name
        self.apps = apps
        self.style = style
        self.kind = kind
        self.series = series
        self.group = group
        self.category = category
        self.description = description
        self.credit = credit
        self.accent = accent
        self.icon = icon
        self.builtIn = builtIn
        self.steps = steps
    }

    public func isPlayable(in app: FitnessApp) -> Bool {
        guard apps.contains(app), !steps.isEmpty else { return false }
        switch app {
        case .workoutRandomizer:
            return style == .timed && steps.allSatisfy { ($0.seconds ?? 0) > 0 }
        case .exerciseTimer:
            return true
        }
    }

    /// The app's own compiled-in copy of this routine, if it has one.
    public func builtInID(for app: FitnessApp) -> String? { builtIn?[app.rawValue] }
}

public struct FeedStep: Codable, Equatable, Sendable {
    /// The exercise's id in exercises.json, when there is one.
    public var exercise: String?
    /// What the app shows and (in WorkoutRandomizer) looks up the video by.
    public var name: String
    public var notes: String?
    /// Work seconds: every timed step, and timed sets.
    public var seconds: Int?
    /// Rest after the step (timed) or after each set (sets).
    public var rest: Int?

    // Timed steps
    /// 2 runs the step on the left, then the right.
    public var sides: Int?
    public var restEachSide: Bool?
    /// `hold` or `move`.
    public var move: String?

    // Sets steps
    public var sets: Int?
    /// Nil on a reps step means to failure.
    public var reps: Int?
    public var repsMax: Int?
    /// Joined to the previous step as a superset.
    public var link: Bool?
    /// On the first step of a linked group: how many times the group repeats.
    public var rounds: Int?
    /// On the first step of a linked group: a shared time limit in seconds.
    public var timeBudget: Int?
    /// `perRound` or `wholeChain`.
    public var timeBudgetScope: String?

    public init(exercise: String? = nil, name: String, notes: String? = nil, seconds: Int? = nil, rest: Int? = nil,
                sides: Int? = nil, restEachSide: Bool? = nil, move: String? = nil, sets: Int? = nil,
                reps: Int? = nil, repsMax: Int? = nil, link: Bool? = nil, rounds: Int? = nil,
                timeBudget: Int? = nil, timeBudgetScope: String? = nil) {
        self.exercise = exercise
        self.name = name
        self.notes = notes
        self.seconds = seconds
        self.rest = rest
        self.sides = sides
        self.restEachSide = restEachSide
        self.move = move
        self.sets = sets
        self.reps = reps
        self.repsMax = repsMax
        self.link = link
        self.rounds = rounds
        self.timeBudget = timeBudget
        self.timeBudgetScope = timeBudgetScope
    }

    public var isTwoSided: Bool { sides == 2 }
    public var isMove: Bool { move == "move" }
    /// A sets step timed by the clock rather than counted in reps.
    public var isTimedSet: Bool { seconds != nil }
}
