//  WatchScreenshotMode.swift
//  WorkoutRandomizer Watch App
//
//  App Store captures for the Apple Watch (3.0). DEBUG builds only, and only when launched with
//  `-screenshotMode -screenshotScene <watchWorkout | watchRest | watchDone>`. It sets the state the
//  Watch screens read, directly, so a capture doesn't depend on a paired iPhone simulator, HealthKit
//  or a live session. A normal launch never reaches any of this.

#if DEBUG && os(watchOS)
import Foundation

@MainActor
enum WatchScreenshotMode {
    nonisolated static let isActive: Bool = CommandLine.arguments.contains("-screenshotMode")

    nonisolated static let scene: String? = {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "-screenshotScene"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }()

    /// The same moments the iPhone scenes show: Squat Jumps with 18 seconds left (exercise 2 of 5),
    /// the rest before Mountain Climbers, and the finished workout.
    static func apply() {
        let connectivity = WorkoutConnectivityManager.shared
        let session = WorkoutSessionManager.shared

        switch scene {
        case "watchRest":
            connectivity.workoutState = WorkoutState(
                currentExerciseName: "Rest", currentIndex: 2, totalExercises: 5, timeRemaining: 10,
                isRest: true, nextExerciseName: "Mountain Climbers", isPlaying: true, isPaused: false)
            showLiveStats(on: session)
        case "watchDone":
            connectivity.completedSummary = WatchCompletedSummary(
                count: 9, totalSeconds: 340, label: "Cardio & Core Workout",
                peakHeartRate: 168, activeCalories: 186,
                hrZoneDurations: [("Zone 1", 55), ("Zone 2", 190), ("Zone 3", 420), ("Zone 4", 160), ("Zone 5", 35)])
        default:
            connectivity.workoutState = WorkoutState(
                currentExerciseName: "Squat Jumps", currentIndex: 1, totalExercises: 5, timeRemaining: 18,
                isRest: false, nextExerciseName: "Mountain Climbers", isPlaying: true, isPaused: false)
            showLiveStats(on: session)
        }
        // Tell the capture script the screen is set. (The delay lets the first frame draw.)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            print("WORKOUTRANDOMIZER_READY=1")
            fflush(stdout)
        }
    }

    /// 142 bpm in zone 3 with 186 active calories.
    private static func showLiveStats(on session: WorkoutSessionManager) {
        session.isWorkoutActive = true
        session.heartRate = 142
        session.activeCalories = 186
        session.peakHeartRate = 168
        session.currentZoneIndex = 2
    }
}
#endif
