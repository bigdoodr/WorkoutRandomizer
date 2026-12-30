//  DurationAdvice.swift
//  Bodyweight WorkoutRandomizer
//
//  How long an exercise can realistically be kept up at each difficulty. Build Your Own and the
//  generated list both read it, so they warn about the same things.

import Foundation

nonisolated enum DurationAdvice {
    /// Longest sensible slot, in seconds. Levels not listed (Beginner, Medium) have no limit.
    static let maxSeconds: [String: Int] = [
        "Hard": 90,
        "Expert/Advanced": 45,
    ]

    static func isTooLong(_ seconds: Int, difficulty: String?) -> Bool {
        guard let difficulty, let limit = maxSeconds[difficulty] else { return false }
        return seconds > limit
    }
}
