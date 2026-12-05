//  WorkoutLiveActivityWidget.swift
//  WorkoutRandomizerWidgets
//
//  Lock Screen and Dynamic Island presentation of a running session. The countdown is the
//  system's own timer text (`Text(timerInterval:)`), so it keeps counting without any updates from
//  the app; the app only updates the activity when the step changes or the session pauses.

import ActivityKit
import SwiftUI
import WidgetKit

struct WorkoutLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, state: context.state)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.7))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(context.state.isPaused ? "Paused" : (context.state.isRest ? "Rest" : "Work"))
                    } icon: {
                        Image(systemName: context.attributes.symbol)
                    }
                    .font(.caption)
                    .foregroundStyle(context.state.isPaused ? .orange : (context.state.isRest ? .blue : .green))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(state: context.state)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .frame(maxWidth: 80, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(context.state)).font(.headline).lineLimit(2)
                        if let next = context.state.upNext {
                            Text("Up next: \(next)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: context.attributes.symbol)
                    .foregroundStyle(context.state.isRest ? .blue : .green)
            } compactTrailing: {
                Countdown(state: context.state)
                    .monospacedDigit()
                    .frame(maxWidth: 44, alignment: .trailing)
            } minimal: {
                Image(systemName: context.attributes.symbol)
                    .foregroundStyle(context.state.isRest ? .blue : .green)
            }
        }
    }

    private func title(_ state: WorkoutActivityAttributes.ContentState) -> String {
        guard let side = state.side else { return state.title }
        return "\(state.title) · \(side)"
    }
}

private extension WorkoutActivityAttributes.ContentState {
    /// The app freezes the activity by clearing `stepEnd` and sending the seconds left.
    var isPaused: Bool { stepEnd == nil && pausedRemaining != nil }

    /// A rest carries the number of the exercise after it, so say "next" rather than look like one.
    var progressText: String {
        isRest ? "Next · \(exerciseNumber) of \(exerciseCount)" : "\(exerciseNumber) of \(exerciseCount)"
    }
}

private struct Countdown: View {
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        if let end = state.stepEnd, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
                .multilineTextAlignment(.trailing)
        } else if let paused = state.pausedRemaining {
            Text(String(format: "%d:%02d", paused / 60, paused % 60))
        } else {
            Text("–:––")
        }
    }
}

private struct LockScreenView: View {
    let attributes: WorkoutActivityAttributes
    let state: WorkoutActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: attributes.symbol)
                .font(.title)
                .foregroundStyle(state.isRest ? .blue : .green)
            VStack(alignment: .leading, spacing: 3) {
                Text(attributes.sessionTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(state.side.map { "\(state.title) · \($0)" } ?? state.title)
                    .font(.headline)
                    .lineLimit(2)
                if let next = state.upNext {
                    Text("Up next: \(next)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                // The timer text claims all the width it's offered, so cap it and let the title use the rest.
                Countdown(state: state)
                    .font(.system(size: 34, weight: .semibold).monospacedDigit())
                    .frame(maxWidth: 96, alignment: .trailing)
                if state.isPaused {
                    Text("Paused")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                } else if state.exerciseCount > 0 {
                    Text(state.progressText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .foregroundStyle(.white)
    }
}
