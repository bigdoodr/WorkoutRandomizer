//  SessionEngine.swift
//  Bodyweight WorkoutRandomizer
//
//  A running session as a pure value: a plan, a clock anchor, the step the player is showing, and
//  a log of what actually happened. Every call takes `now`, so the iPhone, the Mac, the Apple Watch
//  and the tests all drive the same code with their own clocks.
//
//  It replaces three copies of player logic (the main player's inline clock, `PlanPlayerClock`
//  under the saved-routine and stretch players, and the Watch's own plan handling). What it fixes:
//   • Catching up after the phone was locked reports *one* step change, however many steps the
//     clock passed, so the player plays one cue instead of a burst.
//   • A skipped step is logged as skipped with the seconds actually spent; the recap counts only
//     exercises that were done. All three players used to count a skip as completed.
//   • `upcomingCues` lists the next step changes and countdown warnings as dates, so the iPhone can
//     schedule notifications before it's locked and the Watch can cue on its own.

import Foundation

nonisolated enum AdvanceReason: String, Codable, Sendable {
    /// The step ran out of time.
    case natural
    /// Skip, on this device.
    case skipped
    /// A newer anchor from the other device (its skip, pause or catch-up).
    case remote
}

nonisolated enum SessionEvent: Equatable, Sendable {
    /// The current step changed. `passed` counts the steps left behind (1 normally; more after a
    /// long stall or a remote jump).
    case advanced(from: Int, to: Int, reason: AdvanceReason, passed: Int)
    /// About three seconds are left in the step.
    case warning(step: Int)
    case paused(byRemote: Bool)
    case resumed(byRemote: Bool)
    /// The plan has run out of steps.
    case finished(reason: AdvanceReason)
}

nonisolated enum StepOutcome: String, Codable, Sendable {
    case completed
    case skipped
}

nonisolated struct StepRecord: Codable, Equatable, Sendable {
    var step: Int
    var outcome: StepOutcome
    /// Seconds the clock actually ran in this step.
    var seconds: Double
}

/// A countdown cue at a known time, for notifications and the Watch.
nonisolated struct SessionCue: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Three seconds left in `step`.
        case warning(step: Int)
        /// `step` begins.
        case begin(step: Int)
        case finish
    }
    var date: TimeInterval
    var kind: Kind
}

nonisolated struct SessionTotals: Equatable, Sendable {
    var workSeconds: Int
    var restSeconds: Int
    var totalSeconds: Int { workSeconds + restSeconds }
    /// Exercises with at least one completed step, in order (both sides count once).
    var completedExercises: [String]
    /// Work steps skipped before they finished.
    var skippedSteps: Int
}

nonisolated struct SessionEngine: Equatable, Sendable {
    static let warningSeconds = 3

    private(set) var plan: SessionPlan
    private(set) var anchor: ClockAnchor
    /// The step the player has been told about. Equals the step count when finished.
    private(set) var current: Int
    private(set) var log: [StepRecord] = []
    private(set) var isFinished = false
    private var warnedStep: Int?

    /// Starts `plan` at step 0, running from `now`.
    init(plan: SessionPlan, now: TimeInterval, source: ClockAnchor.Source = .phone) {
        self.plan = plan
        self.anchor = PlanClock.startAnchor(planID: plan.id, now: now, source: source)
        self.current = 0
        self.isFinished = plan.steps.isEmpty
    }

    /// Joins a session already under way (the Watch, from a `SessionSync`).
    init(plan: SessionPlan, anchor: ClockAnchor, now: TimeInterval) {
        self.plan = plan
        self.anchor = anchor
        let position = PlanClock.position(plan: plan, anchor: anchor, at: now)
        self.current = position.slotIndex
        self.isFinished = position.isFinished
    }

    var isPaused: Bool { !anchor.isRunning }
    var currentStep: SessionStep? { plan.steps.indices.contains(current) ? plan.steps[current] : nil }

    func position(at now: TimeInterval) -> PlanPosition {
        PlanClock.position(plan: plan, anchor: anchor, at: now)
    }

    /// Whole seconds left in the current step.
    func remaining(at now: TimeInterval) -> Int {
        guard !isFinished else { return 0 }
        let p = position(at: now)
        return p.slotIndex == current ? p.remaining : 0
    }

    /// Fraction of the current step that has gone, 0…1.
    func stepProgress(at now: TimeInterval) -> Double {
        guard let step = currentStep, step.duration > 0 else { return 0 }
        let p = position(at: now)
        guard p.slotIndex == current else { return 1 }
        return min(1, max(0, p.secondsIntoSlot / Double(step.duration)))
    }

    /// Fraction of the whole plan that has gone, 0…1.
    func overallProgress(at now: TimeInterval) -> Double {
        let total = plan.totalSeconds
        guard total > 0 else { return 0 }
        if isFinished { return 1 }
        let p = position(at: now)
        let done = Double(plan.offset(ofStep: p.slotIndex)) + p.secondsIntoSlot
        return min(1, max(0, done / Double(total)))
    }

    // MARK: Ticking

    /// Brings the engine in line with the clock. Call it on every timer tick.
    mutating func tick(now: TimeInterval) -> [SessionEvent] {
        guard !isFinished else { return [] }
        var events: [SessionEvent] = []
        let p = position(at: now)
        if p.slotIndex > current {
            let from = current
            for step in current..<min(p.slotIndex, plan.steps.count) {
                log.append(StepRecord(step: step, outcome: .completed, seconds: Double(plan.steps[step].duration)))
            }
            current = p.slotIndex
            if p.isFinished {
                isFinished = true
                events.append(.finished(reason: .natural))
                return events
            }
            events.append(.advanced(from: from, to: current, reason: .natural, passed: current - from))
        }
        if let warning = warningIfDue(position: p) { events.append(warning) }
        return events
    }

    private mutating func warningIfDue(position p: PlanPosition) -> SessionEvent? {
        guard p.isRunning, !p.isFinished, p.slotIndex == current, warnedStep != current,
              let step = currentStep, step.duration > Self.warningSeconds,
              p.remaining <= Self.warningSeconds, p.remaining > 0 else { return nil }
        warnedStep = current
        return .warning(step: current)
    }

    // MARK: Actions

    /// Pause or resume on this device. Send `anchor` to the other device afterwards.
    mutating func togglePause(now: TimeInterval, by source: ClockAnchor.Source = .phone) -> [SessionEvent] {
        guard !isFinished else { return [] }
        // Anything that ended before the tap is settled first.
        var events = tick(now: now)
        guard !isFinished else { return events }
        if anchor.isRunning {
            anchor = PlanClock.paused(plan.durations, anchor, at: now, by: source)
            events.append(.paused(byRemote: false))
        } else {
            anchor = PlanClock.resumed(plan.durations, anchor, at: now, by: source)
            events.append(.resumed(byRemote: false))
        }
        return events
    }

    /// Skip to the start of the next step (or finish, from the last). Send `anchor` afterwards.
    mutating func skip(now: TimeInterval, by source: ClockAnchor.Source = .phone) -> [SessionEvent] {
        guard !isFinished else { return [] }
        var events = tick(now: now)
        guard !isFinished else { return events }
        let next = PlanClock.skipped(plan.durations, anchor, at: now, by: source)
        events += move(to: next, reason: .skipped)
        return events
    }

    /// An anchor from the other device. Ignored unless it's for this plan and newer.
    mutating func adopt(_ incoming: ClockAnchor, now: TimeInterval) -> [SessionEvent] {
        guard !isFinished, incoming.planID == plan.id, incoming.supersedes(anchor) else { return [] }
        let wasPaused = isPaused
        var events = move(to: incoming, reason: .remote)
        if !isFinished {
            if wasPaused && incoming.isRunning { events.append(.resumed(byRemote: true)) }
            if !wasPaused && !incoming.isRunning { events.append(.paused(byRemote: true)) }
            if let warning = warningIfDue(position: position(at: now)) { events.append(warning) }
        }
        return events
    }

    /// Replaces the anchor, logging every step between where the old anchor stood at the moment the
    /// new one was made and where the new one starts.
    private mutating func move(to newAnchor: ClockAnchor, reason: AdvanceReason) -> [SessionEvent] {
        let old = PlanClock.position(plan: plan, anchor: anchor, at: newAnchor.anchorDate)
        anchor = newAnchor
        let target = min(newAnchor.slotIndex, plan.steps.count)
        guard target > current else { return [] }

        let from = current
        for step in current..<target {
            if step < old.slotIndex {
                // Ran out before the jump.
                log.append(StepRecord(step: step, outcome: .completed, seconds: Double(plan.steps[step].duration)))
            } else if step == old.slotIndex {
                log.append(StepRecord(step: step, outcome: .skipped, seconds: old.secondsIntoSlot))
            } else {
                log.append(StepRecord(step: step, outcome: .skipped, seconds: 0))
            }
        }
        current = target
        if current >= plan.steps.count {
            isFinished = true
            return [.finished(reason: reason)]
        }
        return [.advanced(from: from, to: current, reason: reason, passed: current - from)]
    }

    /// Ends the session where it stands (Stop, or the other device ended it). The current step is
    /// logged as skipped with the time spent in it.
    mutating func end(now: TimeInterval) {
        guard !isFinished else { return }
        _ = tick(now: now)
        guard !isFinished else { return }
        let p = position(at: now)
        if plan.steps.indices.contains(current) {
            log.append(StepRecord(step: current, outcome: .skipped, seconds: p.slotIndex == current ? p.secondsIntoSlot : 0))
        }
        current = plan.steps.count
        isFinished = true
    }

    // MARK: Cues

    /// The next `limit` cues from `now`, assuming nobody touches the controls. Empty while paused.
    func upcomingCues(after now: TimeInterval, limit: Int = 24) -> [SessionCue] {
        guard !isFinished, anchor.isRunning, limit > 0 else { return [] }
        let p = position(at: now)
        guard !p.isFinished else { return [] }
        var cues: [SessionCue] = []
        var stepEnd = now + (Double(plan.steps[p.slotIndex].duration) - p.secondsIntoSlot)
        var index = p.slotIndex
        while index < plan.steps.count && cues.count < limit {
            let step = plan.steps[index]
            let warningAt = stepEnd - Double(Self.warningSeconds)
            if step.duration > Self.warningSeconds, warningAt > now {
                cues.append(SessionCue(date: warningAt, kind: .warning(step: index)))
                if cues.count >= limit { break }
            }
            if index + 1 < plan.steps.count {
                cues.append(SessionCue(date: stepEnd, kind: .begin(step: index + 1)))
                stepEnd += Double(plan.steps[index + 1].duration)
            } else {
                cues.append(SessionCue(date: stepEnd, kind: .finish))
            }
            index += 1
        }
        return Array(cues.prefix(limit))
    }

    /// When the current step ends (nil while paused or finished) — for a Live Activity countdown.
    func currentStepEndDate(now: TimeInterval) -> TimeInterval? {
        guard !isFinished, anchor.isRunning else { return nil }
        let p = position(at: now)
        guard !p.isFinished, plan.steps.indices.contains(p.slotIndex) else { return nil }
        return now + Double(plan.steps[p.slotIndex].duration) - p.secondsIntoSlot
    }

    // MARK: Totals

    /// Time spent and exercises done so far (including the step under way).
    func totals(now: TimeInterval) -> SessionTotals {
        var work = 0.0
        var rest = 0.0
        var completed = Set<Int>()
        var skipped = 0
        for record in log {
            let step = plan.steps[record.step]
            if step.isWork { work += record.seconds } else { rest += record.seconds }
            if step.isWork, let exercise = step.exerciseIndex {
                if record.outcome == .completed { completed.insert(exercise) } else { skipped += 1 }
            }
        }
        if !isFinished, let step = currentStep {
            let p = position(at: now)
            if p.slotIndex == current {
                if step.isWork { work += p.secondsIntoSlot } else { rest += p.secondsIntoSlot }
            }
        }
        var names: [String] = []
        var seen = Set<Int>()
        for step in plan.steps {
            guard let exercise = step.exerciseIndex, completed.contains(exercise), seen.insert(exercise).inserted else { continue }
            names.append(step.name)
        }
        return SessionTotals(workSeconds: Int(work.rounded()), restSeconds: Int(rest.rounded()),
                             completedExercises: names, skippedSteps: skipped)
    }
}
