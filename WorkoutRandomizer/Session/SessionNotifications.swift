//  SessionNotifications.swift
//  Bodyweight WorkoutRandomizer
//
//  Lock-screen cues, the fallback (3.0). The app normally keeps running with the phone locked (the
//  "audio" background mode) and plays its own cues, so these notifications are only a safety net
//  for when it can't, e.g. an interruption suspended it. Just before the app goes to the
//  background the controller schedules one for each upcoming step change and the finish, from
//  `SessionEngine.upcomingCues`, each a moment *after* its cue is due. A running app cancels each
//  one as it handles that step, so none is shown; a suspended app doesn't, and they fire.
//  Coming back cancels the rest and the engine catches up with one step change.

import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

@MainActor
enum SessionNotifications {
    private static let prefix = "session-cue-"
    /// iOS keeps at most 64 pending requests per app; leave room for anything else.
    static let limit = 40
    /// How long after its cue is due a notification fires, giving a running app time to cancel it.
    static let fallbackDelay: TimeInterval = 1.5
    /// What's pending, and the step each one is for (`Int.max` for the finish).
    private static var scheduled: [(id: String, step: Int)] = []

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
            let id = "\(prefix)\(n)"
            switch cue.kind {
            case .begin(let index):
                scheduled.append((id, index))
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
                scheduled.append((id, Int.max))
                content.title = "\(plan.title) complete"
                content.body = "Open the app to see your summary."
            case .warning:
                continue
            }
            let interval = max(1, cue.date - now) + fallbackDelay
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
        #endif
    }

    /// The app handled these steps itself: drop their notifications, pending or already shown.
    static func cancelCues(upTo step: Int) {
        #if canImport(UserNotifications) && !os(watchOS)
        let ids = scheduled.filter { $0.step <= step }.map(\.id)
        guard !ids.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        scheduled.removeAll { $0.step <= step }
        #endif
    }

    static func cancelAll() {
        #if canImport(UserNotifications) && !os(watchOS)
        scheduled = []
        let center = UNUserNotificationCenter.current()
        let ids = (0..<(limit * 2)).map { "\(prefix)\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        #endif
    }
}
