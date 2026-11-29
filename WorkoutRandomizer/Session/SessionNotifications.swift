//  SessionNotifications.swift
//  Bodyweight WorkoutRandomizer
//
//  Lock-screen cues (3.0). While the app is in the background the session's timer can't run, so
//  just before it goes there the controller schedules a local notification for each upcoming step
//  change and the finish, straight from `SessionEngine.upcomingCues`. Coming back cancels them and
//  the engine catches up with one step change. Before 3.0 the phone went silent when locked, and
//  so did the Watch, because its haptics came from the phone.

import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

@MainActor
enum SessionNotifications {
    private static let prefix = "session-cue-"
    /// iOS keeps at most 64 pending requests per app; leave room for anything else.
    static let limit = 40

    static func requestAuthorizationIfNeeded() async {
        #if canImport(UserNotifications) && !os(watchOS)
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        #endif
    }

    /// Replaces any pending cues with ones for this engine from `now`.
    static func schedule(for engine: SessionEngine, now: TimeInterval) {
        #if canImport(UserNotifications) && !os(watchOS)
        cancelAll()
        let center = UNUserNotificationCenter.current()
        let plan = engine.plan
        // Warnings would double the count and buzz three seconds before every change; the step
        // starts are what matter with the phone in a pocket.
        let cues = engine.upcomingCues(after: now, limit: limit * 2).filter {
            if case .warning = $0.kind { return false }
            return true
        }.prefix(limit)

        for (n, cue) in cues.enumerated() {
            let content = UNMutableNotificationContent()
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            switch cue.kind {
            case .begin(let index):
                let step = plan.steps[index]
                switch step.kind {
                case .work:
                    content.title = step.displayName
                    content.body = "\(SessionFormat.clock(step.duration))" + (step.nextName.map { " · Then: \($0)" } ?? "")
                case .rest:
                    content.title = "Rest · \(SessionFormat.clock(step.duration))"
                    content.body = step.nextName.map { "Up next: \($0)" } ?? ""
                case .getReady:
                    content.title = "Get Ready"
                    content.body = step.nextName.map { "Up next: \($0)" } ?? ""
                }
            case .finish:
                content.title = "\(plan.title) complete"
                content.body = "Open the app to see your summary."
            case .warning:
                continue
            }
            let interval = max(1, cue.date - now)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            center.add(UNNotificationRequest(identifier: "\(prefix)\(n)", content: content, trigger: trigger))
        }
        #endif
    }

    static func cancelAll() {
        #if canImport(UserNotifications) && !os(watchOS)
        let center = UNUserNotificationCenter.current()
        let ids = (0..<(limit * 2)).map { "\(prefix)\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        #endif
    }
}
