//  SessionPlan.swift
//  Bodyweight WorkoutRandomizer
//
//  What a running session *is*: every step in order, with its kind, side, duration and labels
//  already worked out. Generated workouts, saved routines and stretch sessions all compile to this
//  one shape (`PlanCompiler`), and everything downstream — the session engine, the labels, the
//  Apple Watch, notifications, the recap and history — reads only this.
//
//  Before 3.0 each of the three players kept its own step list, recognised a rest by the name
//  "Rest" and a side by a "(Left)" suffix, and worked out "N of M" and "Next" its own way.

import Foundation

nonisolated enum StepKind: String, Codable, Sendable {
    /// An exercise or a stretch hold.
    case work
    /// A rest between exercises.
    case rest
    /// The short transition before a stretch.
    case getReady
}

nonisolated enum SessionPhase: String, Codable, Sendable {
    case warmUp
    case main
    case coolDown
}

nonisolated enum Side: String, Codable, Sendable {
    case left
    case right

    var label: String { self == .left ? "Left Side" : "Right Side" }
    var shortLabel: String { self == .left ? "Left" : "Right" }
}

nonisolated enum SessionKind: String, Codable, Sendable {
    /// Built by the generator.
    case generated
    /// A saved or built-in routine.
    case routine
    /// A stretch session from the Stretch tab.
    case stretch
}

nonisolated struct SessionStep: Codable, Equatable, Sendable {
    var kind: StepKind
    var phase: SessionPhase = .main
    /// The exercise's own name (no side suffix), or "Rest" / "Get Ready".
    var name: String
    var videoPath: String? = nil
    var side: Side? = nil
    /// Seconds. Already includes timer styles, custom timers and Both Sides.
    var duration: Int
    /// Which exercise of the session this step belongs to, zero-based. Both sides of one exercise
    /// share it, so they count as one in "N of M". Nil for rests and Get Ready.
    var exerciseIndex: Int? = nil
    /// Round, block or pass, for example "Round 2 of 4". Nil when the style has none.
    var roundLabel: String? = nil
    var moveType: SavedMoveType? = nil
    /// What "Up Next" shows while this step is current. Nil at the end.
    var nextName: String? = nil

    var isWork: Bool { kind == .work }

    /// "Plank", "Side Plank (Left)".
    var displayName: String {
        guard let side else { return name }
        return "\(name) (\(side.shortLabel))"
    }
}

nonisolated struct SessionPlan: Codable, Equatable, Sendable, Identifiable {
    /// Identifies this run. Anchors for any other plan are stale.
    var id: String
    /// When the plan was made; a device holding two keeps the newer.
    var createdAt: TimeInterval
    var title: String
    var kind: SessionKind
    /// `HKWorkoutActivityType` raw value to record the session as.
    var activityTypeRaw: UInt? = nil
    var steps: [SessionStep]

    var durations: [Int] { steps.map { max(0, $0.duration) } }
    var totalSeconds: Int { durations.reduce(0, +) }

    /// Number of distinct exercises (both sides of one count once).
    var exerciseCount: Int {
        Set(steps.compactMap(\.exerciseIndex)).count
    }

    /// Seconds from the start of the plan to the start of `index`.
    func offset(ofStep index: Int) -> Int {
        durations.prefix(max(0, min(index, steps.count))).reduce(0, +)
    }

    /// The 1-based "N" of "Exercise N of M" for a step. A rest or Get Ready points at the exercise
    /// that follows it (or the last one, at the end).
    func exerciseNumber(atStep index: Int) -> Int {
        guard exerciseCount > 0 else { return 0 }
        let order = exerciseOrder
        if steps.indices.contains(index), let own = steps[index].exerciseIndex {
            return (order[own] ?? 0) + 1
        }
        let start = min(max(index + 1, 0), steps.count)
        if let next = steps[start...].compactMap(\.exerciseIndex).first {
            return (order[next] ?? 0) + 1
        }
        return exerciseCount
    }

    /// exerciseIndex → position among the distinct exercises, in first-appearance order.
    private var exerciseOrder: [Int: Int] {
        var order: [Int: Int] = [:]
        for case let index? in steps.map(\.exerciseIndex) where order[index] == nil {
            order[index] = order.count
        }
        return order
    }
}

/// What the iPhone sends the Watch (and parks in the application context for a Watch that wakes
/// late): the plan and where its clock stands. 3.0 replaces the 2.x `planSync`, `workoutState`,
/// `timerUpdate` and `feedback` messages with this one message plus anchors.
nonisolated struct SessionSync: Codable, Equatable, Sendable {
    static let protocolVersion = 3

    var version: Int = SessionSync.protocolVersion
    var plan: SessionPlan
    var anchor: ClockAnchor
}

/// Durations the clock math in `PlanClock` needs, from a plan.
extension PlanClock {
    nonisolated static func position(plan: SessionPlan, anchor: ClockAnchor, at now: TimeInterval) -> PlanPosition {
        position(durations: plan.durations, anchor: anchor, at: now)
    }
}
