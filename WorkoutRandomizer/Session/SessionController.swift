//  SessionController.swift
//  Bodyweight WorkoutRandomizer
//
//  Runs one session on the iPhone (and Mac): owns the `SessionEngine`, ticks it, and turns its
//  events into cues, video, Watch messages, notifications, the Live Activity, heart-rate samples
//  and, at the end, the recap and a history entry. `SessionPlayerView` draws it.
//
//  2.x had three of these, each inside its own view (generated workouts, saved routines,
//  stretches), with its own clock, audio graph, video handling, Watch handoff and recap stats.

import SwiftUI
import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(HealthKit)
import HealthKit
#endif

/// How a session looks and what it records, decided by whoever starts it.
struct SessionOptions {
    /// Generated workouts carry an Intention (banner nudges, recap alignment); saved workouts can
    /// too. Nil for stretching.
    var intention: WorkoutIntention?
    /// Which focus areas built a generated workout (the recap leaves the alignment score out for
    /// core-only sessions).
    var focusAreas: Set<String> = []
    var tint: Color = .green
    /// "Exercise" or "Stretch", for "Exercise 3 of 12".
    var noun: String = "Exercise"
    var navigationTitle: String = "Workout"
    var completeTitle: String = "Workout Complete!"
    var symbol: String = "figure.mixed.cardio"
    /// Show the HR nudges above the controls.
    var showsIntentionBanner: Bool = true
    /// Show a "Hold" / "Move" capsule (stretch sessions).
    var showsMoveType: Bool = false
}

@MainActor
@Observable
final class SessionController {

    enum Stage: Equatable {
        case ready
        /// "Get Ready… 3-2-1" before a session the Watch started.
        case countdown(Int)
        case running
        case finished
    }

    struct Recap {
        var totals: SessionTotals
        var averageHeartRate: Double
        var peakHeartRate: Double
        var trends: RecapTrends?
    }

    let options: SessionOptions
    private(set) var plan: SessionPlan
    private(set) var engine: SessionEngine?
    private(set) var stage: Stage = .ready
    /// Everything the player shows, refreshed every tick.
    private(set) var presentation: SessionPresentation
    private(set) var recap: Recap?
    private(set) var intentionBanner: IntentionBannerPayload?

    /// The demo video for the current (or, during a rest, the coming) exercise.
    private(set) var player: AVPlayer?
    /// Which step `player` holds, so a tick that doesn't change it doesn't reload.
    private var loadedVideoStep: Int?
    private var playerEndObserver: Any?

    private var ticker: Timer?
    /// When the ticker last ran. A long gap means the app was suspended (phone locked), so the next
    /// tick is a catch-up and plays one cue rather than one per thing that happened in the gap.
    private var lastTickAt: TimeInterval = 0
    private static let catchUpGap: TimeInterval = 1.5
    /// False while the app is backgrounded (it keeps running then; see `FeedbackPlayer.beginKeepAlive`).
    private var sceneIsActive = true
    private var heartRateSamples: [Double] = []
    private var peakHeartRate: Double = 0
    private var lastSampledSecond: Int = -1
    private var lastBannerWorkSeconds = 0
    private var highIntensityStreakSeconds = 0
    private var bannerTask: Task<Void, Never>?
    private let liveActivity = SessionLiveActivity()
    private let feedback = FeedbackPlayer.shared
    #if os(iOS)
    private let watch = WorkoutConnectivityManager.shared
    #endif

    private var now: TimeInterval { Date().timeIntervalSince1970 }

    init(plan: SessionPlan, options: SessionOptions) {
        self.plan = plan
        self.options = options
        // Before Start the screen shows the first step, as the 2.x players did.
        let preview = SessionEngine(plan: plan, now: 0)
        presentation = SessionPresentation(engine: preview, now: 0)
    }

    var isRunning: Bool { stage == .running }
    var isPaused: Bool { engine?.isPaused ?? false }

    // MARK: - Lifecycle

    /// The player appeared: get audio ready, tell the Watch a session is about to start (its Ready
    /// screen comes up), and show the first exercise's video paused.
    func appear() {
        #if DEBUG
        if ScreenshotMode.isActive { screenshotAppear(); return }
        #endif
        feedback.setupAudio()
        loadVideo(autoplay: false)
        #if canImport(HealthKit)
        Task { await HRZoneSettings.shared.refreshFromHealthKit() }
        #endif
        #if os(iOS)
        watch.watchRequestedStart = false
        watch.sendPrepareToStart(activityTypeRaw: plan.activityTypeRaw)
        launchWatchApp()
        #endif
    }

    /// The player is going away (dismissed, or Stop).
    func disappear() {
        if stage == .running { stop() }
        teardownVideo()
    }

    /// Start, after a short countdown (used when the Watch asked to start).
    func startAfterCountdown(seconds: Int = 3) {
        guard stage == .ready else { return }
        stage = .countdown(seconds)
        feedback.play(.warning)
        Task { @MainActor in
            var remaining = seconds
            while remaining > 1 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                remaining -= 1
                guard case .countdown = stage else { return }
                withAnimation { stage = .countdown(remaining) }
                feedback.play(.warning)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard case .countdown = stage else { return }
            start()
        }
    }

    func start() {
        guard stage == .ready || isCountingDown, !plan.steps.isEmpty else { return }
        // A fresh id and creation time for this run, so the Watch never mixes it with an earlier one.
        plan.id = UUID().uuidString
        plan.createdAt = now
        setIdleTimer(disabled: true)
        Task { await SessionNotifications.requestAuthorizationIfNeeded() }
        // Stamped last, immediately before the clock runs: "step 0, 0 s in" is the moment the
        // first step actually begins here.
        let engine = SessionEngine(plan: plan, now: now, source: .phone)
        self.engine = engine
        lastTickAt = now
        stage = .running
        refresh()
        // Keeps the app running (and the cues on time) while the phone is locked.
        feedback.beginKeepAlive()
        feedback.play(.start)
        loadVideo(autoplay: true)
        #if os(iOS)
        watch.beginSession(SessionSync(plan: plan, anchor: engine.anchor))
        #endif
        liveActivity.start(title: plan.title, symbol: options.symbol, presentation: presentation,
                           stepEnd: engine.currentStepEndDate(now: now))
        startTicker()
    }

    private var isCountingDown: Bool {
        if case .countdown = stage { return true }
        return false
    }

    func togglePause() {
        guard stage == .running, var engine else { return }
        let events = engine.togglePause(now: now)
        self.engine = engine
        handle(events)
        #if os(iOS)
        watch.sendAnchor(engine.anchor)
        #endif
    }

    func skip() {
        guard stage == .running, var engine else { return }
        let events = engine.skip(now: now)
        self.engine = engine
        handle(events)
        #if os(iOS)
        if !engine.isFinished { watch.sendAnchor(engine.anchor) }
        #endif
    }

    /// Stop early. The time spent and the exercises actually completed go to History, provided at
    /// least one exercise was finished; skipped ones and the ones never reached don't count.
    func stop() {
        guard stage == .running || isCountingDown else { stage = .finished; return }
        engine?.end(now: now)
        stage = .finished
        recordStoppedSession()
        tearDownSession()
        #if os(iOS)
        watch.sendSessionStopped()
        #endif
    }

    /// A newer anchor from the Watch (its Pause, Resume or Skip).
    func adopt(_ anchor: ClockAnchor) {
        guard stage == .running, var engine else { return }
        let events = engine.adopt(anchor, now: now)
        self.engine = engine
        handle(events)
    }

    /// The app moved between foreground and background.
    func scenePhaseChanged(active: Bool) {
        sceneIsActive = active
        guard stage == .running, let engine else { return }
        if active {
            SessionNotifications.cancelAll()
            // Anything still queued from before the lock is stale; the catch-up plays its own cue.
            feedback.flush()
            tick()
        } else {
            SessionNotifications.schedule(for: engine, now: now)
        }
    }

    // MARK: - Ticking

    private func startTicker() {
        ticker?.invalidate()
        // In the common run-loop modes so it keeps firing while the player is being scrolled.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        guard stage == .running, var engine else { return }
        let current = now
        let catchingUp = current - lastTickAt > Self.catchUpGap
        lastTickAt = current
        let events = engine.tick(now: current)
        self.engine = engine
        handle(events, catchingUp: catchingUp)
        sampleHeartRateIfDue()
    }

    private func refresh() {
        guard let engine else { return }
        presentation = SessionPresentation(engine: engine, now: now)
    }

    // MARK: - Events → cues, video, Watch, Live Activity

    /// `catchingUp` is the first tick after the app was suspended: the end-of-step and countdown
    /// tones are for a moment that has already gone by, so only the cue for where you are now plays.
    private func handle(_ events: [SessionEvent], catchingUp: Bool = false) {
        // A pause, resume or skip while backgrounded (from the Watch) changes when everything lands,
        // so the fallback notifications are rebuilt from the engine's new state.
        var reschedule = false
        defer {
            if reschedule, !sceneIsActive, stage == .running, let engine {
                SessionNotifications.schedule(for: engine, now: now)
            }
        }
        for event in events {
            switch event {
            case let .advanced(from, to, reason, passed):
                // The app is awake and handling this step, so its fallback notification isn't needed.
                SessionNotifications.cancelCues(upTo: to)
                if reason != .natural { reschedule = true }
                if !catchingUp, reason == .natural && passed == 1, plan.steps[from].isWork { feedback.play(.end) }
                if reason == .skipped { feedback.play(.warning) }
                feedback.play(cue(entering: to))
                refresh()
                loadVideo(autoplay: !isPaused)
                updateLiveActivity()
            case .warning:
                if !catchingUp { feedback.play(.warning) }
            case .paused:
                reschedule = true
                feedback.play(.warning)
                player?.pause()
                refresh()
                updateLiveActivity()
            case .resumed:
                reschedule = true
                feedback.play(.warning)
                player?.play()
                refresh()
                updateLiveActivity()
            case let .finished(reason):
                if reason == .natural, !catchingUp { feedback.play(.end) }
                finish()
                return
            }
        }
        refresh()
    }

    /// `.start` for an ordinary step change; a distinct cue at the seam between the warm-up and
    /// the work, and between the work and the cool-down.
    private func cue(entering index: Int) -> FeedbackEvent {
        guard index > 0, plan.steps.indices.contains(index) else { return .start }
        let leaving = plan.steps[index - 1].phase
        let entering = plan.steps[index].phase
        if leaving == .warmUp && entering == .main { return .enterActive }
        if leaving == .main && entering == .coolDown { return .enterCoolDown }
        return .start
    }

    private func updateLiveActivity() {
        liveActivity.update(presentation: presentation, stepEnd: engine?.currentStepEndDate(now: now))
    }

    // MARK: - Finishing

    private func finish() {
        guard let engine else { return }
        stage = .finished
        feedback.play(.complete)
        let totals = engine.totals(now: now)
        let average = heartRateSamples.isEmpty ? 0 : heartRateSamples.reduce(0, +) / Double(heartRateSamples.count)
        #if os(iOS)
        watch.sendSessionCompleted(count: totals.completedExercises.count, totalSeconds: totals.totalSeconds, label: plan.title)
        #endif

        let entry = historyEntry(totals: totals, stoppedEarly: false)
        let history = WorkoutHistoryStore.shared
        history.add(entry)
        let trends = RecapTrends(streakWeeks: history.streakWeeks, thisWeek: history.thisWeek,
                                 comparison: WorkoutHistory.comparison(for: entry, in: history.entries))

        recap = Recap(totals: totals, averageHeartRate: average, peakHeartRate: peakHeartRate, trends: trends)
        #if DEBUG
        // The recap opens a moment after this; wait for it before saying the scene is ready.
        if ScreenshotMode.isActive { ScreenshotMode.shared.markReady(after: 1.8) }
        #endif
        tearDownSession()
    }

    /// The History row for this session. `totals` come from the engine's log, so a stopped session
    /// reports the time actually spent and only the exercises that were completed.
    private func historyEntry(totals: SessionTotals, stoppedEarly: Bool) -> WorkoutHistoryEntry {
        let average = heartRateSamples.isEmpty ? 0 : heartRateSamples.reduce(0, +) / Double(heartRateSamples.count)
        #if os(iOS)
        let calories = watch.activeCalories
        #else
        let calories = 0.0
        #endif
        return WorkoutHistoryEntry(
            date: Date(), title: plan.title, kind: plan.kind,
            workSeconds: totals.workSeconds, restSeconds: totals.restSeconds,
            exercises: totals.completedExercises, skippedSteps: totals.skippedSteps,
            averageHeartRate: average > 0 ? average : nil,
            peakHeartRate: peakHeartRate > 0 ? peakHeartRate : nil,
            activeCalories: calories > 0 ? calories : nil,
            intention: plan.kind == .generated ? options.intention?.rawValue : nil,
            stoppedEarly: stoppedEarly ? true : nil)
    }

    private func recordStoppedSession() {
        guard let engine else { return }
        let totals = engine.totals(now: now)
        // Stopping before finishing a single exercise (an accidental Start) isn't a workout.
        guard !totals.completedExercises.isEmpty else { return }
        WorkoutHistoryStore.shared.add(historyEntry(totals: totals, stoppedEarly: true))
    }

    private func tearDownSession() {
        ticker?.invalidate()
        ticker = nil
        bannerTask?.cancel()
        intentionBanner = nil
        SessionNotifications.cancelAll()
        feedback.endKeepAlive()
        liveActivity.end()
        setIdleTimer(disabled: false)
        player?.pause()
        refresh()
    }

    #if DEBUG
    // MARK: - Screenshot mode

    /// Starts the session at a fixed moment with no ticker, so the screen holds still.
    private func screenshotAppear() {
        ScreenshotMode.applyLiveMetrics()
        switch ScreenshotMode.scene {
        case "recap":
            // Run the whole plan in one catch-up so the totals are the plan's own, then finish.
            heartRateSamples = [128, 138, 142, 151, 147, 139]
            peakHeartRate = 168
            engine = SessionEngine(plan: plan, now: now - Double(plan.totalSeconds) + 0.3)
            lastTickAt = now
            stage = .running
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                tick()
            }
        case "rest":
            screenshotHold(step: 3, elapsed: 5)
            ScreenshotMode.shared.markReady(after: 1.8)
        default:
            // "player", and the Lock Screen and Dynamic Island scenes, which also start the activity.
            let isLiveActivity = ["liveActivity", "lockscreen", "dynamicisland"].contains(ScreenshotMode.scene ?? "")
            // Those have to outlast a trip to the Home or Lock Screen, so they start early in the step.
            screenshotHold(step: 2, elapsed: isLiveActivity ? 2 : 12)
            if isLiveActivity {
                Task { @MainActor in
                    await SessionLiveActivity.endAllForScreenshots()
                    liveActivity.start(title: plan.title, symbol: options.symbol, presentation: presentation,
                                       stepEnd: engine?.currentStepEndDate(now: now))
                }
            }
        }
    }

    private func screenshotHold(step: Int, elapsed: Double) {
        let t = now
        let anchor = PlanClock.anchor(planID: plan.id, slotIndex: step, secondsIntoSlot: elapsed,
                                      isRunning: true, now: t, source: .phone)
        engine = SessionEngine(plan: plan, anchor: anchor, now: t)
        lastTickAt = t
        stage = .running
        refresh()
        loadVideo(autoplay: false)
    }
    #endif

    // MARK: - Heart rate and the intention banner

    private func sampleHeartRateIfDue() {
        #if os(iOS)
        guard let engine, !engine.isPaused else { return }
        let second = Int(now)
        guard second != lastSampledSecond else { return }
        lastSampledSecond = second
        let hr = watch.heartRate
        guard hr > 0 else { return }
        heartRateSamples.append(hr)
        peakHeartRate = max(peakHeartRate, hr)

        // Check HR/intention alignment every 30 seconds of work.
        guard options.showsIntentionBanner, let intention = options.intention,
              presentation.kind == .work else { return }
        let work = engine.totals(now: now).workSeconds
        guard work >= 30, work / 30 > lastBannerWorkSeconds / 30 else { return }
        lastBannerWorkSeconds = work
        let zone = ZoneResolver.resolve(heartRate: hr, watchZoneIndex: watch.watchZoneIndex,
                                        liveThresholds: watch.watchZoneThresholds).name
        if zone == "Zone 4" || zone == "Zone 5" { highIntensityStreakSeconds += 30 } else { highIntensityStreakSeconds = 0 }
        guard let payload = IntentionCoach.payload(intention: intention, zone: zone, heartRate: hr,
                                                   highIntensityStreakSeconds: highIntensityStreakSeconds) else { return }
        bannerTask?.cancel()
        withAnimation { intentionBanner = payload }
        bannerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { self.intentionBanner = nil }
        }
        #endif
    }

    // MARK: - Video

    func videoURL(forStep index: Int?) -> URL? {
        guard let index, plan.steps.indices.contains(index) else { return nil }
        let step = plan.steps[index]
        guard step.isWork else { return nil }
        if let path = step.videoPath { return VideoManager.shared.playableURL(forRelativePath: path) }
        return VideoManager.shared.url(for: step.name)
    }

    /// The current exercise's clip, looping and muted. Rest and Get Ready screens show the countdown
    /// panel in the video's place instead, so no clip is loaded for them.
    private func loadVideo(autoplay: Bool) {
        let step = presentation.isRestLike ? nil : presentation.videoStep
        guard step != loadedVideoStep || player == nil else {
            if autoplay { player?.play() }
            return
        }
        loadedVideoStep = step
        if let observer = playerEndObserver {
            NotificationCenter.default.removeObserver(observer)
            playerEndObserver = nil
        }
        guard let url = videoURL(forStep: step) else {
            player?.pause()
            player = nil
            return
        }
        // Built off the main thread so swapping clips never stalls the countdown.
        Task.detached(priority: .userInitiated) {
            let item = AVPlayerItem(url: url)
            await MainActor.run {
                guard self.loadedVideoStep == step else { return }
                let player = self.player ?? AVPlayer()
                player.isMuted = true
                player.replaceCurrentItem(with: item)
                player.actionAtItemEnd = .none
                self.playerEndObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
                ) { [weak player] _ in
                    player?.seek(to: .zero)
                    player?.play()
                }
                self.player = player
                #if DEBUG
                // Screenshot mode: show a real frame about a second in, paused, and say so.
                if ScreenshotMode.isActive { ScreenshotMode.shared.settle(player: player, item: item) }
                #endif
                if autoplay && !self.isPaused { player.play() }
            }
        }
    }

    private func teardownVideo() {
        player?.pause()
        player = nil
        loadedVideoStep = nil
        if let observer = playerEndObserver {
            NotificationCenter.default.removeObserver(observer)
            playerEndObserver = nil
        }
    }

    // MARK: - Watch and system

    private func setIdleTimer(disabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = disabled
        #endif
    }

    #if os(iOS)
    /// Launches the Watch app into a workout so its Ready screen comes up by itself. Health access
    /// is asked for here first, so the Watch is never where someone is first asked.
    private func launchWatchApp() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = plan.activityTypeRaw.flatMap(HKWorkoutActivityType.init(rawValue:)) ?? .highIntensityIntervalTraining
        configuration.locationType = .indoor
        Task { @MainActor in
            await HRZoneSettings.shared.requestHealthAccessIfNeeded()
            HKHealthStore().startWatchApp(with: configuration) { _, error in
                if let error { print("Failed to launch watch app: \(error.localizedDescription)") }
            }
        }
    }
    #endif

    // MARK: - Recap inputs

    var completedZoneDurations: [(name: String, seconds: TimeInterval)] {
        #if os(iOS)
        return watch.completedZoneDurations
        #else
        return []
        #endif
    }

    var activeCalories: Double {
        #if os(iOS)
        return watch.activeCalories
        #else
        return 0
        #endif
    }

    /// Elapsed session time for the live overlay.
    var elapsedSeconds: Int {
        guard let engine else { return 0 }
        return engine.totals(now: now).totalSeconds
    }
}
