//  CoreTypes.swift
//  Bodyweight WorkoutRandomizer
//
//  The plain value types every layer shares: an exercise from the catalog, the timer styles, and
//  the saved-routine entry. Foundation only, so the iPhone, Mac and Apple Watch targets (and the
//  Linux test package) all compile the same definitions.
//
//  Moved here from WorkoutModels.swift and SavedRoutinesView.swift for 3.0. Their shape is
//  unchanged except that `Exercise` gained `isRest`, so a rest is no longer recognised by the
//  name "Rest" (a custom exercise called "Rest" used to be treated as one).

import Foundation

nonisolated struct Exercise: Equatable, Hashable, Sendable {
    let name: String
    let videoPath: String?
    let equipment: [String]
    var singleSided: Bool = false
    var isMovement: Bool = false
    /// Workout focus areas this exercise is relevant to beyond its own category. Only
    /// populated for warm-up and cool-down stretches; empty means "suits any focus".
    var relatedFocusAreas: [String] = []
    /// Non-nil for warm-up and cool-down slots. These run at their own fixed duration and sit
    /// *outside* the timer style's phase counting — see `WorkoutTiming.exercisePosition`.
    var preparationDuration: Int? = nil
    /// A rest slot. Rests are made only by the generator (`Exercise.rest()`), never by the catalog.
    var isRest: Bool = false

    /// True for warm-up and cool-down slots, including the rests between them.
    var isPreparation: Bool { preparationDuration != nil }

    /// A rest slot for the timing resolver.
    static func rest(preparationDuration: Int? = nil) -> Exercise {
        Exercise(name: "Rest", videoPath: nil, equipment: ["None"],
                 preparationDuration: preparationDuration, isRest: true)
    }
}

nonisolated enum TimerStyle: String, CaseIterable, Identifiable, Sendable, Codable {
    case standard = "Standard"
    case pyramid = "Pyramid"
    case blocks = "Repeating Blocks"
    /// Each round repeats the previous one and appends a new exercise: [A], [A B], [A B C]…
    case addOn = "Add-On"
    /// Builds up like Add-On, then peels an exercise off each round until only the first
    /// exercise remains for the final round.
    case addOnTakeAway = "Add-On + Take Away"
    var id: String { rawValue }

    /// Ladder styles derive their own sequence rather than filling a flat list.
    var isLadder: Bool { self == .addOn || self == .addOnTakeAway }

    var shortLabel: String {
        switch self {
        case .standard: return "Standard"
        case .pyramid: return "Pyramid"
        case .blocks: return "Blocks"
        case .addOn: return "Add-On"
        case .addOnTakeAway: return "Add-On +/-"
        }
    }
}

nonisolated struct RepeatingBlocksConfig: Equatable, Sendable {
    let exercisesPerBlock: Int
    let blockDurations: [Int]   // work seconds per block
    /// Rest after the last exercise of a full cycle, before the next cycle starts — distinct
    /// from the short rest between exercises within a cycle. Nil falls back to the same
    /// derived-from-work rest every other slot uses.
    var cycleRestSeconds: Int? = nil
}

nonisolated enum SavedMoveType: String, Codable, Sendable {
    case hold = "Hold"
    case move = "Move"
}

nonisolated struct SavedRoutineExercise: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    let name: String
    var duration: Int           // work/hold seconds per side
    var restDuration: Int       // rest after exercise (or after each side if restAfterEachSide)
    var singleSided: Bool
    var restAfterEachSide: Bool // for single-sided: rest after L and after R separately
    var moveType: SavedMoveType

    init(
        name: String,
        duration: Int,
        restDuration: Int = 0,
        singleSided: Bool = false,
        restAfterEachSide: Bool = false,
        moveType: SavedMoveType = .hold
    ) {
        self.name = name
        self.duration = duration
        self.restDuration = restDuration
        self.singleSided = singleSided
        self.restAfterEachSide = restAfterEachSide
        self.moveType = moveType
    }

    /// Work plus every rest this entry carries, *including* a rest after it. The routine total
    /// (`PlanCompiler.routineSeconds`) drops the final entry's trailing rest, which never plays.
    var totalSeconds: Int {
        let sides = singleSided ? 2 : 1
        let work = duration * sides
        let rest = (singleSided && restAfterEachSide) ? restDuration * 2 : restDuration
        return work + rest
    }
}
