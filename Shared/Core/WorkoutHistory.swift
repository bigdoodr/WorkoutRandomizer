//  WorkoutHistory.swift
//  Bodyweight WorkoutRandomizer
//
//  On-device workout history (new in 3.0): one entry per finished session, plus the pure
//  arithmetic for the weekly streak, this week's totals, "last time" lines and the recap's
//  comparison with the previous session of the same kind. Stored as JSON in Application Support,
//  capped at `WorkoutHistory.cap` entries.

import Foundation

nonisolated struct WorkoutHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date: Date
    var title: String
    var kind: SessionKind
    var workSeconds: Int
    var restSeconds: Int
    /// Exercises completed, in order (both sides count once).
    var exercises: [String]
    var skippedSteps: Int = 0
    var averageHeartRate: Double? = nil
    var peakHeartRate: Double? = nil
    var activeCalories: Double? = nil
    /// The Intention's raw value, for generated workouts.
    var intention: String? = nil
    /// True when the session was stopped before the end. Optional so history files written before
    /// this existed still decode; nil means it ran to the end.
    var stoppedEarly: Bool? = nil

    var totalSeconds: Int { workSeconds + restSeconds }
}

nonisolated struct WeekSummary: Equatable, Sendable {
    var workouts: Int
    var minutes: Int
}

nonisolated struct SessionComparison: Equatable, Sendable {
    /// Seconds longer (positive) or shorter than the previous comparable session.
    var durationDelta: Int
    /// Exercises more or fewer.
    var exerciseDelta: Int
    /// BPM higher or lower, when both sessions had heart rate.
    var averageHeartRateDelta: Double?
    var previousDate: Date
}

nonisolated enum WorkoutHistory {
    static let cap = 500

    /// Newest first, capped.
    static func adding(_ entry: WorkoutHistoryEntry, to entries: [WorkoutHistoryEntry]) -> [WorkoutHistoryEntry] {
        Array(([entry] + entries).sorted { $0.date > $1.date }.prefix(cap))
    }

    /// Consecutive weeks, ending this week, with at least one workout. A week with nothing in it
    /// yet doesn't break the streak until it's over — so on a Monday the streak still counts last
    /// week's run.
    static func weekStreak(_ entries: [WorkoutHistoryEntry], now: Date, calendar: Calendar) -> Int {
        let weeks = Set(entries.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start })
        guard var week = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        if !weeks.contains(week) {
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { return 0 }
            week = previous
        }
        var streak = 0
        while weeks.contains(week) {
            streak += 1
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { break }
            week = previous
        }
        return streak
    }

    static func thisWeek(_ entries: [WorkoutHistoryEntry], now: Date, calendar: Calendar) -> WeekSummary {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return WeekSummary(workouts: 0, minutes: 0) }
        let inWeek = entries.filter { week.contains($0.date) }
        return WeekSummary(workouts: inWeek.count, minutes: inWeek.reduce(0) { $0 + $1.totalSeconds } / 60)
    }

    /// The most recent session before `date` that included `exercise`.
    static func lastTime(of exercise: String, in entries: [WorkoutHistoryEntry], before date: Date) -> Date? {
        entries.filter { $0.date < date && $0.exercises.contains(exercise) }.map(\.date).max()
    }

    /// The previous session with the same title (or, for generated workouts, the same Intention),
    /// compared with `entry`.
    static func comparison(for entry: WorkoutHistoryEntry, in entries: [WorkoutHistoryEntry]) -> SessionComparison? {
        let previous = entries
            .filter { $0.id != entry.id && $0.date < entry.date && $0.kind == entry.kind }
            .filter { candidate in
                entry.kind == .generated
                    ? candidate.intention == entry.intention
                    : candidate.title == entry.title
            }
            .max { $0.date < $1.date }
        guard let previous else { return nil }
        var hrDelta: Double?
        if let now = entry.averageHeartRate, let before = previous.averageHeartRate, now > 0, before > 0 {
            hrDelta = now - before
        }
        return SessionComparison(durationDelta: entry.totalSeconds - previous.totalSeconds,
                                 exerciseDelta: entry.exercises.count - previous.exercises.count,
                                 averageHeartRateDelta: hrDelta,
                                 previousDate: previous.date)
    }

    // MARK: File

    static func load(from url: URL) -> [WorkoutHistoryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([WorkoutHistoryEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [WorkoutHistoryEntry], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(entries).write(to: url, options: .atomic)
    }
}
