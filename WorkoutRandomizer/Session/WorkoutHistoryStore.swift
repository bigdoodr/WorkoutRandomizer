//  WorkoutHistoryStore.swift
//  Bodyweight WorkoutRandomizer
//
//  On-device workout history (3.0). Every session — generated, saved or stretch — is recorded
//  here when it runs to the end, and when it's stopped early with at least one exercise
//  completed (that row is marked "Stopped early" and holds only what was done). The
//  arithmetic (streaks, this week, comparisons) is in Shared/Core/WorkoutHistory.swift.

import Foundation
import Observation

@MainActor
@Observable
final class WorkoutHistoryStore {
    static let shared: WorkoutHistoryStore = {
        #if DEBUG
        // Screenshot mode keeps history in a scratch file, never the real one.
        if ScreenshotMode.isActive { return WorkoutHistoryStore(url: ScreenshotMode.historyURL) }
        #endif
        return WorkoutHistoryStore()
    }()

    private(set) var entries: [WorkoutHistoryEntry] = []
    private let url: URL

    init(url: URL? = nil) {
        self.url = url ?? Self.defaultURL
        entries = WorkoutHistory.load(from: self.url)
    }

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("WorkoutHistory.json")
    }

    func add(_ entry: WorkoutHistoryEntry) {
        entries = WorkoutHistory.adding(entry, to: entries)
        persist()
    }

    func delete(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    func clear() {
        entries = []
        persist()
    }

    var streakWeeks: Int { WorkoutHistory.weekStreak(entries, now: Date(), calendar: .current) }
    var thisWeek: WeekSummary { WorkoutHistory.thisWeek(entries, now: Date(), calendar: .current) }

    func lastTime(of exercise: String) -> Date? {
        WorkoutHistory.lastTime(of: exercise, in: entries, before: Date())
    }

    private func persist() {
        try? WorkoutHistory.save(entries, to: url)
    }
}

/// What the recap shows under the stats: the streak, this week, and how this session compares
/// with the last one like it.
struct RecapTrends: Equatable {
    var streakWeeks: Int
    var thisWeek: WeekSummary
    var comparison: SessionComparison?
}
