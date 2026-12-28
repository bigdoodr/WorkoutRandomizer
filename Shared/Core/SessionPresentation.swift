//  SessionPresentation.swift
//  Bodyweight WorkoutRandomizer
//
//  Every label a player shows, derived from the engine at a moment in time. The iPhone, Mac and
//  Apple Watch all read this, so they can't disagree about "Exercise N of M", "Up Next", the side,
//  or the round — which they did in 2.x, because each worked those out separately.

import Foundation

nonisolated struct SessionPresentation: Equatable, Sendable {
    /// "Push-Ups", "Rest", "Get Ready", "Workout Complete".
    var title: String
    /// "Left Side" / "Right Side" for single-sided work.
    var sideLabel: String?
    /// "Warm-Up" or "Cool-Down"; nil in the main part.
    var phaseLabel: String?
    /// "Round 2 of 4", "Block 1 · Set 2 of 3".
    var roundLabel: String?
    /// "Up Next" text, nil at the end.
    var upNext: String?
    /// The step after the current one is a rest (so Up Next comes after it).
    var restBeforeNext: Bool
    /// "Exercise 3 of 12" pieces.
    var exerciseNumber: Int
    var exerciseCount: Int
    var remaining: Int
    var stepProgress: Double
    var overallProgress: Double
    var kind: StepKind?
    /// Hold or Move, for stretch sessions.
    var moveType: SavedMoveType?
    var isPaused: Bool
    var isFinished: Bool
    /// The step whose video to show (the upcoming exercise during a rest or Get Ready).
    var videoStep: Int?
    /// The next exercise's step, for the Up Next preview.
    var nextWorkStep: Int?
    /// Seconds until the next exercise starts, counting any rest in between. Nil at the end.
    var secondsUntilNext: Int?

    /// How long before the next exercise its preview appears.
    static let previewSeconds = 10
    /// Time to show the next exercise's clip. Not for the second side of the same exercise.
    var previewsNext: Bool

    var isRestLike: Bool { kind == .rest || kind == .getReady }
    var progressLine: String? {
        exerciseCount > 0 ? "Exercise \(exerciseNumber) of \(exerciseCount)" : nil
    }

    init(engine: SessionEngine, now: TimeInterval) {
        let plan = engine.plan
        let index = engine.current
        exerciseCount = plan.exerciseCount
        isPaused = engine.isPaused
        isFinished = engine.isFinished
        overallProgress = engine.overallProgress(at: now)

        guard let step = engine.currentStep else {
            title = "Workout Complete"
            sideLabel = nil; phaseLabel = nil; roundLabel = nil; upNext = nil
            restBeforeNext = false
            exerciseNumber = exerciseCount
            remaining = 0; stepProgress = 1
            kind = nil; moveType = nil; videoStep = nil; nextWorkStep = nil
            secondsUntilNext = nil; previewsNext = false
            return
        }

        title = step.name
        sideLabel = step.side?.label
        switch step.phase {
        case .warmUp: phaseLabel = "Warm-Up"
        case .coolDown: phaseLabel = "Cool-Down"
        case .main: phaseLabel = nil
        }
        roundLabel = step.roundLabel
        upNext = step.nextName
        restBeforeNext = plan.steps.indices.contains(index + 1) && !plan.steps[index + 1].isWork
        exerciseNumber = plan.exerciseNumber(atStep: index)
        remaining = engine.remaining(at: now)
        stepProgress = engine.stepProgress(at: now)
        kind = step.kind
        moveType = step.moveType

        let following = plan.steps.indices.contains(index + 1)
            ? plan.steps[(index + 1)...].firstIndex(where: { $0.isWork }) : nil
        nextWorkStep = following
        videoStep = step.isWork ? index : following

        if let following {
            let between = plan.steps[(index + 1)..<following].reduce(0) { $0 + max(0, $1.duration) }
            let seconds = remaining + between
            let isSecondSide = step.isWork && plan.steps[following].exerciseIndex == step.exerciseIndex
            secondsUntilNext = seconds
            previewsNext = seconds <= Self.previewSeconds && !isSecondSide
        } else {
            secondsUntilNext = nil
            previewsNext = false
        }
    }
}

nonisolated enum SessionFormat {
    /// 75 → "1:15", 9 → "0:09".
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 600 → "10 min", 615 → "10m 15s".
    static func duration(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return s == 0 ? "\(m) min" : "\(m)m \(s)s"
    }
}
