//  SessionLiveActivity.swift
//  Bodyweight WorkoutRandomizer
//
//  Starts, updates and ends the session's Live Activity. Does nothing until the widget extension
//  that draws it exists (see WorkoutRandomizerWidgets/README.md) or when the person has turned
//  Live Activities off for the app.

import Foundation
#if os(iOS) && canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class SessionLiveActivity {
    #if os(iOS) && canImport(ActivityKit)
    private var activity: Activity<WorkoutActivityAttributes>?
    #endif

    #if DEBUG
    /// Screenshot mode: ends any activity left over from an earlier launch, so only one shows.
    static func endAllForScreenshots() async {
        #if os(iOS) && canImport(ActivityKit)
        for activity in Activity<WorkoutActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        #endif
    }
    #endif

    func start(title: String, symbol: String, presentation: SessionPresentation, stepEnd: TimeInterval?) {
        #if os(iOS) && canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled, activity == nil else { return }
        let attributes = WorkoutActivityAttributes(sessionTitle: title, symbol: symbol)
        let content = ActivityContent(state: Self.state(presentation, stepEnd: stepEnd), staleDate: nil)
        activity = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        #endif
    }

    func update(presentation: SessionPresentation, stepEnd: TimeInterval?) {
        #if os(iOS) && canImport(ActivityKit)
        guard let activity else { return }
        let content = ActivityContent(state: Self.state(presentation, stepEnd: stepEnd), staleDate: nil)
        Task { await activity.update(content) }
        #endif
    }

    func end() {
        #if os(iOS) && canImport(ActivityKit)
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
        #endif
    }

    #if os(iOS) && canImport(ActivityKit)
    private static func state(_ p: SessionPresentation, stepEnd: TimeInterval?) -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            title: p.title,
            side: p.sideLabel,
            isRest: p.isRestLike,
            stepEnd: stepEnd.map { Date(timeIntervalSince1970: $0) },
            pausedRemaining: p.isPaused ? p.remaining : nil,
            exerciseNumber: p.exerciseNumber,
            exerciseCount: p.exerciseCount,
            upNext: p.upNext
        )
    }
    #endif
}
