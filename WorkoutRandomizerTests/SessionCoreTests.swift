//  SessionCoreTests.swift
//  Bodyweight WorkoutRandomizer
//
//  Tests for the 3.0 core in Shared/Core: generator, compiler, session engine, labels, history.
//  Foundation only, so they also run on Linux against the same source files.

import Foundation
import Testing
@testable import WorkoutRandomizer

/// Repeatable randomness for the generator.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func ex(_ name: String, sided: Bool = false, video: String? = nil) -> Exercise {
    Exercise(name: name, videoPath: video, equipment: ["None"], singleSided: sided)
}

private let pool: [Exercise] = [
    ex("Push-Ups"), ex("Squats"), ex("Plank"), ex("Burpees"), ex("Lunges", sided: true),
    ex("Side Plank", sided: true), ex("Mountain Climbers"), ex("Glute Bridge"), ex("Sit-Ups"),
    ex("Jumping Jacks"), ex("Step-Ups", sided: true), ex("Superman"),
]

/// Every Left is followed by its own Right (only a rest may sit between them), and no Right
/// appears without one.
private func sidesArePaired(_ all: [DraftSlot]) -> Bool {
    let slots = all.filter { !$0.isRest }
    var i = 0
    while i < slots.count {
        let slot = slots[i]
        if slot.side == .left {
            guard i + 1 < slots.count, slots[i + 1].side == .right,
                  slots[i + 1].exercise.name == slot.exercise.name else { return false }
            i += 2
        } else if slot.side == .right {
            return false
        } else {
            i += 1
        }
    }
    return true
}

private func plan(_ durations: [Int], kinds: [StepKind]? = nil) -> SessionPlan {
    let steps = durations.enumerated().map { i, d in
        let kind = kinds?[i] ?? (i % 2 == 0 ? .work : .rest)
        return SessionStep(kind: kind, name: kind == .work ? "E\(i)" : "Rest", duration: d,
                           exerciseIndex: kind == .work ? i : nil)
    }
    var steps2 = steps
    PlanCompiler.fillNextNames(&steps2, skipSecondSide: false)
    return SessionPlan(id: "P", createdAt: 0, title: "Test", kind: .generated, steps: steps2)
}

// MARK: - Generator

struct GeneratorTests {

    @Test func standardFillsTheTotalWithRestsBetweenButNotAfter() throws {
        var rng = SeededGenerator(seed: 1)
        let input = GeneratorInput(pool: pool, totalMinutes: 10, exerciseDuration: 30, restDuration: 15)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        #expect(draft.slots.last?.isRest == false)
        #expect(draft.slots.first?.isRest == false)
        // 600 s / 45 s per cycle = 14 work slots (a pair can overshoot by one).
        let work = draft.slots.filter { !$0.isRest }.count
        #expect(work == 14 || work == 15)
        #expect(sidesArePaired(draft.slots))
        #expect(draft.slots.allSatisfy { $0.duration == ($0.isRest ? 15 : 30) })
    }

    @Test func pyramidNeverSplitsAPairAndMirrorsLeftBeforeRight() throws {
        // Many seeds: the 2.x trim dropped a Right side whenever the half-pass pick overshot.
        for seed in 0..<300 as Range<UInt64> {
            var rng = SeededGenerator(seed: seed)
            let input = GeneratorInput(pool: pool, style: .pyramid, totalMinutes: 15)
            let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
            #expect(sidesArePaired(draft.slots), "seed \(seed)")
            let work = draft.slots.filter { !$0.isRest }
            #expect(work.count == input.pyramidPlan.ladder.count, "seed \(seed)")
            // Durations follow the ladder exactly.
            #expect(work.map(\.duration) == input.pyramidPlan.ladder, "seed \(seed)")
        }
    }

    @Test func pyramidKeepsAnExerciseAtTheSameDurationOnBothSidesOfTheClimb() throws {
        var rng = SeededGenerator(seed: 7)
        let input = GeneratorInput(pool: pool, style: .pyramid, totalMinutes: 10)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        let work = draft.slots.filter { !$0.isRest }
        let half = work.count / input.pyramidPlan.repeats / 2
        let up = work.prefix(half).map(\.exercise.name)
        let down = work[half..<(2 * half)].map(\.exercise.name)
        // Units mirror (pairs stay in order), so the names reversed match unit-wise.
        #expect(Set(up) == Set(down))
    }

    @Test func blocksRepeatTheSameBaseSetWithExactSize() throws {
        for seed in 0..<100 as Range<UInt64> {
            var rng = SeededGenerator(seed: seed)
            let input = GeneratorInput(pool: pool, style: .blocks, exercisesPerBlock: 2,
                                       blockDurations: [30, 40], blocksTotalSets: 3, blocksCycleRest: 60)
            let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
            let work = draft.slots.filter { !$0.isRest }
            #expect(work.count == 12, "seed \(seed)")
            let sets = stride(from: 0, to: 12, by: 4).map { Array(work[$0..<$0 + 4]).map(\.displayName) }
            #expect(sets[0] == sets[1] && sets[1] == sets[2], "seed \(seed)")
            #expect(work.map(\.duration) == [30, 30, 40, 40, 30, 30, 40, 40, 30, 30, 40, 40], "seed \(seed)")
            #expect(sidesArePaired(draft.slots), "seed \(seed)")
            // The rest closing a full cycle is the cycle rest.
            let rests = draft.slots.filter(\.isRest).map(\.duration)
            #expect(rests[3] == 60 && rests[7] == 60, "seed \(seed)")
            #expect(draft.slots.first?.roundLabel == "Block 1 · Set 1 of 3")
        }
    }

    @Test func addOnLadderBuildsRoundsAndLabelsThem() throws {
        var rng = SeededGenerator(seed: 3)
        let twoSided = pool.filter { !$0.singleSided }
        let input = GeneratorInput(pool: twoSided, style: .addOn, totalMinutes: 5, exerciseDuration: 20, restDuration: 10)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        let work = draft.slots.filter { !$0.isRest }
        // Round r runs the first r rungs.
        let rounds = Dictionary(grouping: work, by: { $0.roundLabel ?? "" })
        let sizes = rounds.keys.sorted().map { rounds[$0]!.count }
        #expect(sizes.sorted() == Array(1...rounds.count))
        #expect(draft.allowsReordering == false)
        #expect(draft.slots.last?.isRest == false)
    }

    @Test func warmUpAndCoolDownWrapTheWorkout() throws {
        var rng = SeededGenerator(seed: 4)
        var input = GeneratorInput(pool: pool, totalMinutes: 10, exerciseDuration: 30, restDuration: 15)
        input.warmUpCandidates = [ex("Arm Circles"), ex("Leg Swings"), ex("Cat-Cow")]
        input.coolDownCandidates = [ex("Child's Pose"), ex("Pigeon", sided: true), ex("Cobra")]
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        #expect(draft.slots.prefix(2).allSatisfy { $0.phase == .warmUp && !$0.isRest && $0.duration == 30 })
        let transition = try #require(draft.slots.first { $0.phase == .warmUp && $0.isRest })
        #expect(transition.duration == 15)
        #expect(draft.slots.suffix(2).allSatisfy { $0.phase == .coolDown })
        #expect(draft.slots.first { $0.phase == .main }.map { !$0.isRest } == true)
    }

    @Test func shuffledTimesPickFromThePresetsAndLinkTheRest() throws {
        var rng = SeededGenerator(seed: 5)
        let input = GeneratorInput(pool: pool, totalMinutes: 10, exerciseDuration: 20, restDuration: 10,
                                   restLinkedToWork: true, shuffleExerciseTime: true)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        for (i, slot) in draft.slots.enumerated() {
            if slot.isRest {
                #expect(slot.duration == WorkoutTiming.restSeconds(forWork: draft.slots[i - 1].duration))
            } else {
                #expect([20, 30, 45, 60].contains(slot.duration))
            }
        }
    }

    @Test func aLinkedRestIsHalfOfAllTheWorkSinceTheLastRest() throws {
        for every in 1...5 {
            for shuffle in [false, true] {
                var rng = SeededGenerator(seed: UInt64(every))
                let input = GeneratorInput(pool: pool, totalMinutes: 20, exerciseDuration: 20, restDuration: 10,
                                           restEvery: every, restLinkedToWork: true, shuffleExerciseTime: shuffle)
                let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
                var work = 0
                var rests = 0
                for slot in draft.slots {
                    if slot.isRest {
                        #expect(slot.duration == WorkoutTiming.restSeconds(forWork: work))
                        work = 0
                        rests += 1
                    } else { work += slot.duration }
                }
                #expect(rests > 0)
                if !shuffle { #expect(abs(draft.totalSeconds - 20 * 60) <= 90) }
            }
        }
        #expect(WorkoutTiming.restSeconds(forWork: 30 + 60) == 45)
    }

    @Test func aManualRestIgnoresTheWork() throws {
        var rng = SeededGenerator(seed: 3)
        let input = GeneratorInput(pool: pool, totalMinutes: 10, restDuration: 60, restEvery: 3,
                                   restLinkedToWork: false, shuffleExerciseTime: true)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        #expect(draft.slots.filter(\.isRest).allSatisfy { $0.duration == 60 })
    }

    private func reorderDraft(style: TimerStyle = .standard) -> WorkoutDraft {
        WorkoutDraft(slots: [
            DraftSlot(id: 0, exercise: ex("Warm"), phase: .warmUp, baseDuration: 30),
            DraftSlot(id: 1, exercise: ex("A"), baseDuration: 20, roundLabel: "1"),
            DraftSlot(id: 2, exercise: .rest(), baseDuration: 10, roundLabel: "1"),
            DraftSlot(id: 3, exercise: ex("L", sided: true), side: .left, baseDuration: 30, roundLabel: "1"),
            DraftSlot(id: 4, exercise: .rest(), baseDuration: 15, roundLabel: "1"),
            DraftSlot(id: 5, exercise: ex("L", sided: true), side: .right, baseDuration: 30, roundLabel: "2"),
            DraftSlot(id: 6, exercise: .rest(), baseDuration: 15, roundLabel: "2"),
            DraftSlot(id: 7, exercise: ex("B"), baseDuration: 45, override: 50, roundLabel: "2"),
        ], style: style)
    }

    @Test func draggingAnExerciseKeepsRestsLabelsAndPairsInPlace() {
        var draft = reorderDraft()
        let labels = draft.slots.map(\.roundLabel)
        let moved1 = draft.moveExercise(1, onto: 7)
        #expect(moved1)
        #expect(draft.slots.map(\.id) == [0, 3, 2, 5, 4, 7, 6, 1])
        #expect(draft.slots.map(\.roundLabel) == labels)
        #expect(draft.slots[5].duration == 50)

        // Dragging either side of a pair moves both, still Left then Right.
        draft = reorderDraft()
        let moved2 = draft.moveExercise(5, onto: 7)
        #expect(moved2)
        #expect(draft.slots.map(\.id) == [0, 1, 2, 7, 4, 3, 6, 5])

        // Upwards, dropping on a rest: lands on the exercise after it.
        draft = reorderDraft()
        let moved3 = draft.moveExercise(7, onto: 2)
        #expect(moved3)
        #expect(draft.slots.map(\.id) == [0, 1, 2, 7, 4, 3, 6, 5])
    }

    @Test func dragsThatMakeNoSenseChangeNothing() {
        var draft = reorderDraft()
        let before = draft
        let moved4 = draft.moveExercise(3, onto: 5)
        #expect(!moved4)   // its own other side
        let moved5 = draft.moveExercise(1, onto: 0)
        #expect(!moved5)   // into the warm-up
        let moved6 = draft.moveExercise(2, onto: 7)
        #expect(!moved6)   // a rest
        let moved7 = draft.moveExercise(99, onto: 7)
        #expect(!moved7)
        #expect(draft == before)
        var ladder = reorderDraft(style: .addOn)
        let moved8 = ladder.moveExercise(1, onto: 7)
        #expect(!moved8)
    }

    @Test func longSlotsAreFlaggedOnlyForHardLevels() {
        #expect(DurationAdvice.isTooLong(60, difficulty: "Expert/Advanced"))
        #expect(!DurationAdvice.isTooLong(45, difficulty: "Expert/Advanced"))
        #expect(!DurationAdvice.isTooLong(90, difficulty: "Hard"))
        #expect(DurationAdvice.isTooLong(95, difficulty: "Hard"))
        #expect(!DurationAdvice.isTooLong(300, difficulty: "Beginner"))
        #expect(!DurationAdvice.isTooLong(300, difficulty: nil))
    }

    @Test func performAllRunsTheListInOrder() throws {
        var rng = SeededGenerator(seed: 6)
        let list = [ex("A"), ex("B", sided: true), ex("C")]
        let input = GeneratorInput(pool: list, listed: list, performAll: true)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        #expect(draft.slots.filter { !$0.isRest }.map(\.displayName) == ["A", "B (Left)", "B (Right)", "C"])
    }

    @Test func aCustomExerciseNamedRestIsStillAnExercise() throws {
        var rng = SeededGenerator(seed: 8)
        let input = GeneratorInput(pool: [ex("Rest"), ex("Squats")], totalMinutes: 2, exerciseDuration: 30, restDuration: 10)
        let draft = try #require(WorkoutGenerator.generate(input, using: &rng))
        #expect(draft.slots.contains { $0.exercise.name == "Rest" && !$0.isRest && $0.duration == 30 })
    }

    @Test func editingOneSlotLeavesTheOthersAlone() throws {
        var rng = SeededGenerator(seed: 9)
        var draft = try #require(WorkoutGenerator.generate(GeneratorInput(pool: pool, style: .pyramid, totalMinutes: 10), using: &rng))
        let before = draft.slots.map(\.duration)
        draft.move(at: 0, by: 1)          // swap the first exercise and the rest after it
        #expect(draft.slots.map(\.duration).sorted() == before.sorted())
        #expect(draft.slots[0].duration == before[1] && draft.slots[1].duration == before[0])
        draft.delete(at: 0)
        #expect(Array(draft.slots.map(\.duration)) == [before[0]] + Array(before.dropFirst(2)))
        let id = draft.slots[2].id
        draft.setDuration(99, forSlot: id)
        #expect(draft.slots[2].duration == 99)
        draft.clearOverrides()
        #expect(draft.slots[2].override == nil)
    }

    @Test func collapsingRestsDropsStrandedOnesAndKeepsTheLongerOfAPair() {
        // E R E R E, then the middle exercise is deleted: two rests in a row (10s, 20s).
        var draft = WorkoutDraft(slots: [
            DraftSlot(id: 0, exercise: ex("A"), baseDuration: 30),
            DraftSlot(id: 1, exercise: .rest(), baseDuration: 10),
            DraftSlot(id: 2, exercise: ex("B"), baseDuration: 30),
            DraftSlot(id: 3, exercise: .rest(), baseDuration: 20),
            DraftSlot(id: 4, exercise: ex("C"), baseDuration: 30),
        ], style: .standard)
        draft.delete(at: 2)
        draft.collapseRests()
        #expect(draft.slots.map(\.id) == [0, 3, 4])
        #expect(draft.slots.map(\.duration) == [30, 20, 30])

        // Moving the first exercise down puts a rest first; moving the last one up puts a rest last.
        draft.move(at: 0, by: 1)
        #expect(draft.slots.first?.isRest == true)
        draft.collapseRests()
        #expect(draft.slots.map(\.id) == [0, 4])
        var trailing = WorkoutDraft(slots: [
            DraftSlot(id: 0, exercise: ex("A"), baseDuration: 30),
            DraftSlot(id: 1, exercise: .rest(), baseDuration: 10),
            DraftSlot(id: 2, exercise: ex("B"), baseDuration: 30),
        ], style: .standard)
        trailing.move(at: 2, by: -1)
        trailing.collapseRests()
        #expect(trailing.slots.map(\.id) == [0, 2])
        // Nothing to collapse leaves the draft alone.
        var untouched = draft
        untouched.collapseRests()
        #expect(untouched == draft)
    }

    @Test func savingMergesASidePairIntoOneSingleSidedExercise() {
        let slots = [
            DraftSlot(id: 0, exercise: ex("Lunges", sided: true), side: .left, baseDuration: 30),
            DraftSlot(id: 1, exercise: ex("Lunges", sided: true), side: .right, baseDuration: 30),
            DraftSlot(id: 2, exercise: .rest(), baseDuration: 15),
            DraftSlot(id: 3, exercise: ex("Squats"), baseDuration: 30),
        ]
        let saved = WorkoutDraft(slots: slots, style: .standard).savedExercises
        #expect(saved.count == 2)
        #expect(saved[0].name == "Lunges" && saved[0].singleSided && saved[0].restDuration == 15)
        #expect(saved[1].name == "Squats" && saved[1].moveType == .move)
    }

    @Test func fitUnitsKeepsTheOldBehaviour() {
        let units = [["A"], ["B1", "B2"], ["C"]]
        #expect(WorkoutGenerator.fitUnits(units, toSlots: 5).flatMap { $0 } == ["A", "B1", "B2", "C", "A"])
        #expect(WorkoutGenerator.fitUnits([["L", "R"]], toSlots: 1).isEmpty)
    }
}

// MARK: - Compiler

struct CompilerTests {

    @Test func generatedSidesCountAsOneExercise() {
        let slots = [
            DraftSlot(id: 0, exercise: ex("Lunges", sided: true), side: .left, baseDuration: 30),
            DraftSlot(id: 1, exercise: ex("Lunges", sided: true), side: .right, baseDuration: 30),
            DraftSlot(id: 2, exercise: .rest(), baseDuration: 15),
            DraftSlot(id: 3, exercise: ex("Squats"), baseDuration: 30),
        ]
        let plan = PlanCompiler.compile(draft: WorkoutDraft(slots: slots, style: .standard), title: "W", activityTypeRaw: nil)
        #expect(plan.exerciseCount == 2)
        #expect(plan.exerciseNumber(atStep: 1) == 1)
        #expect(plan.exerciseNumber(atStep: 2) == 2)    // a rest points at what's next
        #expect(plan.steps[0].nextName == "Lunges (Right)")
        #expect(plan.steps[1].nextName == "Squats")
        #expect(plan.steps[3].nextName == nil)
    }

    @Test func savedRoutinesDropTheRestAfterTheLastExercise() {
        let routine = [
            SavedRoutineExercise(name: "A", duration: 40, restDuration: 20, moveType: .move),
            SavedRoutineExercise(name: "B", duration: 30, restDuration: 10, singleSided: true, restAfterEachSide: true, moveType: .move),
            SavedRoutineExercise(name: "C", duration: 45, restDuration: 15, moveType: .move),
        ]
        let plan = PlanCompiler.compile(routine: routine, title: "R", activityTypeRaw: nil)
        #expect(plan.steps.map(\.kind) == [.work, .rest, .work, .rest, .work, .rest, .work])
        #expect(plan.steps.last?.name == "C")
        #expect(plan.totalSeconds == 40 + 20 + 30 + 10 + 30 + 10 + 45)
        #expect(PlanCompiler.routineSeconds(routine) == plan.totalSeconds)
        #expect(plan.exerciseCount == 3)
    }

    @Test func stretchesLayOutGetReadyAndBothSides() {
        let items = [PlanCompiler.StretchItem(name: "Pigeon", singleSided: true),
                     PlanCompiler.StretchItem(name: "Cobra", singleSided: false)]
        let plan = PlanCompiler.compile(stretches: items, holdDuration: 30, bothSides: true,
                                        transitionDuration: 5, leadIn: false, title: "S", activityTypeRaw: nil)
        #expect(plan.steps.map(\.kind) == [.work, .work, .getReady, .work])
        #expect(plan.steps.map(\.side) == [.left, .right, nil, nil])
        // A hold points at the next stretch, not its own second side.
        #expect(plan.steps[0].nextName == "Cobra")
        #expect(plan.steps[2].nextName == "Cobra")
        #expect(plan.exerciseNumber(atStep: 2) == 2)
        let leadIn = PlanCompiler.compile(stretches: items, holdDuration: 30, bothSides: false,
                                          transitionDuration: 5, leadIn: true, title: "S", activityTypeRaw: nil)
        #expect(leadIn.steps.map(\.kind) == [.getReady, .work, .getReady, .work])
    }

    @Test func syncRoundTripsThroughJSON() throws {
        let p = plan([20, 10, 30])
        let sync = SessionSync(plan: p, anchor: PlanClock.startAnchor(planID: p.id, now: 5, source: .phone))
        let data = try JSONEncoder().encode(sync)
        #expect(try JSONDecoder().decode(SessionSync.self, from: data) == sync)
        #expect(sync.version == 3)
    }
}

// MARK: - Engine

struct SessionEngineTests {

    @Test func advancesFromTheClockAloneAndFinishesOnce() {
        var engine = SessionEngine(plan: plan([20, 10, 30]), now: 100)
        #expect(engine.remaining(at: 100) == 20)
        #expect(engine.tick(now: 110).isEmpty)
        #expect(engine.tick(now: 120) == [.advanced(from: 0, to: 1, reason: .natural, passed: 1)])
        #expect(engine.remaining(at: 125) == 5)
        #expect(engine.tick(now: 160) == [.finished(reason: .natural)])
        #expect(engine.tick(now: 200).isEmpty)
        #expect(engine.totals(now: 200).completedExercises == ["E0", "E2"])
        #expect(engine.totals(now: 200).totalSeconds == 60)
    }

    @Test func catchingUpAfterALockIsOneStepChange() {
        var engine = SessionEngine(plan: plan([20, 10, 30, 10, 20]), now: 0)
        // Phone locked from 5 s to 65 s.
        let events = engine.tick(now: 65)
        #expect(events == [.advanced(from: 0, to: 3, reason: .natural, passed: 3)])
        #expect(engine.log.map(\.outcome) == [.completed, .completed, .completed])
    }

    @Test func warnsOnceAtThreeSeconds() {
        var engine = SessionEngine(plan: plan([10, 10]), now: 0)
        #expect(engine.tick(now: 6.9).isEmpty)
        #expect(engine.tick(now: 7.0) == [.warning(step: 0)])
        #expect(engine.tick(now: 8.5).isEmpty)
        // A 3-second step gets no warning.
        var short = SessionEngine(plan: plan([3, 10]), now: 0)
        #expect(short.tick(now: 0.5).isEmpty)
    }

    @Test func pauseFreezesEverythingAndResumeContinues() {
        var engine = SessionEngine(plan: plan([20, 10]), now: 0)
        #expect(engine.togglePause(now: 12) == [.paused(byRemote: false)])
        #expect(engine.remaining(at: 500) == 8)
        #expect(engine.tick(now: 500).isEmpty)
        #expect(engine.upcomingCues(after: 500).isEmpty)
        #expect(engine.togglePause(now: 500) == [.resumed(byRemote: false)])
        #expect(engine.remaining(at: 504) == 4)
        #expect(engine.tick(now: 508) == [.advanced(from: 0, to: 1, reason: .natural, passed: 1)])
        #expect(engine.totals(now: 508).workSeconds == 20)
    }

    @Test func skippingLogsTheStepAsSkippedWithTheTimeSpent() {
        var engine = SessionEngine(plan: plan([20, 10, 30]), now: 0)
        #expect(engine.skip(now: 8) == [.advanced(from: 0, to: 1, reason: .skipped, passed: 1)])
        #expect(engine.log == [StepRecord(step: 0, outcome: .skipped, seconds: 8)])
        #expect(engine.anchor.slotIndex == 1 && engine.anchor.secondsIntoSlot == 0)
        _ = engine.tick(now: 48)
        let totals = engine.totals(now: 48)
        // The skipped exercise isn't counted as done.
        #expect(totals.completedExercises == ["E2"])
        #expect(totals.skippedSteps == 1)
        #expect(totals.workSeconds == 38)
    }

    @Test func skippingTheLastStepFinishes() {
        var engine = SessionEngine(plan: plan([20, 10, 30]), now: 0)
        _ = engine.tick(now: 31)
        #expect(engine.skip(now: 31) == [.finished(reason: .skipped)])
        #expect(engine.isFinished)
    }

    @Test func aWatchAnchorMovesTheEngineAndOlderOnesAreIgnored() {
        var engine = SessionEngine(plan: plan([20, 10, 30]), now: 0)
        let watchSkip = PlanClock.skipped(engine.plan.durations, engine.anchor, at: 5, by: .watch)
        #expect(engine.adopt(watchSkip, now: 5.4) == [.advanced(from: 0, to: 1, reason: .remote, passed: 1)])
        #expect(engine.log.first == StepRecord(step: 0, outcome: .skipped, seconds: 5))
        // The same anchor again, or an older one, does nothing.
        #expect(engine.adopt(watchSkip, now: 6).isEmpty)
        var stale = watchSkip
        stale.updatedAt = 1
        #expect(engine.adopt(stale, now: 6).isEmpty)
        // A pause from the watch.
        let watchPause = PlanClock.paused(engine.plan.durations, engine.anchor, at: 7, by: .watch)
        #expect(engine.adopt(watchPause, now: 7.2) == [.paused(byRemote: true)])
        #expect(engine.isPaused)
        // An anchor for another plan is ignored.
        var other = watchPause
        other.planID = "Q"; other.updatedAt = 99
        #expect(engine.adopt(other, now: 8).isEmpty)
    }

    @Test func aWatchSkipPastTheEndFinishes() {
        var engine = SessionEngine(plan: plan([20, 10, 30]), now: 0)
        _ = engine.tick(now: 35)
        let skip = PlanClock.skipped(engine.plan.durations, engine.anchor, at: 35, by: .watch)
        #expect(engine.adopt(skip, now: 35) == [.finished(reason: .remote)])
    }

    @Test func joiningMidSessionStartsAtTheRightStep() {
        let p = plan([20, 10, 30])
        let anchor = PlanClock.startAnchor(planID: p.id, now: 0, source: .phone)
        let engine = SessionEngine(plan: p, anchor: anchor, now: 25)
        #expect(engine.current == 1)
        #expect(engine.remaining(at: 25) == 5)
    }

    @Test func cuesListWarningsAndStepStartsInOrder() {
        let engine = SessionEngine(plan: plan([20, 10, 30]), now: 0)
        let cues = engine.upcomingCues(after: 5)
        #expect(cues == [
            SessionCue(date: 17, kind: .warning(step: 0)),
            SessionCue(date: 20, kind: .begin(step: 1)),
            SessionCue(date: 27, kind: .warning(step: 1)),
            SessionCue(date: 30, kind: .begin(step: 2)),
            SessionCue(date: 57, kind: .warning(step: 2)),
            SessionCue(date: 60, kind: .finish),
        ])
        #expect(engine.upcomingCues(after: 5, limit: 2).count == 2)
        #expect(engine.currentStepEndDate(now: 5) == 20)
    }

    @Test func endingEarlyLogsTheCurrentStepAsSkipped() {
        var engine = SessionEngine(plan: plan([20, 10, 30]), now: 0)
        engine.end(now: 25)
        #expect(engine.isFinished)
        #expect(engine.log.map(\.outcome) == [.completed, .skipped])
        #expect(engine.totals(now: 25).totalSeconds == 25)
    }

    @Test func aStoppedSessionReportsTimeSpentAndOnlyTheExercisesCompleted() {
        // Work E0 (0-20), rest, E2 (30-50), rest (50-60), E4 (60-80), rest, E6.
        let p = plan([20, 10, 20, 10, 20, 10, 20])
        var late = SessionEngine(plan: p, now: 0)
        late.end(now: 55)                       // 5 s into the second rest
        let a = late.totals(now: 55)
        #expect(a.completedExercises == ["E0", "E2"])
        #expect(a.workSeconds == 40 && a.restSeconds == 15 && a.totalSeconds == 55)
        #expect(a.skippedSteps == 0)            // a rest that was cut off isn't a skipped exercise

        // Stopped 10 s into E2: E2 was started, not completed, so it isn't listed or counted done.
        var mid = SessionEngine(plan: p, now: 0)
        mid.end(now: 40)
        let b = mid.totals(now: 40)
        #expect(b.completedExercises == ["E0"])
        #expect(b.workSeconds == 30 && b.skippedSteps == 1)

        // Skipped exercises don't count as done either.
        var skipper = SessionEngine(plan: p, now: 0)
        _ = skipper.skip(now: 5)                // E0 skipped
        skipper.end(now: 30)
        #expect(skipper.totals(now: 30).completedExercises.isEmpty)
    }

    @Test func progressRunsFromZeroToOne() {
        var engine = SessionEngine(plan: plan([20, 20]), now: 0)
        #expect(engine.overallProgress(at: 0) == 0)
        #expect(engine.overallProgress(at: 10) == 0.25)
        #expect(engine.stepProgress(at: 10) == 0.5)
        _ = engine.tick(now: 60)
        #expect(engine.overallProgress(at: 60) == 1)
    }
}

// MARK: - Labels

struct PresentationTests {

    @Test func theNextExerciseIsPreviewedForTheLastTenSecondsIncludingRest() {
        func previews(_ p: SessionPlan, at now: TimeInterval) -> Bool {
            var e = SessionEngine(plan: p, anchor: PlanClock.startAnchor(planID: p.id, now: 0, source: .phone), now: 0)
            _ = e.tick(now: now)
            return SessionPresentation(engine: e, now: now).previewsNext
        }
        // 30s work, 5s rest: starts 5s before the rest and runs through it.
        let short = plan([30, 5, 30])
        #expect(!previews(short, at: 24))
        #expect(previews(short, at: 25))
        #expect(previews(short, at: 32))
        #expect(!previews(short, at: 36))
        #expect(!previews(short, at: 60))          // nothing follows the last exercise
        // A 20s rest: only its last 10s.
        let long = plan([30, 20, 30])
        #expect(!previews(long, at: 29))
        #expect(!previews(long, at: 39))
        #expect(previews(long, at: 40))
        // Not for the other side of the same exercise.
        let sided = PlanCompiler.compile(routine: [SavedRoutineExercise(name: "L", duration: 30, singleSided: true)],
                                         title: "W", activityTypeRaw: nil)
        #expect(!previews(sided, at: 25))
    }

    @Test func phoneAndWatchReadTheSameLabels() {
        let slots = [
            DraftSlot(id: 0, exercise: ex("Arm Circles"), phase: .warmUp, baseDuration: 30),
            DraftSlot(id: 1, exercise: ex("Lunges", sided: true), side: .left, baseDuration: 30, roundLabel: "Round 1 of 2"),
            DraftSlot(id: 2, exercise: ex("Lunges", sided: true), side: .right, baseDuration: 30, roundLabel: "Round 1 of 2"),
            DraftSlot(id: 3, exercise: .rest(), baseDuration: 15, roundLabel: "Round 1 of 2"),
            DraftSlot(id: 4, exercise: ex("Squats"), baseDuration: 30),
        ]
        let p = PlanCompiler.compile(draft: WorkoutDraft(slots: slots, style: .standard), title: "W", activityTypeRaw: nil)
        let engine = SessionEngine(plan: p, anchor: PlanClock.startAnchor(planID: p.id, now: 0, source: .phone), now: 0)
        let warm = SessionPresentation(engine: engine, now: 0)
        #expect(warm.phaseLabel == "Warm-Up")
        #expect(warm.progressLine == "Exercise 1 of 3")
        #expect(warm.upNext == "Lunges (Left)")

        var e = engine
        _ = e.tick(now: 35)
        let left = SessionPresentation(engine: e, now: 35)
        #expect(left.title == "Lunges" && left.sideLabel == "Left Side")
        #expect(left.roundLabel == "Round 1 of 2")
        #expect(left.progressLine == "Exercise 2 of 3")
        #expect(left.upNext == "Lunges (Right)")
        #expect(left.remaining == 25)

        _ = e.tick(now: 95)
        let rest = SessionPresentation(engine: e, now: 95)
        #expect(rest.isRestLike)
        #expect(rest.progressLine == "Exercise 3 of 3")
        #expect(rest.upNext == "Squats")
        #expect(rest.videoStep == 4)      // the upcoming exercise's video during a rest

        // The Watch rebuilds an engine from the same sync and gets the same labels.
        let watch = SessionEngine(plan: p, anchor: e.anchor, now: 95)
        #expect(SessionPresentation(engine: watch, now: 95) == rest)
    }

    @Test func formatting() {
        #expect(SessionFormat.clock(75) == "1:15")
        #expect(SessionFormat.clock(9) == "0:09")
        #expect(SessionFormat.duration(600) == "10 min")
        #expect(SessionFormat.duration(615) == "10m 15s")
    }
}

// MARK: - Clock (kept from 2.x)

struct PlanClockCoreTests {
    @Test func newerAnchorWinsAndTiesGoToThePhone() {
        let a = ClockAnchor(planID: "A", slotIndex: 0, secondsIntoSlot: 0, anchorDate: 0, isRunning: true, updatedAt: 10, source: .watch)
        var b = a
        b.updatedAt = 11
        #expect(b.supersedes(a) && !a.supersedes(b))
        var tie = a
        tie.source = .phone
        #expect(tie.supersedes(a) && !a.supersedes(tie))
    }

    @Test func positionSurvivesAnOutOfRangeAnchor() {
        let anchor = PlanClock.anchor(planID: "A", slotIndex: 9, secondsIntoSlot: 0, isRunning: true, now: 0, source: .phone)
        #expect(PlanClock.position(durations: [10, 10], anchor: anchor, at: 5).isFinished)
    }

    @Test func aPlanIsAdoptedOnlyIfNewOrNewer() {
        let older = plan([10])
        var newer = older
        newer.id = "Q"; newer.createdAt = 5
        #expect(PlanClock.shouldAdopt(older, over: nil))
        #expect(!PlanClock.shouldAdopt(older, over: older))
        #expect(PlanClock.shouldAdopt(newer, over: older))
        #expect(!PlanClock.shouldAdopt(older, over: newer))
    }
}

// MARK: - History

struct HistoryTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        c.firstWeekday = 1
        return c
    }

    private func entry(daysAgo: Int, from now: Date, title: String = "W", seconds: Int = 600,
                       exercises: [String] = ["Squats"], hr: Double? = nil) -> WorkoutHistoryEntry {
        WorkoutHistoryEntry(date: now.addingTimeInterval(-Double(daysAgo) * 86_400), title: title, kind: .routine,
                            workSeconds: seconds, restSeconds: 0, exercises: exercises, averageHeartRate: hr)
    }

    // Wednesday, Nov 25 2026, noon Central.
    private let now = Date(timeIntervalSince1970: 1_795_629_600)

    @Test func streakCountsConsecutiveWeeksAndForgivesAnEmptyCurrentWeek() {
        let entries = [entry(daysAgo: 0, from: now), entry(daysAgo: 7, from: now), entry(daysAgo: 14, from: now),
                       entry(daysAgo: 28, from: now)]
        #expect(WorkoutHistory.weekStreak(entries, now: now, calendar: calendar) == 3)
        let lastWeekOnly = [entry(daysAgo: 7, from: now), entry(daysAgo: 14, from: now)]
        #expect(WorkoutHistory.weekStreak(lastWeekOnly, now: now, calendar: calendar) == 2)
        #expect(WorkoutHistory.weekStreak([entry(daysAgo: 21, from: now)], now: now, calendar: calendar) == 0)
    }

    @Test func thisWeekAndLastTime() {
        let entries = [entry(daysAgo: 0, from: now, seconds: 900), entry(daysAgo: 1, from: now, seconds: 300, exercises: ["Plank"]),
                       entry(daysAgo: 9, from: now, exercises: ["Plank"])]
        #expect(WorkoutHistory.thisWeek(entries, now: now, calendar: calendar) == WeekSummary(workouts: 2, minutes: 20))
        #expect(WorkoutHistory.lastTime(of: "Plank", in: entries, before: now) == entries[1].date)
        #expect(WorkoutHistory.lastTime(of: "Burpees", in: entries, before: now) == nil)
    }

    @Test func comparisonUsesThePreviousSessionWithTheSameTitle() throws {
        let old = entry(daysAgo: 3, from: now, title: "Core", seconds: 500, exercises: ["A"], hr: 120)
        let unrelated = entry(daysAgo: 1, from: now, title: "Legs")
        let current = entry(daysAgo: 0, from: now, title: "Core", seconds: 600, exercises: ["A", "B"], hr: 131)
        let c = try #require(WorkoutHistory.comparison(for: current, in: [old, unrelated, current]))
        #expect(c.durationDelta == 100 && c.exerciseDelta == 1 && c.averageHeartRateDelta == 11)
    }

    @Test func stoppedEarlyRoundTripsAndOlderEntriesStillLoad() throws {
        var stopped = entry(daysAgo: 0, from: now)
        stopped.stoppedEarly = true
        let finished = entry(daysAgo: 1, from: now)
        #expect(finished.stoppedEarly == nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("h.json")
        try WorkoutHistory.save([stopped, finished], to: url)
        let loaded = WorkoutHistory.load(from: url)
        #expect(loaded.map(\.stoppedEarly) == [true, nil])
        // A stopped session counts toward the week like any other.
        #expect(WorkoutHistory.thisWeek(loaded, now: now, calendar: calendar).workouts == 2)
        #expect(WorkoutHistory.weekStreak(loaded, now: now, calendar: calendar) == 1)
    }

    @Test func historyIsCappedAndRoundTripsThroughAFile() throws {
        var entries: [WorkoutHistoryEntry] = []
        for i in 0..<(WorkoutHistory.cap + 5) { entries = WorkoutHistory.adding(entry(daysAgo: i, from: now), to: entries) }
        #expect(entries.count == WorkoutHistory.cap)
        #expect(entries.first!.date > entries.last!.date)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("h.json")
        try WorkoutHistory.save(Array(entries.prefix(3)), to: url)
        #expect(WorkoutHistory.load(from: url).map(\.title) == ["W", "W", "W"])
    }
}
