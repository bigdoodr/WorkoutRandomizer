// WorkoutConnectivityManager.swift
// Provides a minimal cross-platform implementation used by WorkoutRandomizer

import Combine
import Foundation

// 3.0 protocol: the iPhone sends one `sessionSync` (the whole plan and its clock anchor, see
// Shared/Core/SessionPlan.swift) when a session starts, then `anchor` on Pause / Resume / Skip, and
// `control` (stopped) or `workoutCompleted` at the end. Both are mirrored in the application
// context for a Watch that wakes up late. The Watch runs the same SessionEngine, so it needs no
// per-transition snapshots, per-second ticks or feedback messages any more — those 2.x messages are
// gone, which is why the Watch and iPhone apps must be on the same build.

public enum ControlMessage: String, Codable {
    case workoutPaused
    case workoutResumed
    case workoutStopped
}

#if os(iOS)

// MARK: - iOS-specific WorkoutConnectivityManager

import WatchConnectivity
import os

@MainActor
class WorkoutConnectivityManager: ObservableObject {
    static let shared = WorkoutConnectivityManager()

    @Published var isWatchConnected = false
    @Published var isWatchReachable = false
    @Published var watchRequestedStart = false
    @Published var watchRequestedStop = false
    @Published var heartRate: Double = 0
    @Published var activeCalories: Double = 0
    @Published var isWatchWorkoutActive = false
    /// Time-in-zone data relayed from the Watch at workout completion. Populated
    /// asynchronously after the recap sheet opens, so the view updates reactively.
    @Published var completedZoneDurations: [(name: String, seconds: TimeInterval)] = []
    /// HR zone boundary values (BPM) sent by the watch at workout start. When
    /// non-empty the live display uses these instead of the 220-age formula so
    /// both devices classify zones identically.
    @Published var watchZoneThresholds: [Double] = []
    /// The zone the Apple Watch reports for the wearer right now (zero-based), or nil when it
    /// hasn't said. The iPhone shows this in preference to anything it works out itself.
    @Published var watchZoneIndex: Int?

    /// A newer clock anchor that came from the Watch (its Pause / Resume / Skip). The active player
    /// observes this and moves itself to match; the manager has already stored it as the latest.
    @Published var incomingWatchAnchor: ClockAnchor?

    /// The session the player is running, with the latest anchor for it. Mirrored into the
    /// application context so a Watch that wakes up late still gets it.
    private(set) var latestSync: SessionSync?

    /// Whether the Apple Watch has a workout session running. This — and only this — decides
    /// whether the live overlay shows. It does NOT depend on the Watch being reachable: with the
    /// screen off the Watch app may be unreachable over WatchConnectivity while its workout session
    /// carries on, and the overlay must stay up for as long as that session does.
    var hasLiveWatchSession: Bool { isWatchWorkoutActive }

    /// The mirrored HealthKit session says the Watch workout is running (set by `WatchWorkoutMirror`).
    private var mirroredSessionActive = false
    /// The last WatchConnectivity metrics message said the Watch workout is running.
    private var wcReportsActive = false

    private func refreshWatchWorkoutActive() {
        let active = mirroredSessionActive || wcReportsActive
        if isWatchWorkoutActive != active { isWatchWorkoutActive = active }
        if !active, watchZoneIndex != nil { watchZoneIndex = nil }
    }

    /// The mirrored workout session's state changed (the authoritative, reachability-independent
    /// signal). Running or paused is "active"; stopped, ended or gone is not.
    func mirroredSessionStateChanged(active: Bool) {
        mirroredSessionActive = active
        refreshWatchWorkoutActive()
    }

    private let session: WCSession? = WCSession.isSupported() ? WCSession.default : nil

    /// The most recent completion payload for the current session. Carried inside
    /// subsequent "session ended" context updates so the watch still gets the
    /// recap even if it sleeps through the completion itself. Cleared when a new
    /// session starts sending state.
    private var pendingCompletionPayload: [String: Any]? = nil

    private init() {
        if let session = session {
            session.delegate = WatchConnectivityDelegate.shared
            session.activate()
        }
    }

    /// Marks the session as ended in the application context. Using an explicit,
    /// timestamped sentinel (instead of an empty dictionary) lets the watch ignore
    /// stale end-markers from a *previous* session that get delivered late.
    private func markSessionEndedInContext() {
        guard let session = session else { return }
        var context: [String: Any] = [
            "sessionEnded": true,
            "sentAt": Date().timeIntervalSince1970
        ]
        // Keep the completion recap available for a watch that slept through it.
        // The watch de-duplicates on the payload's completedAt timestamp.
        if let completion = pendingCompletionPayload {
            context["workoutCompleted"] = completion
        }
        do {
            try session.updateApplicationContext(context)
        } catch {
            print("Failed to mark session ended in context: \(error.localizedDescription)")
        }
    }

    func sendControlMessage(_ control: ControlMessage) {
        guard let session = session else { return }

        if control == .workoutStopped {
            wcReportsActive = false
            mirroredSessionActive = false
            refreshWatchWorkoutActive()
            watchZoneIndex = nil
            endSession()
            markSessionEndedInContext()
        }

        guard session.isReachable else { return }
        let message: [String: Any] = [
            "type": "control",
            "message": control.rawValue,
            "sentAt": Date().timeIntervalSince1970
        ]
        session.sendMessage(message, replyHandler: nil)
    }

    func sendWorkoutCompleted(count: Int, totalSeconds: Int, label: String) {
        guard let session = session else { return }
        let sentAt = Date().timeIntervalSince1970
        let payload: [String: Any] = [
            "count": count,
            "totalSeconds": totalSeconds,
            "label": label,
            "completedAt": sentAt   // stable identity for de-duplication
        ]
        pendingCompletionPayload = payload
        endSession()

        // Deliver the completion via the application context so it reaches the
        // watch even when it isn't reachable right now (e.g. wrist down during a
        // floor stretch). Otherwise the watch would only see a "session ended"
        // marker and show "No Active Workout" instead of the recap.
        do {
            try session.updateApplicationContext([
                "workoutCompleted": payload,
                "sentAt": sentAt
            ])
        } catch {
            print("Failed to send completion via context: \(error.localizedDescription)")
        }

        // Also send a live message for immediate delivery when reachable;
        // the watch de-duplicates using completedAt.
        guard session.isReachable else { return }
        let message: [String: Any] = [
            "type": "workoutCompleted",
            "count": count,
            "totalSeconds": totalSeconds,
            "label": label,
            "completedAt": sentAt,
            "sentAt": sentAt
        ]
        session.sendMessage(message, replyHandler: nil)
    }

    // MARK: - Session and clock anchor

    /// Starts a session: the whole plan plus the anchor it starts from. Sent live when the Watch
    /// is reachable and always mirrored into the application context.
    func beginSession(_ sync: SessionSync) {
        latestSync = sync
        incomingWatchAnchor = nil
        pendingCompletionPayload = nil
        completedZoneDurations = []
        // (The Watch's zone thresholds are deliberately kept: it sends them when its session
        // starts, and clearing them dropped the player back to age-based zones.)
        // A stale "Watch is active" from an earlier session must not carry into this one; the next
        // metrics message (or the mirrored session) re-establishes it.
        if wcReportsActive {
            wcReportsActive = false
            refreshWatchWorkoutActive()
        }
        mirrorSessionInContext()
        guard let session = session, session.isReachable, let data = try? JSONEncoder().encode(sync) else { return }
        session.sendMessage(["type": "sessionSync", "payload": data, "sentAt": Date().timeIntervalSince1970], replyHandler: nil) { error in
            print("Failed to send session: \(error.localizedDescription)")
        }
    }

    /// A new anchor from this phone (pause, resume, skip). Dropped if it isn't newer than the one
    /// already held for the session.
    func sendAnchor(_ anchor: ClockAnchor) {
        guard var sync = latestSync, anchor.planID == sync.plan.id, anchor.supersedes(sync.anchor) else { return }
        sync.anchor = anchor
        latestSync = sync
        mirrorSessionInContext()
        guard let session = session, session.isReachable, let data = try? JSONEncoder().encode(anchor) else { return }
        session.sendMessage(["type": "anchor", "payload": data, "sentAt": anchor.updatedAt], replyHandler: nil) { error in
            print("Failed to send anchor: \(error.localizedDescription)")
        }
    }

    /// Stopped early.
    func sendSessionStopped() {
        sendControlMessage(.workoutStopped)
    }

    /// Ran to the end.
    func sendSessionCompleted(count: Int, totalSeconds: Int, label: String) {
        sendWorkoutCompleted(count: count, totalSeconds: totalSeconds, label: label)
    }

    /// The session is over (stopped or finished): there's nothing for the Watch to follow.
    private func endSession() {
        latestSync = nil
        incomingWatchAnchor = nil
    }

    /// An anchor the Watch made. Accepted only if it belongs to the current session and is newer.
    func receiveAnchorFromWatch(_ anchor: ClockAnchor) {
        guard var sync = latestSync, anchor.planID == sync.plan.id, anchor.supersedes(sync.anchor) else { return }
        sync.anchor = anchor
        latestSync = sync
        incomingWatchAnchor = anchor
        mirrorSessionInContext()
    }

    /// Keeps the application context's copy of the session current.
    private func mirrorSessionInContext() {
        guard let session = session, let sync = latestSync, let data = try? JSONEncoder().encode(sync) else { return }
        try? session.updateApplicationContext(["sessionSync": data, "sentAt": Date().timeIntervalSince1970])
    }

    // MARK: - Watch handoff

    func sendPrepareToStart(activityTypeRaw: UInt? = nil) {
        guard let session = session else { return }
        // Always use transferUserInfo — unlike sendMessage it queues reliably and
        // triggers a WKWatchConnectivityRefreshBackgroundTask on the Watch even when
        // the Watch app isn't running, letting it post a local notification to surface itself.
        var info: [String: Any] = ["type": "prepareToStart"]
        if let activityTypeRaw { info["activityTypeRaw"] = activityTypeRaw }
        session.transferUserInfo(info)
    }

    // MARK: - Receive health metrics from Watch

    /// Live numbers from the Watch, from either route (mirrored session or WatchConnectivity).
    nonisolated func receiveHealthMetrics(_ metrics: WatchHealthMetrics) {
        Task { @MainActor in
            self.heartRate = metrics.heartRate
            self.activeCalories = metrics.activeCalories
            self.wcReportsActive = metrics.isWorkoutActive
            self.refreshWatchWorkoutActive()
            // The Watch's zone, while its session is running.
            if metrics.isWorkoutActive, let zone = metrics.zoneIndex, zone >= 0 {
                if self.watchZoneIndex != zone { self.watchZoneIndex = zone }
            } else if !metrics.isWorkoutActive, self.watchZoneIndex != nil {
                self.watchZoneIndex = nil
            }
            if let thresholds = metrics.zoneThresholds, thresholds.count == 4, thresholds != self.watchZoneThresholds {
                self.receiveZoneThresholds(thresholds)
            }
        }
    }

    nonisolated func receiveZoneData(_ zones: [(name: String, seconds: TimeInterval)]) {
        Task { @MainActor in
            self.completedZoneDurations = zones
        }
    }

    nonisolated func receiveZoneThresholds(_ thresholds: [Double]) {
        Task { @MainActor in
            self.watchZoneThresholds = thresholds
            // Persist alongside the live value so Settings can keep showing the Watch's real
            // zones after the workout ends, not just while this session is active.
            HRZoneSettings.shared.updateWatchZoneThresholds(thresholds)
        }
    }
}

// MARK: - WCSessionDelegate (separate class to handle nonisolated callbacks)

private class WatchConnectivityDelegate: NSObject, WCSessionDelegate {
    static let shared = WatchConnectivityDelegate()

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            WorkoutConnectivityManager.shared.isWatchConnected = (activationState == .activated)
            WorkoutConnectivityManager.shared.isWatchReachable = session.isReachable
        }
        if let error {
            print("WCSession activation failed: \(error.localizedDescription)")
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            WorkoutConnectivityManager.shared.isWatchReachable = session.isReachable
            // Diagnostic: with the Watch screen off, reachability can drop while its workout
            // session carries on. This line shows when that happens (and that the overlay,
            // which follows the session, is unaffected).
            Logger(subsystem: "rocks.scruggsfam.productions.WorkoutRandomizer", category: "Link")
                .notice("Watch reachable: \(session.isReachable), workout active: \(WorkoutConnectivityManager.shared.isWatchWorkoutActive)")
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in
            WorkoutConnectivityManager.shared.isWatchConnected = false
        }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            WorkoutConnectivityManager.shared.isWatchConnected = false
        }
        session.activate()
    }

    // MARK: Receive messages from Watch

    /// Messages sent with a reply handler. The only one in use is the Watch's clock ping: answer
    /// with this phone's clock so the Watch can measure the difference between the two.
    func session(_ session: WCSession, didReceiveMessage message: [String : Any], replyHandler: @escaping ([String : Any]) -> Void) {
        if (message["type"] as? String) == "clockPing" {
            replyHandler(["phoneTime": Date().timeIntervalSince1970])
        } else {
            replyHandler([:])
            self.session(session, didReceiveMessage: message)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String : Any]) {
        guard let type = message["type"] as? String else { return }

        switch type {
        case "healthMetrics":
            if let data = message["payload"] as? Data {
                do {
                    let metrics = try JSONDecoder().decode(WatchHealthMetrics.self, from: data)
                    WorkoutConnectivityManager.shared.receiveHealthMetrics(metrics)
                } catch {
                    print("Failed to decode health metrics: \(error.localizedDescription)")
                }
            }
        case "requestStart":
            Task { @MainActor in
                WorkoutConnectivityManager.shared.watchRequestedStart = true
            }
        case "requestStop":
            Task { @MainActor in
                WorkoutConnectivityManager.shared.watchRequestedStop = true
            }
        case "anchor":
            if let data = message["payload"] as? Data,
               let anchor = try? JSONDecoder().decode(ClockAnchor.self, from: data) {
                Task { @MainActor in
                    WorkoutConnectivityManager.shared.receiveAnchorFromWatch(anchor)
                }
            }
        case "zoneData":
            if let data = message["payload"] as? Data,
               let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                let zones = raw.compactMap { dict -> (name: String, seconds: TimeInterval)? in
                    guard let name = dict["name"] as? String,
                          let seconds = dict["seconds"] as? TimeInterval else { return nil }
                    return (name: name, seconds: seconds)
                }
                WorkoutConnectivityManager.shared.receiveZoneData(zones)
            }
        case "zoneThresholds":
            // Delivered live (in addition to the queued transferUserInfo copy) so the
            // phone adopts the watch's actual zone boundaries within the first second or
            // two of a workout, instead of computing zones from a different formula
            // (220-age) until the slower queued delivery eventually arrives.
            if let thresholds = message["thresholds"] as? [Double] {
                WorkoutConnectivityManager.shared.receiveZoneThresholds(thresholds)
            }
        default:
            break
        }
    }

    // The Watch mirrors its latest anchor here too, so a Pause or Skip made while the phone wasn't
    // reachable still arrives once it is.
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String : Any]) {
        guard let data = applicationContext["anchorPayload"] as? Data,
              let anchor = try? JSONDecoder().decode(ClockAnchor.self, from: data) else { return }
        Task { @MainActor in
            WorkoutConnectivityManager.shared.receiveAnchorFromWatch(anchor)
        }
    }

    // Handles data delivered via transferUserInfo (reliable, queued delivery)
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String : Any] = [:]) {
        guard let type = userInfo["type"] as? String else { return }
        switch type {
        case "zoneData":
            guard let raw = userInfo["zones"] as? [[String: Any]] else { return }
            let zones = raw.compactMap { dict -> (name: String, seconds: TimeInterval)? in
                guard let name = dict["name"] as? String,
                      let seconds = dict["seconds"] as? TimeInterval else { return nil }
                return (name: name, seconds: seconds)
            }
            WorkoutConnectivityManager.shared.receiveZoneData(zones)
        case "zoneThresholds":
            if let thresholds = userInfo["thresholds"] as? [Double] {
                WorkoutConnectivityManager.shared.receiveZoneThresholds(thresholds)
            }
        default:
            break
        }
    }
}

#else

// MARK: - Non-iOS shim so other platforms compile

final class WorkoutConnectivityManager: NSObject, ObservableObject {
    static let shared = WorkoutConnectivityManager()
    private override init() {}

    func beginSession(_ sync: SessionSync) { }
    func sendAnchor(_ anchor: ClockAnchor) { }
    func sendSessionStopped() { }
    func sendSessionCompleted(count: Int, totalSeconds: Int, label: String) { }
    func sendPrepareToStart(activityTypeRaw: UInt? = nil) { }
}

#endif
