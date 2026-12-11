// WorkoutWatchView.swift
// Apple Watch view for displaying workout progress
// This file should be added to the Watch App target after creation

#if os(watchOS)
import SwiftUI
import WatchKit

struct WorkoutWatchView: View {
    @StateObject private var connectivityManager = WorkoutConnectivityManager.shared
    @StateObject private var sessionManager = WorkoutSessionManager.shared
    @State private var showEndWorkoutConfirmation = false
    // Local countdown that fills in when phone timer updates are delayed/dropped
    @State private var displayTime: Int = 0
    @State private var lastPhoneUpdateAt: Date = .distantPast
    @State private var localTicker: Timer?

    var workoutState: WorkoutState? {
        connectivityManager.workoutState
    }

    var body: some View {
        Group {
            if let summary = connectivityManager.completedSummary {
                completedRecapView(summary: summary)
            } else {
                activeWorkoutView
            }
        }
        .confirmationDialog(
            "End Workout?",
            isPresented: $showEndWorkoutConfirmation,
            titleVisibility: .visible
        ) {
            Button("End Workout", role: .destructive) {
                sessionManager.endWorkout()
                WorkoutConnectivityManager.shared.sendRequestStop()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This will stop fitness tracking and save your workout to Health.")
        }
        .alert(
            "Start Fitness Tracking?",
            isPresented: $connectivityManager.shouldPromptToStartTracking
        ) {
            Button("Start") {
                Task {
                    await sessionManager.startWorkout()
                }
            }
            Button("Not Now", role: .cancel) { }
        } message: {
            Text("A workout is running on your iPhone. Would you like to track it with Apple Health?")
        }
        .onAppear {
            syncDisplayTime()
            refreshLocalTicker()
        }
        .onDisappear {
            localTicker?.invalidate()
            localTicker = nil
        }
        // Phone sent a timer tick — re-derive rather than trusting the number verbatim
        .onChange(of: workoutState?.timeRemaining) { _, _ in
            syncDisplayTime()
        }
        .onChange(of: connectivityManager.slotDeadline) { _, _ in
            syncDisplayTime()
            refreshLocalTicker()
        }
        // New exercise or exercise index change — reset display time
        .onChange(of: workoutState?.currentIndex) { _, _ in
            syncDisplayTime()
            refreshLocalTicker()
        }
        // Play/pause — start or stop the local ticker
        .onChange(of: workoutState?.isPlaying) { _, _ in refreshLocalTicker() }
        .onChange(of: workoutState?.isPaused)  { _, _ in refreshLocalTicker() }
    }

    @ViewBuilder
    private func completedRecapView(summary: WatchCompletedSummary) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.teal)

                Text("\(summary.label) Complete!")
                    .font(.headline)
                    .fontWeight(.bold)
                    .multilineTextAlignment(.center)

                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: summary.label == "Stretch" ? "figure.cooldown" : "figure.run")
                        Text("\(summary.count) \(summary.label == "Stretch" ? "stretches" : "exercises")")
                            .fontWeight(.medium)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                        Text(formattedTime(summary.totalSeconds))
                            .fontWeight(.medium)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if summary.peakHeartRate > 0 {
                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(.red)
                            Text("\(Int(summary.peakHeartRate)) BPM peak")
                                .fontWeight(.medium)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    if summary.activeCalories > 0 {
                        HStack(spacing: 6) {
                            Image(systemName: "flame.fill")
                                .foregroundStyle(.orange)
                            Text("\(Int(summary.activeCalories)) kcal")
                                .fontWeight(.medium)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                if !summary.hrZoneDurations.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Time in Zone")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(Array(summary.hrZoneDurations.enumerated()), id: \.offset) { idx, entry in
                            HStack {
                                Text(entry.name)
                                    .font(.caption2)
                                    .foregroundStyle(zoneColor(idx))
                                Spacer()
                                Text(formattedTime(Int(entry.seconds)))
                                    .font(.caption2)
                                    .fontWeight(.medium)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }

                Button("Done") {
                    connectivityManager.dismissCompleted()
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .padding(.top, 4)
            }
            .padding()
        }
    }

    private func formattedTime(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func zoneColor(_ index: Int) -> Color {
        switch index {
        case 0: return .blue
        case 1: return .green
        case 2: return .yellow
        case 3: return .orange
        default: return .red
        }
    }

    /// Recomputes the countdown from the phone's deadline. Because the deadline is an absolute
    /// moment, this is correct no matter how long the message spent in flight — the whole point
    /// of the change. Falls back to the raw value when paired with an older phone build that
    /// doesn't send one.
    private func syncDisplayTime() {
        if connectivityManager.usesPlan {
            // The same whole-seconds-rounded-up value the iPhone shows, from the same PlanClock
            // math — no second rounding of a deadline here.
            displayTime = workoutState?.timeRemaining ?? displayTime
        } else if let deadline = connectivityManager.slotDeadline {
            displayTime = max(0, Int(deadline.timeIntervalSinceNow.rounded()))
        } else {
            displayTime = workoutState?.timeRemaining ?? 0
        }
        lastPhoneUpdateAt = Date()
    }

    // A 1-second ticker keeps the display honest between messages.
    //
    // With a deadline it simply recomputes from absolute time every tick, so a dropped or
    // delayed message costs nothing and nothing accumulates. Without one (older phone build) it
    // falls back to the previous behaviour: decrement locally, but only once the phone has gone
    // quiet for more than 1.5 s, so it doesn't fight the incoming updates.
    private func refreshLocalTicker() {
        localTicker?.invalidate()
        #if DEBUG
        // Screenshot mode: the countdown holds still.
        if WatchScreenshotMode.isActive { localTicker = nil; return }
        #endif
        guard let state = workoutState, state.isPlaying, !state.isPaused else {
            localTicker = nil
            return
        }
        localTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            if connectivityManager.usesPlan {
                displayTime = workoutState?.timeRemaining ?? displayTime
            } else if let deadline = connectivityManager.slotDeadline {
                displayTime = max(0, Int(deadline.timeIntervalSinceNow.rounded()))
            } else if Date().timeIntervalSince(lastPhoneUpdateAt) > 1.5 {
                displayTime = max(0, displayTime - 1)
            }
        }
    }

    /// Shown at the end of the plan until the iPhone confirms the workout is over.
    @ViewBuilder
    private var finishingView: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Finishing…")
                .font(.headline)
                .fontWeight(.semibold)
            Text("Waiting for iPhone")
                .font(.caption2)
                .foregroundStyle(.secondary)
            // Never a dead end: if the iPhone doesn't answer, the wearer can still end tracking.
            if sessionManager.isWorkoutActive {
                Button(role: .destructive) {
                    showEndWorkoutConfirmation = true
                } label: {
                    Label("End Workout", systemImage: "stop.fill")
                        .font(.caption)
                }
                .padding(.top, 6)
            }
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private var activeWorkoutView: some View {
        ScrollView {
            VStack(spacing: 12) {
                if connectivityManager.isFinishing {
                    // The routine has run its course on the watch's own clock, but the iPhone
                    // hasn't confirmed the workout is over (it may still be saving the recap).
                    finishingView
                } else if let state = workoutState {
                    if state.isRest {
                        // Rest / Get Ready phase: emphasize what's coming next
                        Text(state.currentExerciseName)
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.orange)

                        Text("\(displayTime)")
                            .font(.system(size: 56, weight: .bold, design: .monospaced))
                            .foregroundStyle(.orange)

                        if let nextName = state.nextExerciseName {
                            VStack(spacing: 2) {
                                Text("Next up")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(nextName)
                                    .font(.title3)
                                    .fontWeight(.bold)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                    } else {
                        // Active exercise/stretch
                        Text(state.currentExerciseName)
                            .font(.title3)
                            .fontWeight(.bold)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)

                        if let side = state.sideLabel {
                            Text(side)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.indigo)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.indigo.opacity(0.2))
                                .clipShape(Capsule())
                        }

                        Text("\(displayTime)")
                            .font(.system(size: 56, weight: .bold, design: .monospaced))
                            .foregroundStyle(displayTime <= 3 && displayTime > 0 ? .red : .green)
                    }

                    // Progress Indicator
                    if state.totalExercises > 0 {
                        Text("\(state.currentIndex + 1) of \(state.totalExercises)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    // HealthKit metrics
                    if sessionManager.isWorkoutActive {
                        HStack(spacing: 12) {
                            if sessionManager.heartRate > 0 {
                                Label("\(Int(sessionManager.heartRate))", systemImage: "heart.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                            if sessionManager.activeCalories > 0 {
                                Label("\(Int(sessionManager.activeCalories))", systemImage: "flame.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        if let zoneIdx = sessionManager.currentZoneIndex {
                            Text("Zone \(zoneIdx + 1)")
                                .font(.caption2)
                                .fontWeight(.semibold)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(zoneColor(zoneIdx).opacity(0.25))
                                .foregroundStyle(zoneColor(zoneIdx))
                                .clipShape(Capsule())
                        }
                    }

                    // Next Exercise (during active phase; rest phase shows it above)
                    if !state.isRest, let nextName = state.nextExerciseName {
                        VStack(spacing: 2) {
                            Text("Next:")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(nextName)
                                .font(.caption)
                                .fontWeight(.semibold)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(nextName == "Rest" ? .blue : .primary)
                        }
                    }

                    // Status
                    if state.isPaused {
                        Label("Paused", systemImage: "pause.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else if state.isPlaying {
                        Label("Active", systemImage: "play.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }

                    // Pause/Resume + Skip. With a plan these act on the watch's own clock at once
                    // and tell the iPhone (the newer of the two wins); without one they ask the
                    // iPhone to flip pause or advance, as before.
                    if state.isPlaying {
                        HStack(spacing: 20) {
                            Button {
                                if connectivityManager.usesPlan {
                                    connectivityManager.localTogglePause()
                                } else {
                                    connectivityManager.sendRequestPause()
                                }
                            } label: {
                                Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.bordered)
                            .tint(.blue)

                            Button {
                                if connectivityManager.usesPlan {
                                    connectivityManager.localSkip()
                                } else {
                                    connectivityManager.sendRequestSkip()
                                }
                            } label: {
                                Image(systemName: "forward.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                        }
                        .padding(.top, 6)
                    }

                    // End Workout button - always visible when a workout is active
                    if sessionManager.isWorkoutActive {
                        Button(role: .destructive) {
                            showEndWorkoutConfirmation = true
                        } label: {
                            Label("End Workout", systemImage: "stop.fill")
                                .font(.caption)
                        }
                        .padding(.top, 8)
                    }

                } else if connectivityManager.isAwaitingSessionStart {
                    // User tapped Start on the watch; waiting for the iPhone to begin
                    StartingView {
                        connectivityManager.sendRequestStart()
                    }
                } else if connectivityManager.isReadyToStart {
                    // iPhone is waiting — show Start button on watch
                    VStack(spacing: 16) {
                        Image(systemName: "figure.run")
                            .font(.system(size: 48))
                            .foregroundStyle(.green)

                        Text("Ready to Start")
                            .font(.headline)
                            .multilineTextAlignment(.center)

                        Text("Starts the session on both devices and tracks your fitness")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        Button {
                            // Start fitness tracking right away, then tell the
                            // iPhone to begin the routine — one tap does it all.
                            Task {
                                await sessionManager.startWorkout()
                            }
                            connectivityManager.sendRequestStart()
                        } label: {
                            Label("Start Workout", systemImage: "play.fill")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .padding(.top, 4)
                    }
                    .padding()
                } else {
                    // No workout active
                    VStack(spacing: 16) {
                        Image(systemName: "applewatch")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)

                        Text("No Active Workout")
                            .font(.headline)
                            .multilineTextAlignment(.center)

                        Text("Start a workout on your iPhone")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        if !connectivityManager.isWatchConnected {
                            Label("Connecting...", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }

                        // Show end button even if connectivity was lost but HealthKit session is still running
                        if sessionManager.isWorkoutActive {
                            Button(role: .destructive) {
                                showEndWorkoutConfirmation = true
                            } label: {
                                Label("End Workout", systemImage: "stop.fill")
                                    .font(.caption)
                            }
                            .padding(.top, 8)
                        }
                    }
                    .padding()
                }
            }
            .padding()
        }
    }
}

/// Shown after the user taps Start on the watch, while waiting for the iPhone
/// to begin the routine. If the phone hasn't started after a few seconds, a
/// fallback button appears to re-send the start request.
private struct StartingView: View {
    let onRetry: () -> Void
    @State private var showRetry = false

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.4)
                .padding(.top, 8)

            Text("Starting…")
                .font(.headline)

            Text("Get in position — your session is about to begin")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if showRetry {
                Button {
                    onRetry()
                } label: {
                    Label("Start Now", systemImage: "play.fill")
                        .font(.caption)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
        .padding()
        .task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            withAnimation { showRetry = true }
        }
    }
}

#Preview {
    WorkoutWatchView()
}
#endif
