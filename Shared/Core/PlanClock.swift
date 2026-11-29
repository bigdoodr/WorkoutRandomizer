// PlanClock.swift
// The clock anchor the iPhone and Apple Watch share, and the pure logic that turns a list of step
// durations and an anchor into "which step, how many seconds left".
//
// The iPhone sends the whole plan once plus an anchor — a reference moment and where in the plan
// it falls. Each device derives the current step from the plan, the anchor and its own clock, so
// a lost message only delays a correction; it never freezes the Watch.
//
// Both devices can change the anchor (Pause, Resume, Skip). Every anchor names the plan it belongs
// to and carries the time it was made; the newer one wins, and an anchor for another plan is
// ignored.
//
// 3.0: the 2.x `PlanSlot` / `WorkoutPlan` / `PlanSync` types are gone — `SessionPlan` and
// `SessionSync` (SessionPlan.swift) replace them. The math is unchanged; it now takes durations.

import Foundation

// MARK: - Anchor

nonisolated struct ClockAnchor: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case phone
        case watch
    }

    /// The plan this anchor belongs to.
    var planID: String
    /// The step that was current at `anchorDate`.
    var slotIndex: Int
    /// How far into that step we were at `anchorDate`.
    var secondsIntoSlot: Double
    /// The moment (seconds since 1970) this anchor describes.
    var anchorDate: TimeInterval
    /// False while paused: time stops advancing from the anchor.
    var isRunning: Bool
    /// When this anchor was made. The newer anchor wins.
    var updatedAt: TimeInterval
    /// Who made it; breaks an exact tie in the phone's favour.
    var source: Source

    /// Whether this anchor should replace `other` — same plan, and newer (a tie goes to the phone,
    /// so both devices settle on the same one).
    func supersedes(_ other: ClockAnchor) -> Bool {
        guard planID == other.planID else { return false }
        if updatedAt != other.updatedAt { return updatedAt > other.updatedAt }
        return source == .phone && other.source == .watch
    }
}

// MARK: - Position

nonisolated struct PlanPosition: Equatable, Sendable {
    /// Index of the current step. Equals the step count once the plan is finished.
    var slotIndex: Int
    var secondsIntoSlot: Double
    /// Whole seconds left in the step (rounded up, so a fresh 20 s step reads 20).
    var remaining: Int
    var isRunning: Bool
    /// The plan has run out of steps.
    var isFinished: Bool
}

nonisolated enum PlanClock {

    /// Where the plan stands at `now`.
    static func position(durations: [Int], anchor: ClockAnchor, at now: TimeInterval) -> PlanPosition {
        let count = durations.count
        var index = min(max(anchor.slotIndex, 0), count)
        guard index < count else {
            return PlanPosition(slotIndex: count, secondsIntoSlot: 0, remaining: 0, isRunning: anchor.isRunning, isFinished: true)
        }

        var elapsed = max(0, anchor.secondsIntoSlot)
        if anchor.isRunning { elapsed += max(0, now - anchor.anchorDate) }

        while index < count, elapsed >= Double(max(0, durations[index])) {
            elapsed -= Double(max(0, durations[index]))
            index += 1
        }
        guard index < count else {
            return PlanPosition(slotIndex: count, secondsIntoSlot: 0, remaining: 0, isRunning: anchor.isRunning, isFinished: true)
        }
        let remaining = max(0, Int((Double(durations[index]) - elapsed).rounded(.up)))
        return PlanPosition(slotIndex: index, secondsIntoSlot: elapsed, remaining: remaining, isRunning: anchor.isRunning, isFinished: false)
    }

    /// The anchor for a plan that starts running at step 0.
    static func startAnchor(planID: String, now: TimeInterval, source: ClockAnchor.Source) -> ClockAnchor {
        ClockAnchor(planID: planID, slotIndex: 0, secondsIntoSlot: 0, anchorDate: now, isRunning: true, updatedAt: now, source: source)
    }

    /// An anchor placed at an explicit step and offset.
    static func anchor(planID: String, slotIndex: Int, secondsIntoSlot: Double, isRunning: Bool,
                       now: TimeInterval, source: ClockAnchor.Source) -> ClockAnchor {
        ClockAnchor(planID: planID, slotIndex: slotIndex, secondsIntoSlot: secondsIntoSlot, anchorDate: now,
                    isRunning: isRunning, updatedAt: now, source: source)
    }

    /// Freezes the plan where it is at `now`.
    static func paused(_ durations: [Int], _ anchor: ClockAnchor, at now: TimeInterval, by source: ClockAnchor.Source) -> ClockAnchor {
        let p = position(durations: durations, anchor: anchor, at: now)
        return ClockAnchor(planID: anchor.planID, slotIndex: p.slotIndex, secondsIntoSlot: p.secondsIntoSlot,
                           anchorDate: now, isRunning: false, updatedAt: now, source: source)
    }

    /// Lets a paused plan run again from where it stopped.
    static func resumed(_ durations: [Int], _ anchor: ClockAnchor, at now: TimeInterval, by source: ClockAnchor.Source) -> ClockAnchor {
        let p = position(durations: durations, anchor: anchor, at: now)
        return ClockAnchor(planID: anchor.planID, slotIndex: p.slotIndex, secondsIntoSlot: p.secondsIntoSlot,
                           anchorDate: now, isRunning: true, updatedAt: now, source: source)
    }

    /// Jumps to the start of the next step, keeping the running/paused state. Skipping the last
    /// step lands on the end of the plan.
    static func skipped(_ durations: [Int], _ anchor: ClockAnchor, at now: TimeInterval, by source: ClockAnchor.Source) -> ClockAnchor {
        let p = position(durations: durations, anchor: anchor, at: now)
        return ClockAnchor(planID: anchor.planID, slotIndex: min(p.slotIndex + 1, durations.count), secondsIntoSlot: 0,
                           anchorDate: now, isRunning: anchor.isRunning, updatedAt: now, source: source)
    }

    /// Whether an incoming plan should replace the one a device holds: any plan if it has none,
    /// otherwise only a newer one. The same plan arriving again changes nothing.
    static func shouldAdopt(_ incoming: SessionPlan, over current: SessionPlan?) -> Bool {
        guard let current else { return true }
        guard incoming.id != current.id else { return false }
        return incoming.createdAt >= current.createdAt
    }
}
