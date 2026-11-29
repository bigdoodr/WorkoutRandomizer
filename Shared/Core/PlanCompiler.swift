//  PlanCompiler.swift
//  Bodyweight WorkoutRandomizer
//
//  The one place a session becomes a `SessionPlan`. Each of the three players used to build its
//  own step list — the main player from `[Exercise]` + `WorkoutTiming`, the saved-routine player in
//  `buildSteps()`, the stretch player through `StretchPlanBuilder` — and each worked out "N of M"
//  and "Next" its own way.
//
//  Fixes that fall out of doing it once:
//   • A saved routine no longer rests after its last exercise (and its total no longer counts it).
//   • Both sides of a generated single-sided exercise count as one exercise.

import Foundation

nonisolated enum PlanCompiler {

    static let getReadyName = "Get Ready"
    static let restName = "Rest"

    // MARK: Generated workouts

    static func compile(draft: WorkoutDraft, title: String, activityTypeRaw: UInt?,
                        id: String = UUID().uuidString, createdAt: TimeInterval = Date().timeIntervalSince1970) -> SessionPlan {
        var steps: [SessionStep] = []
        var exerciseIndex = -1
        var previous: DraftSlot?
        for slot in draft.slots {
            if slot.isRest {
                steps.append(SessionStep(kind: .rest, phase: slot.phase, name: restName, duration: slot.duration,
                                         roundLabel: slot.roundLabel))
            } else {
                // The Right side right after its Left is the same exercise.
                let isSecondSide = slot.side == .right && previous?.side == .left
                    && previous?.exercise.name == slot.exercise.name
                if !isSecondSide { exerciseIndex += 1 }
                let moveType: SavedMoveType = slot.phase == .main ? .move : (slot.exercise.isMovement ? .move : .hold)
                steps.append(SessionStep(kind: .work, phase: slot.phase, name: slot.exercise.name,
                                         videoPath: slot.exercise.videoPath, side: slot.side, duration: slot.duration,
                                         exerciseIndex: exerciseIndex, roundLabel: slot.roundLabel, moveType: moveType))
            }
            previous = slot
        }
        fillNextNames(&steps, skipSecondSide: false)
        return SessionPlan(id: id, createdAt: createdAt, title: title, kind: .generated,
                           activityTypeRaw: activityTypeRaw, steps: steps)
    }

    // MARK: Saved routines

    static func compile(routine exercises: [SavedRoutineExercise], title: String, activityTypeRaw: UInt?,
                        id: String = UUID().uuidString, createdAt: TimeInterval = Date().timeIntervalSince1970) -> SessionPlan {
        var steps: [SessionStep] = []
        for (index, ex) in exercises.enumerated() {
            let isLast = index == exercises.count - 1
            let work = { (side: Side?) in
                SessionStep(kind: .work, name: ex.name, side: side, duration: ex.duration,
                            exerciseIndex: index, moveType: ex.moveType)
            }
            let rest = SessionStep(kind: .rest, name: restName, duration: ex.restDuration)
            if ex.singleSided {
                steps.append(work(.left))
                if ex.restAfterEachSide && ex.restDuration > 0 { steps.append(rest) }
                steps.append(work(.right))
            } else {
                steps.append(work(nil))
            }
            // Nothing follows the last exercise, so its rest would only delay the recap.
            if ex.restDuration > 0 && !isLast { steps.append(rest) }
        }
        fillNextNames(&steps, skipSecondSide: false)
        return SessionPlan(id: id, createdAt: createdAt, title: title, kind: .routine,
                           activityTypeRaw: activityTypeRaw, steps: steps)
    }

    /// How long a saved routine actually runs.
    static func routineSeconds(_ exercises: [SavedRoutineExercise]) -> Int {
        compile(routine: exercises, title: "", activityTypeRaw: nil, id: "", createdAt: 0).totalSeconds
    }

    // MARK: Stretch sessions

    nonisolated struct StretchItem: Equatable, Sendable {
        var name: String
        var singleSided: Bool
        var videoPath: String? = nil
        var isMovement: Bool = false
    }

    /// An optional lead-in Get Ready, then for each stretch (after the first) a Get Ready, then its
    /// hold — twice, Left then Right, for a single-sided stretch in Both Sides mode.
    static func compile(stretches items: [StretchItem], holdDuration: Int, bothSides: Bool,
                        transitionDuration: Int, leadIn: Bool, title: String, activityTypeRaw: UInt?,
                        id: String = UUID().uuidString, createdAt: TimeInterval = Date().timeIntervalSince1970) -> SessionPlan {
        var steps: [SessionStep] = []
        for (index, item) in items.enumerated() {
            if index > 0 || leadIn {
                steps.append(SessionStep(kind: .getReady, name: getReadyName, duration: transitionDuration))
            }
            let twoSides = bothSides && item.singleSided
            let hold = { (side: Side?) in
                SessionStep(kind: .work, name: item.name, videoPath: item.videoPath, side: side,
                            duration: holdDuration, exerciseIndex: index,
                            moveType: item.isMovement ? .move : .hold)
            }
            steps.append(hold(twoSides ? .left : nil))
            if twoSides { steps.append(hold(.right)) }
        }
        // A hold points at the next stretch, not at its own second side.
        fillNextNames(&steps, skipSecondSide: true)
        return SessionPlan(id: id, createdAt: createdAt, title: title, kind: .stretch,
                           activityTypeRaw: activityTypeRaw, steps: steps)
    }

    // MARK: Up Next

    /// While a step is current, "Up Next" names the next exercise (rests and Get Ready are passed
    /// over — the countdown already says a rest is coming). In a stretch session a hold names the
    /// next stretch rather than its own second side.
    static func fillNextNames(_ steps: inout [SessionStep], skipSecondSide: Bool) {
        for i in steps.indices {
            var j = i + 1
            var next: String?
            while j < steps.count {
                let candidate = steps[j]
                if candidate.isWork {
                    let sameExercise = candidate.exerciseIndex != nil && candidate.exerciseIndex == steps[i].exerciseIndex
                    if skipSecondSide && sameExercise { j += 1; continue }
                    next = skipSecondSide ? candidate.name : candidate.displayName
                    break
                }
                j += 1
            }
            steps[i].nextName = next
        }
    }
}
