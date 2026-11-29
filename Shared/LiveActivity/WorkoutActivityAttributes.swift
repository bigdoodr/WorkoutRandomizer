//  WorkoutActivityAttributes.swift
//  Bodyweight WorkoutRandomizer
//
//  What the Live Activity / Dynamic Island shows during a session (3.0). Lives in Shared so the
//  app (which starts and updates the activity) and the widget extension (which draws it) compile
//  the same definition. iOS only; the Watch target compiles Shared too, hence the guard.

#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import Foundation

struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Push-Ups", "Rest", "Get Ready".
        var title: String
        /// "Left Side" / "Right Side".
        var side: String?
        var isRest: Bool
        /// When the current step ends; drives the system countdown. Nil while paused.
        var stepEnd: Date?
        /// Seconds left, shown frozen while paused.
        var pausedRemaining: Int?
        var exerciseNumber: Int
        var exerciseCount: Int
        var upNext: String?
    }

    /// The session's title ("Core & Legs Workout", "Morning Stretches").
    var sessionTitle: String
    /// "figure.mixed.cardio" or "figure.flexibility".
    var symbol: String
}
#endif
