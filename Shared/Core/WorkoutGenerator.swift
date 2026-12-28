//  WorkoutGenerator.swift
//  Bodyweight WorkoutRandomizer
//
//  Turns the generator's settings and an exercise pool into a `WorkoutDraft`: the routine the
//  Generate tab previews, lets you edit, saves and starts. This is the routine-building half of
//  what used to be WorkoutGeneratorView.generateWorkout (about 600 lines inside a SwiftUI view);
//  the view now only gathers the pool from the catalog and the settings.
//
//  What changed on the way:
//   • Every slot's duration is resolved here, once, by `WorkoutTiming`, and stored on the slot.
//     Reordering or deleting in the preview used to re-run the positional rules, so moving one
//     slot changed the Pyramid or Blocks durations of others.
//   • A slot knows whether it is a rest and which side it is. Rests used to be exercises named
//     "Rest" and sides were "(Left)"/"(Right)" name suffixes.
//   • Pyramid no longer drops a Right side. Picking half a pass could overshoot by one on a
//     single-sided pick and the trim kept only the Left; the descending half also played Right
//     before Left. Units are now never split, and the mirror keeps each pair Left → Right.
//   • Randomness comes from an injected generator so tests are repeatable.

import Foundation

// MARK: - Input

nonisolated struct GeneratorInput: Sendable {
    /// What to draw from (Random source, or My List used as a pool). Deduplicated by name.
    var pool: [Exercise]
    /// My List in order, duplicates kept — used when `performAll` is on.
    var listed: [Exercise] = []
    var performAll: Bool = false
    var shuffleListOrder: Bool = false

    var style: TimerStyle = .standard
    var totalMinutes: Int = 10
    var exerciseDuration: Int = 20
    /// The rest Standard actually uses (already linked or manual).
    var restDuration: Int = 10
    var restEvery: Int = 1
    var restLinkedToWork: Bool = true
    var shuffleExerciseTime: Bool = false
    var shuffleDurationOptions: [Int] = [20, 30, 45, 60]

    var exercisesPerBlock: Int = 3
    var blockDurations: [Int] = [30, 25, 45]
    var blocksTotalSets: Int = 2
    var shuffleBlockSets: Bool = false
    /// Rest between full block cycles (nil when there's only one set).
    var blocksCycleRest: Int? = nil

    var shufflePyramidOrder: Bool = false

    /// Warm-up stretches already matched to the focus areas. Empty means no warm-up.
    var warmUpCandidates: [Exercise] = []
    /// Cool-down stretches already matched to the focus areas. Empty means no cool-down.
    var coolDownCandidates: [Exercise] = []
    var warmUpSecondsPerMove: Int = 30
    var coolDownSecondsPerHold: Int = 30
    var coolDownHoldCount: Int = 2

    var pyramidPlan: WorkoutTiming.PyramidPlan { WorkoutTiming.pyramidPlan(forTotalMinutes: totalMinutes) }

    var timing: WorkoutTiming {
        WorkoutTiming(
            style: style,
            exerciseDuration: exerciseDuration,
            restDuration: restDuration,
            blocksConfig: style == .blocks
                ? RepeatingBlocksConfig(exercisesPerBlock: exercisesPerBlock, blockDurations: blockDurations,
                                        cycleRestSeconds: blocksTotalSets > 1 ? blocksCycleRest : nil)
                : nil,
            pyramidLadder: pyramidPlan.ladder
        )
    }
}

// MARK: - Draft

/// One editable slot of a generated workout.
nonisolated struct DraftSlot: Identifiable, Equatable, Sendable {
    /// Unique within the draft; stays with the slot when it's moved.
    var id: Int
    /// The catalog exercise (for a rest, `Exercise.rest()`).
    var exercise: Exercise
    var side: Side? = nil
    var phase: SessionPhase = .main
    /// What the timer style gives this slot, worked out when the workout was generated.
    var baseDuration: Int
    /// A Custom Timers edit (or a Shuffle Exercise Time pick).
    var override: Int? = nil
    var roundLabel: String? = nil

    var isRest: Bool { exercise.isRest }
    var duration: Int { override ?? baseDuration }

    /// "Rest", "Plank", "Side Plank (Left)".
    var displayName: String {
        guard let side else { return exercise.name }
        return "\(exercise.name) (\(side.shortLabel))"
    }
}

nonisolated struct WorkoutDraft: Equatable, Sendable {
    var slots: [DraftSlot]
    var style: TimerStyle

    /// Ladder rounds are built from the sequence itself, so manual reordering would break them.
    var allowsReordering: Bool { !style.isLadder }

    var totalSeconds: Int { slots.reduce(0) { $0 + $1.duration } }

    mutating func move(at index: Int, by offset: Int) {
        let target = index + offset
        guard slots.indices.contains(index), slots.indices.contains(target) else { return }
        slots.swapAt(index, target)
    }

    /// Drag and drop: puts the exercise `id` where the exercise `targetID` is, shifting the ones
    /// between. Rests and round labels keep their places, so the work/rest pattern survives; the
    /// exercise takes its own duration along. A Left/Right pair moves together, and a warm-up or
    /// cool-down move stays in its own part. Dropping on a rest means the exercise after it.
    /// Returns false when nothing moved.
    @discardableResult
    mutating func moveExercise(_ id: Int, onto targetID: Int) -> Bool {
        guard allowsReordering,
              let from = slots.firstIndex(where: { $0.id == id }), !slots[from].isRest,
              var to = slots.firstIndex(where: { $0.id == targetID }) else { return false }
        if slots[to].isRest {
            guard let next = slots[to...].firstIndex(where: { !$0.isRest }) else { return false }
            to = next
        }
        let phase = slots[from].phase
        guard slots[to].phase == phase else { return false }

        let positions = slots.indices.filter { !slots[$0].isRest && slots[$0].phase == phase }
        var units: [[DraftSlot]] = []
        for position in positions {
            let slot = slots[position]
            if slot.side == .right, let last = units.last, last.count == 1, last[0].side == .left,
               last[0].exercise.name == slot.exercise.name {
                units[units.count - 1].append(slot)
            } else {
                units.append([slot])
            }
        }
        let landing = slots[to].id
        guard let source = units.firstIndex(where: { $0.contains { $0.id == id } }),
              let target = units.firstIndex(where: { $0.contains { $0.id == landing } }),
              source != target else { return false }
        units.insert(units.remove(at: source), at: target)

        for (position, var slot) in zip(positions, units.flatMap { $0 }) {
            slot.roundLabel = slots[position].roundLabel
            slots[position] = slot
        }
        return true
    }

    mutating func delete(at index: Int) {
        guard slots.indices.contains(index) else { return }
        slots.remove(at: index)
    }

    /// Drops rests an edit has stranded: any at the very start or end of the workout, and the
    /// shorter of two in a row (the earlier one if they match). The generator never produces
    /// either, so the editor calls this after each move or delete rather than `move`/`delete`
    /// doing it themselves.
    mutating func collapseRests() {
        var result: [DraftSlot] = []
        for slot in slots {
            if slot.isRest {
                if result.isEmpty { continue }
                if let last = result.last, last.isRest {
                    if slot.duration > last.duration { result[result.count - 1] = slot }
                    continue
                }
            }
            result.append(slot)
        }
        while result.last?.isRest == true { result.removeLast() }
        slots = result
    }

    mutating func setDuration(_ seconds: Int, forSlot id: Int) {
        guard let i = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[i].override = seconds == slots[i].baseDuration ? nil : seconds
    }

    mutating func clearOverrides() {
        for i in slots.indices { slots[i].override = nil }
    }

    /// The draft as saved-routine entries. A Left/Right pair that sits back to back becomes one
    /// single-sided entry (2.x saved them as two two-sided exercises named "… (Left)" and
    /// "… (Right)"). A rest becomes the rest of the entry before it.
    var savedExercises: [SavedRoutineExercise] {
        var result: [SavedRoutineExercise] = []
        var index = 0
        while index < slots.count {
            let slot = slots[index]
            if slot.isRest {
                if !result.isEmpty { result[result.count - 1].restDuration = slot.duration }
                index += 1
                continue
            }
            // Warm-up and cool-down stretches say whether they're held or moved; everything else
            // is a movement by definition.
            let moveType: SavedMoveType = slot.phase == .main ? .move : (slot.exercise.isMovement ? .move : .hold)
            if slot.side == .left, index + 1 < slots.count,
               slots[index + 1].side == .right, slots[index + 1].exercise.name == slot.exercise.name {
                result.append(SavedRoutineExercise(name: slot.exercise.name, duration: slot.duration,
                                                   singleSided: true, moveType: moveType))
                index += 2
                continue
            }
            result.append(SavedRoutineExercise(name: slot.displayName, duration: slot.duration,
                                               singleSided: false, moveType: moveType))
            index += 1
        }
        return result
    }
}

// MARK: - Generator

nonisolated enum WorkoutGenerator {

    /// Builds a workout, or nil when there's nothing to build it from.
    static func generate<R: RandomNumberGenerator>(_ input: GeneratorInput, using rng: inout R) -> WorkoutDraft? {
        guard !input.pool.isEmpty || (input.performAll && !input.listed.isEmpty) else { return nil }

        var core: [(exercise: Exercise, side: Side?)] = []
        var roundOfSlot: [String?] = []

        if input.style.isLadder {
            let built = ladder(input, rng: &rng)
            guard !built.slots.isEmpty else { return nil }
            core = built.slots
            roundOfSlot = built.rounds
        } else {
            core = mainSequence(input, rng: &rng)
            guard !core.isEmpty else { return nil }
            roundOfSlot = roundLabels(for: core, input: input)
        }

        // Warm-up and cool-down wrap whatever was built.
        let warmUp = buildWarmUp(input, rng: &rng)
        let coolDown = buildCoolDown(input, rng: &rng)

        var routine: [Exercise] = []
        var sides: [Side?] = []
        var labels: [String?] = []
        var phases: [SessionPhase] = []
        for move in warmUp {
            routine.append(move); sides.append(nil); labels.append(nil); phases.append(.warmUp)
        }
        if !warmUp.isEmpty {
            // One breath between the warm-up and the first working set.
            routine.append(.rest(preparationDuration: input.restDuration)); sides.append(nil); labels.append(nil); phases.append(.warmUp)
        }
        for (i, slot) in core.enumerated() {
            routine.append(slot.exercise); sides.append(slot.side); labels.append(roundOfSlot[i]); phases.append(.main)
        }
        for hold in coolDown {
            routine.append(hold.exercise); sides.append(hold.side); labels.append(nil); phases.append(.coolDown)
        }

        let timing = input.timing
        var slots: [DraftSlot] = []
        for index in routine.indices {
            slots.append(DraftSlot(id: index, exercise: routine[index], side: sides[index], phase: phases[index],
                                   baseDuration: timing.baseDuration(at: index, in: routine),
                                   roundLabel: labels[index]))
        }

        if input.style == .standard {
            let shuffles = input.shuffleExerciseTime && !input.shuffleDurationOptions.isEmpty
            // A linked rest is half of all the work since the last rest, not just of the exercise
            // before it: 30s + 60s earns 45s.
            var baseWork = 0
            var work = 0
            for index in slots.indices where slots[index].phase == .main {
                if slots[index].isRest {
                    if input.restLinkedToWork {
                        slots[index].baseDuration = WorkoutTiming.restSeconds(forWork: baseWork)
                        if shuffles { slots[index].override = WorkoutTiming.restSeconds(forWork: work) }
                    }
                    baseWork = 0
                    work = 0
                } else {
                    if shuffles { slots[index].override = input.shuffleDurationOptions.randomElement(using: &rng) }
                    baseWork += slots[index].baseDuration
                    work += slots[index].duration
                }
            }
        }
        return WorkoutDraft(slots: slots, style: input.style)
    }

    // MARK: Main sequence (Standard, Pyramid, Blocks)

    private typealias Slot = (exercise: Exercise, side: Side?)

    private static func mainSequence<R: RandomNumberGenerator>(_ input: GeneratorInput, rng: inout R) -> [Slot] {
        var exercises: [Slot] = []
        switch input.style {
        case .standard:
            if input.performAll {
                exercises = orderedUnits(input.listed, shuffle: input.shuffleListOrder, rng: &rng).flatMap { $0 }
            } else {
                exercises = balanced(from: input.pool, slots: standardSlotCount(input), exact: false, rng: &rng)
            }
            return withRests(exercises, every: max(1, input.restEvery))

        case .pyramid:
            let plan = input.pyramidPlan
            if input.shufflePyramidOrder {
                exercises = balanced(from: input.pool, slots: plan.ladder.count, exact: true, rng: &rng)
            } else {
                // Mirror the ascending half back down so an exercise keeps the same duration on
                // both sides of the climb. Each Left/Right pair stays Left → Right on the way down.
                let half = max(1, plan.pass.count / 2)
                for _ in 0..<plan.repeats {
                    let units = balancedUnits(from: input.pool, slots: half, exact: true, rng: &rng)
                    exercises += units.flatMap { $0 } + units.reversed().flatMap { $0 }
                }
            }
            return withRests(exercises, every: 1)

        case .blocks:
            let perSet = max(1, input.blockDurations.count * input.exercisesPerBlock)
            let baseUnits: [[Slot]]
            if input.performAll {
                baseUnits = fitUnits(orderedUnits(input.listed, shuffle: input.shuffleListOrder, rng: &rng), toSlots: perSet)
            } else {
                baseUnits = balancedUnits(from: input.pool, slots: perSet, exact: true, rng: &rng)
            }
            for _ in 0..<max(1, input.blocksTotalSets) {
                exercises += (input.shuffleBlockSets ? baseUnits.shuffled(using: &rng) : baseUnits).flatMap { $0 }
            }
            return withRests(exercises, every: 1)

        case .addOn, .addOnTakeAway:
            return []
        }
    }

    /// Standard sizes itself from Total Duration and the average work/rest cycle.
    static func standardSlotCount(_ input: GeneratorInput) -> Int {
        let every = max(1, input.restEvery)
        let workSeconds: Double
        var restSeconds: Double
        if input.shuffleExerciseTime, !input.shuffleDurationOptions.isEmpty {
            let options = input.shuffleDurationOptions
            workSeconds = Double(options.reduce(0, +)) / Double(options.count)
            restSeconds = input.restLinkedToWork
                ? Double(options.map { WorkoutTiming.restSeconds(forWork: $0) }.reduce(0, +)) / Double(options.count)
                : Double(input.restDuration)
        } else {
            workSeconds = Double(input.exerciseDuration)
            restSeconds = Double(input.restDuration)
        }
        // A linked rest covers every exercise since the last one.
        if input.restLinkedToWork, every > 1 {
            restSeconds = Double(WorkoutTiming.restSeconds(forWork: Int(workSeconds * Double(every))))
        }
        let fullCycle = workSeconds + restSeconds / Double(every)
        guard fullCycle > 0 else { return 1 }
        return max(1, Int(ceil(Double(input.totalMinutes) * 60 / fullCycle)))
    }

    /// A rest after every `every` exercise slots, never after the last one.
    private static func withRests(_ exercises: [Slot], every: Int) -> [Slot] {
        var result: [Slot] = []
        for (index, slot) in exercises.enumerated() {
            result.append(slot)
            if (index + 1) % every == 0 && index != exercises.count - 1 {
                result.append((Exercise.rest(), nil))
            }
        }
        return result
    }

    /// Round labels: "Block 2 · Set 1 of 3" for Blocks, "Pass 2 of 3" for a repeated Pyramid.
    private static func roundLabels(for slots: [Slot], input: GeneratorInput) -> [String?] {
        var labels: [String?] = []
        var work = 0
        switch input.style {
        case .blocks:
            let perBlock = max(1, input.exercisesPerBlock)
            let blocks = max(1, input.blockDurations.count)
            let sets = max(1, input.blocksTotalSets)
            for slot in slots {
                let position = slot.exercise.isRest ? max(0, work - 1) : work
                if !slot.exercise.isRest { work += 1 }
                let block = min((position % (perBlock * blocks)) / perBlock, blocks - 1) + 1
                let set = position / (perBlock * blocks) + 1
                labels.append(sets > 1 ? "Block \(block) · Set \(set) of \(sets)" : "Block \(block) of \(blocks)")
            }
        case .pyramid:
            let plan = input.pyramidPlan
            let passLength = max(1, plan.pass.count)
            for slot in slots {
                let position = slot.exercise.isRest ? max(0, work - 1) : work
                if !slot.exercise.isRest { work += 1 }
                labels.append(plan.repeats > 1 ? "Pass \(position / passLength + 1) of \(plan.repeats)" : nil)
            }
        default:
            labels = slots.map { _ in nil }
        }
        return labels
    }

    // MARK: Ladders (Add-On, Add-On + Take Away)

    private static func ladder<R: RandomNumberGenerator>(_ input: GeneratorInput, rng: inout R) -> (slots: [Slot], rounds: [String?]) {
        let takeAway = input.style == .addOnTakeAway
        // A ladder beyond ~10 rungs is impractical to remember, let alone perform.
        var units: [[Slot]] = []
        if input.performAll {
            var seen = Set<String>()
            let distinct = input.listed.filter { seen.insert($0.name).inserted }
            units = Array(orderedUnits(distinct, shuffle: input.shuffleListOrder, rng: &rng).prefix(10))
        } else {
            var seen = Set<String>()
            for exercise in input.pool.shuffled(using: &rng) where units.count < 10 {
                guard seen.insert(exercise.name).inserted else { continue }
                units.append(expandSides(exercise))
            }
        }
        guard !units.isEmpty else { return ([], []) }
        let rungs = bestLadderRungs(units: units, takeAway: takeAway, input: input)
        let sizes = ladderRoundSizes(rungs: rungs, takeAway: takeAway)

        var slots: [Slot] = []
        var rounds: [String?] = []
        for (round, size) in sizes.enumerated() {
            let label = "Round \(round + 1) of \(sizes.count)"
            for unit in units[0..<size] {
                for slot in unit {
                    slots.append(slot); rounds.append(label)
                    slots.append((Exercise.rest(), nil)); rounds.append(label)
                }
            }
        }
        // No trailing rest after the final exercise of the routine.
        if slots.last?.exercise.isRest == true { slots.removeLast(); rounds.removeLast() }
        return (slots, rounds)
    }

    /// 1…rungs ascending, then rungs-1…1 back down for the take-away variant.
    static func ladderRoundSizes(rungs: Int, takeAway: Bool) -> [Int] {
        guard rungs > 0 else { return [] }
        var sizes = Array(1...rungs)
        if takeAway, rungs > 1 { sizes += Array((1..<rungs).reversed()) }
        return sizes
    }

    /// The ladder size whose running time lands closest to the requested total.
    private static func bestLadderRungs(units: [[Slot]], takeAway: Bool, input: GeneratorInput) -> Int {
        let target = input.totalMinutes * 60
        let slotCost = input.exerciseDuration + input.restDuration
        var best = 1
        var bestDelta = Int.max
        for rungs in 1...units.count {
            let slots = ladderRoundSizes(rungs: rungs, takeAway: takeAway).reduce(0) { total, size in
                total + units[0..<size].reduce(0) { $0 + $1.count }
            }
            let delta = abs(max(0, slots * slotCost - input.restDuration) - target)
            if delta < bestDelta { bestDelta = delta; best = rungs }
        }
        return best
    }

    // MARK: Warm-up and cool-down

    private static func buildWarmUp<R: RandomNumberGenerator>(_ input: GeneratorInput, rng: inout R) -> [Exercise] {
        guard !input.warmUpCandidates.isEmpty else { return [] }
        let perMove = max(1, input.warmUpSecondsPerMove)
        let targetSeconds = max(perMove, input.totalMinutes * 60 / 10)
        let wanted = min(8, max(1, targetSeconds / perMove))
        // Mobility flows straight through — no rests between warm-up moves.
        return input.warmUpCandidates.shuffled(using: &rng).prefix(wanted).map {
            var move = $0
            move.preparationDuration = perMove
            return move
        }
    }

    private static func buildCoolDown<R: RandomNumberGenerator>(_ input: GeneratorInput, rng: inout R) -> [Slot] {
        guard !input.coolDownCandidates.isEmpty else { return [] }
        // Two-sided stretches are preferred so the cool-down stays brief.
        let preferred = input.coolDownCandidates.filter { !$0.singleSided }
        let source = preferred.count >= input.coolDownHoldCount ? preferred : input.coolDownCandidates
        return source.shuffled(using: &rng).prefix(input.coolDownHoldCount).flatMap { hold -> [Slot] in
            expandSides(hold).map { slot in
                var e = slot.exercise
                e.preparationDuration = input.coolDownSecondsPerHold
                return (e, slot.side)
            }
        }
    }

    // MARK: Picking

    /// A single-sided exercise is one pick that always runs as Left then Right.
    static func expandSides(_ exercise: Exercise) -> [(exercise: Exercise, side: Side?)] {
        exercise.singleSided ? [(exercise, .left), (exercise, .right)] : [(exercise, nil)]
    }

    private static func orderedUnits<R: RandomNumberGenerator>(_ list: [Exercise], shuffle: Bool, rng: inout R) -> [[Slot]] {
        let units = list.map { expandSides($0) }
        return shuffle ? units.shuffled(using: &rng) : units
    }

    /// Distinct exercises first, then repeats, as units (a pair is never split).
    ///
    /// With `exact`, the units add up to exactly `slots` whenever the pool allows: a pair that
    /// won't fit the last slot is passed over for a two-sided exercise. Without it, the last pick
    /// may overshoot by one (a pair), as Standard always has.
    static func balancedUnits<R: RandomNumberGenerator>(from pool: [Exercise], slots: Int, exact: Bool,
                                                        rng: inout R) -> [[(exercise: Exercise, side: Side?)]] {
        guard slots > 0, !pool.isEmpty else { return [] }
        var seen = Set<String>()
        let unique = pool.shuffled(using: &rng).filter { seen.insert($0.name).inserted }

        var result: [[Slot]] = []
        var count = 0
        var order = unique
        var cursor = 0
        var passesWithoutProgress = 0
        while count < slots {
            if cursor == order.count {
                order = unique.shuffled(using: &rng)
                cursor = 0
                passesWithoutProgress += 1
                // Only pairs left and one slot to fill: overshoot rather than loop forever.
                if passesWithoutProgress > 1 {
                    if let pair = order.first { result.append(expandSides(pair)) }
                    break
                }
            }
            let unit = expandSides(order[cursor])
            cursor += 1
            if exact && count + unit.count > slots { continue }
            result.append(unit)
            count += unit.count
            passesWithoutProgress = 0
        }
        return result
    }

    static func balanced<R: RandomNumberGenerator>(from pool: [Exercise], slots: Int, exact: Bool,
                                                   rng: inout R) -> [(exercise: Exercise, side: Side?)] {
        balancedUnits(from: pool, slots: slots, exact: exact, rng: &rng).flatMap { $0 }
    }

    /// Exactly `slots` slots taken from the units in order, cycling through the list if it runs
    /// out. A Left/Right pair is never split: a pair that won't fit the last slot is skipped in
    /// favour of a later single.
    static func fitUnits<T>(_ units: [[T]], toSlots slots: Int) -> [[T]] {
        guard !units.isEmpty, slots > 0 else { return [] }
        var result: [[T]] = []
        var count = 0
        var index = 0
        var skippedInARow = 0
        while count < slots {
            let unit = units[index % units.count]
            index += 1
            if count + unit.count <= slots {
                result.append(unit)
                count += unit.count
                skippedInARow = 0
            } else {
                skippedInARow += 1
                if skippedInARow >= units.count { break }   // only pairs left, and none fit
            }
        }
        return result
    }
}
