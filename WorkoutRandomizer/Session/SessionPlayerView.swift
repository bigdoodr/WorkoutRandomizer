//  SessionPlayerView.swift
//  Bodyweight WorkoutRandomizer
//
//  The one player for every session — generated workouts, saved routines and stretches. It draws
//  what `SessionController` says and sends it the taps. Layout is the 2.3 Fitness+-style player:
//  the demo video with the countdown (and live Watch numbers) over it, the name, Up Next and
//  "N of M" beneath; on regular width (the iPhone Duo's inner display, iPads) larger text, an Up
//  Next card with a looping preview of the next move and a segment bar; in landscape there, two
//  columns. On a half-folded iPhone Duo the video keeps to one side of the fold (the top half, when
//  it's folded like a laptop) and everything else to the other.

import SwiftUI
#if canImport(AVKit)
import AVKit
#endif

struct SessionPlayerView: View {
    @State private var controller: SessionController
    @State private var showingStopConfirmation = false
    @State private var showingPlan = false
    @State private var showingRecap = false
    /// Latched when the session finishes so a fold change can't swap sheet and full-screen cover.
    @State private var recapIsFullScreen = false
    @StateObject private var videoManager = VideoManager.shared
    @StateObject private var connectivityManager = WorkoutConnectivityManager.shared
    /// Whether How to Do It is open (HowToCard owns the setting).
    @AppStorage("playerShowsHowTo", store: .appData) private var showsHowTo = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(plan: SessionPlan, options: SessionOptions) {
        _controller = State(initialValue: SessionController(plan: plan, options: options))
    }

    private var p: SessionPresentation { controller.presentation }
    private var countdownValue: Int? {
        if case .countdown(let count) = controller.stage { return count }
        return nil
    }
    private var options: SessionOptions { controller.options }
    private var isRunning: Bool { controller.isRunning }

    // MARK: - Pieces

    private var liveSnapshot: LiveMetricsSnapshot? {
        #if os(iOS)
        guard connectivityManager.hasLiveWatchSession else { return nil }
        return LiveMetricsSnapshot(
            heartRate: connectivityManager.heartRate,
            zone: ZoneResolver.resolve(heartRate: connectivityManager.heartRate,
                                       watchZoneIndex: connectivityManager.watchZoneIndex,
                                       liveThresholds: connectivityManager.watchZoneThresholds),
            calories: connectivityManager.activeCalories,
            elapsedSeconds: controller.elapsedSeconds
        )
        #else
        return nil
        #endif
    }

    private var stepProgress: Double? {
        isRunning ? 1 - p.stepProgress : nil
    }

    private var videoOff: Bool {
        VideoMode(rawValue: videoManager.videoMode).map { $0 == .none } ?? false
    }

    @ViewBuilder
    private func videoBlock() -> some View {
        if p.isRestLike || videoOff {
            PlayerOverlay(countdown: p.remaining, progress: stepProgress, live: liveSnapshot, style: .panel)
                .aspectRatio(16 / 9, contentMode: .fit)
        } else {
            videoContent
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    PlayerOverlay(countdown: p.remaining, progress: stepProgress, live: liveSnapshot, style: .corner)
                }
        }
    }

    @ViewBuilder
    private var videoContent: some View {
        if let player = controller.player {
            #if os(macOS)
            AVPlayerLayerView(player: player)
            #else
            VideoPlayer(player: player)
            #endif
        } else if controller.videoURL(forStep: p.videoStep) != nil {
            Rectangle().fill(Color.black.opacity(0.1))
        } else {
            ZStack {
                Rectangle().fill(Color.gray.opacity(0.08))
                VStack(spacing: 6) {
                    Image(systemName: "video.slash").font(.title).foregroundStyle(.secondary)
                    Text("No Video Available").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct Tag: Hashable {
        let text: String
        let color: Color
    }

    /// "Get Ready", "Warm-Up", "Hold", "Left Side", "Round 2 of 4" as capsules above the name.
    private var tagItems: [Tag] {
        var list: [Tag] = []
        if p.kind == .getReady { list.append(Tag(text: "Get Ready", color: .orange)) }
        if let phase = p.phaseLabel { list.append(Tag(text: phase, color: .teal)) }
        if options.showsMoveType, p.kind == .work, let move = p.moveType {
            list.append(Tag(text: move.rawValue, color: options.tint))
        }
        if let side = p.sideLabel { list.append(Tag(text: side, color: .indigo)) }
        if let round = p.roundLabel { list.append(Tag(text: round, color: .gray)) }
        return list
    }

    @ViewBuilder
    private func tags(scale: CGFloat) -> some View {
        if !tagItems.isEmpty {
            HStack(spacing: 8) {
                ForEach(tagItems, id: \.self) { tag in
                    Text(tag.text)
                        .font(.system(size: 13 * scale, weight: .semibold))
                        .foregroundStyle(tag.color)
                        .padding(.horizontal, 12 * scale)
                        .padding(.vertical, 4 * scale)
                        .background(tag.color.opacity(0.15), in: Capsule())
                }
            }
            .animation(.easeInOut(duration: 0.25), value: p.sideLabel)
        }
    }

    private func upNextLine(scale: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text("Up Next:")
                .font(.system(size: 15 * scale))
                .foregroundStyle(.secondary)
            Text(p.upNext ?? "Finish")
                .font(.system(size: 15 * scale, weight: .semibold))
                .foregroundStyle(p.upNext == nil ? .green : .primary)
        }
    }

    /// The next exercise's clip, when it's time to preview it on a compact layout. Skipped while an
    /// open How to Do It card is already playing that clip during a rest.
    private var nextMovePreviewURL: URL? {
        guard isRunning, p.previewsNext, !videoOff, let step = p.nextWorkStep else { return nil }
        let howToShowsIt = p.isRestLike && showsHowTo
            && !ExerciseCatalog.shared.cues(for: controller.plan.steps[step].name).isEmpty
        return howToShowsIt ? nil : controller.videoURL(forStep: step)
    }

    @ViewBuilder
    private func compactUpNext(scale: CGFloat) -> some View {
        if let next = p.upNext, let url = nextMovePreviewURL {
            NextMovePreview(name: next,
                            note: p.restBeforeNext && p.kind == .work ? "after a rest" : nil,
                            videoURL: url)
        } else {
            upNextLine(scale: scale)
        }
    }

    @ViewBuilder
    private func infoBlock(roomy: Bool, scale: CGFloat) -> some View {
        #if os(iOS)
        if roomy, p.exerciseCount > 0 {
            WorkoutSegmentBar(total: p.exerciseCount, current: p.exerciseNumber - 1, tint: options.tint)
        }
        #endif

        tags(scale: roomy ? scale : 1)

        Text(p.isFinished ? options.completeTitle : p.title)
            .font(roomy ? .system(size: 30 * scale, weight: .bold) : .title.weight(.bold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)

        if !p.isFinished {
            #if os(iOS)
            if roomy, let next = p.upNext {
                UpNextCard(name: next,
                           note: p.restBeforeNext && p.kind == .work ? "after a rest" : nil,
                           videoURL: controller.videoURL(forStep: p.nextWorkStep),
                           scale: scale,
                           loops: isRunning)
            } else {
                compactUpNext(scale: roomy ? scale : 1)
            }
            #else
            compactUpNext(scale: 1)
            #endif
        }

        if p.exerciseCount > 0, !p.isFinished {
            // A rest carries the number of the exercise after it; say so, so it doesn't read as one.
            Text(p.kind == .rest
                 ? "Rest · next: \(options.noun) \(p.exerciseNumber) of \(p.exerciseCount)"
                 : "\(options.noun) \(p.exerciseNumber) of \(p.exerciseCount)")
                .font(roomy ? .system(size: 14 * scale) : .caption)
                .foregroundStyle(.secondary)
        }

        howToCard(roomy: roomy, scale: scale)

        #if os(iOS)
        if isRunning {
            WatchMetricsSection(connectivityManager: connectivityManager, showsPanelWhenLive: false)
                .padding(.top, 4)
        }
        #endif
    }

    /// Instructions for the move on screen, or during a rest for the one after it. A rest has no
    /// video of its own, so its instructions bring the clip along (the roomy layout's Up Next card
    /// is already playing it).
    @ViewBuilder
    private func howToCard(roomy: Bool, scale: CGFloat) -> some View {
        if !p.isFinished, let step = p.videoStep, controller.plan.steps.indices.contains(step) {
            HowToCard(name: controller.plan.steps[step].name,
                      isUpcoming: p.isRestLike,
                      videoURL: p.isRestLike && !roomy ? controller.videoURL(forStep: step) : nil,
                      tint: options.tint,
                      scale: roomy ? scale : 1)
        }
    }

    private func controlButton(icon: String, label: String, color: Color, size: CGFloat, iconSize: CGFloat) -> some View {
        VStack {
            Image(systemName: icon).font(.system(size: iconSize))
            Text(label).font(.caption)
        }
        .frame(width: size, height: size)
        .background(color)
        .foregroundStyle(.white)
        .clipShape(Circle())
    }

    private func controlsBar(buttonSize: CGFloat, iconSize: CGFloat, verticalPadding: CGFloat) -> some View {
        VStack(spacing: 6) {
            // The intention nudge sits above the controls, so it never covers the video.
            if let banner = controller.intentionBanner, let intention = options.intention {
                IntentionBannerView(payload: banner, intentionColor: intention.bannerColor)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    .padding(.horizontal, 12)
            }
            #if os(iOS)
            if controller.stage == .ready {
                let message: String = {
                    if connectivityManager.isWatchReachable { return "You can also start from your Apple Watch" }
                    if connectivityManager.isWatchConnected { return "Watch Connected" }
                    return "Looking for Watch…"
                }()
                Label(message, systemImage: "applewatch")
                    .font(.caption)
                    .foregroundStyle(connectivityManager.isWatchReachable ? .secondary : .tertiary)
            }
            #endif
            HStack(spacing: 40) {
                if controller.stage == .ready {
                    Button { controller.startAfterCountdown() } label: {
                        controlButton(icon: "play.fill", label: "Start", color: options.tint, size: buttonSize, iconSize: iconSize)
                    }
                    .accessibilityIdentifier("session.start")
                } else if isRunning {
                    Button { controller.togglePause() } label: {
                        controlButton(icon: controller.isPaused ? "play.fill" : "pause.fill",
                                      label: controller.isPaused ? "Resume" : "Pause",
                                      color: .blue, size: buttonSize, iconSize: iconSize)
                    }
                    .accessibilityIdentifier("session.pause")
                    Button { controller.skip() } label: {
                        controlButton(icon: "forward.fill", label: "Skip", color: .orange, size: buttonSize, iconSize: iconSize)
                    }
                    .accessibilityIdentifier("session.skip")
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity)
        .background(.thinMaterial)
        .shadow(radius: 2)
        .padding(.horizontal)
    }

    // MARK: - Half-folded iPhone Duo

    /// The video on one side of the fold, the name, Up Next and controls on the other: above and
    /// below when the phone is folded like a laptop, side by side when it's folded like a book.
    @ViewBuilder
    private func foldedContent(in size: CGSize, fold: DisplayFold, isRegular: Bool,
                               @ViewBuilder controls: () -> some View) -> some View {
        let info = ScrollView {
            VStack(spacing: 12) { infoBlock(roomy: isRegular, scale: 1) }
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.horizontal)
        }
        .safeAreaInset(edge: .bottom) { controls() }

        if fold.runsAcross {
            VStack(spacing: 0) {
                videoBlock()
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity)
                    .frame(height: fold.frame.minY)
                Color.clear.frame(height: fold.frame.height)
                info.frame(height: size.height - fold.frame.maxY)
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                videoBlock()
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.leading)
                    .padding(.top, 8)
                    .frame(width: fold.frame.minX)
                Color.clear.frame(width: fold.frame.width)
                info.frame(width: size.width - fold.frame.maxX)
            }
        }
    }

    /// "Get Ready", 3, 2, 1. Kept to the video's side of the fold on a half-folded iPhone Duo.
    private func countdownOverlay(_ count: Int) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            GeometryReader { proxy in
                let fold = proxy.displayFold
                VStack(spacing: 16) {
                    Text("Get Ready").font(.title).fontWeight(.semibold).foregroundStyle(.white)
                    Text("\(count)")
                        .font(.system(size: 96, weight: .bold, design: .monospaced))
                        .foregroundStyle(options.tint)
                        .contentTransition(.numericText(countsDown: true))
                    Text("First up: \(p.title)")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(width: fold.map { $0.runsAcross ? proxy.size.width : $0.frame.minX } ?? proxy.size.width,
                       height: fold.map { $0.runsAcross ? $0.frame.minY : proxy.size.height } ?? proxy.size.height)
            }
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let isLandscape = proxy.size.width > proxy.size.height
                #if os(iOS)
                let isRegular = horizontalSizeClass == .regular
                let roomyScale = RoomyMetrics.scale(forHeight: proxy.size.height)
                #else
                let isRegular = false
                let roomyScale: CGFloat = 1
                #endif
                // A short, narrow screen — the Duo's outer display, an iPhone SE: controls a size down.
                let isCompactHeight = !isRegular && proxy.size.height < 720
                let spacing: CGFloat = isCompactHeight ? 8 : 12
                let buttonSize: CGFloat = isCompactHeight ? 64 : 80
                let iconSize: CGFloat = isCompactHeight ? 24 : 30
                let barPadding: CGFloat = isCompactHeight ? 8 : 12
                if let fold = proxy.displayFold {
                    foldedContent(in: proxy.size, fold: fold, isRegular: isRegular) {
                        controlsBar(buttonSize: buttonSize, iconSize: iconSize, verticalPadding: barPadding)
                    }
                } else if isRegular && isLandscape {
                    HStack(alignment: .top, spacing: 20) {
                        videoBlock()
                            .frame(width: proxy.size.width * 0.58)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        ScrollView {
                            VStack(spacing: spacing) { infoBlock(roomy: true, scale: roomyScale) }
                                .frame(maxWidth: .infinity, alignment: .top)
                                .padding(.vertical)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .safeAreaInset(edge: .bottom) { controlsBar(buttonSize: buttonSize, iconSize: iconSize, verticalPadding: barPadding) }
                } else {
                    ScrollView {
                        VStack(spacing: spacing) {
                            videoBlock()
                                .frame(maxHeight: proxy.size.height * (isLandscape ? 0.6 : 0.55))
                            VStack(spacing: isRegular ? spacing * roomyScale : spacing) {
                                infoBlock(roomy: isRegular, scale: roomyScale)
                            }
                            .frame(maxWidth: .infinity, alignment: .top)
                            .padding(.horizontal)
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                    .safeAreaInset(edge: .bottom) { controlsBar(buttonSize: buttonSize, iconSize: iconSize, verticalPadding: barPadding) }
                }
            }
            .navigationTitle(options.navigationTitle)
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        showingPlan = true
                    } label: {
                        Label("Plan", systemImage: "list.bullet")
                    }
                    .accessibilityIdentifier("session.plan")
                }
                ToolbarItem(placement: .primaryAction) {
                    if isRunning {
                        Button("Stop", role: .destructive) { showingStopConfirmation = true }
                    } else {
                        Button("Done") { controller.stop(); dismiss() }
                    }
                }
            }
            .confirmationDialog("Stop this session?", isPresented: $showingStopConfirmation, titleVisibility: .visible) {
                Button("Stop", role: .destructive) {
                    controller.stop()
                    dismiss()
                }
                Button("Keep Going", role: .cancel) { }
            } message: {
                Text("The time you've spent and the exercises you've completed will be saved to History.")
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.58), value: controller.intentionBanner)
            #if os(macOS)
            .frame(minWidth: 1000, minHeight: 720)
            #endif
        }
        .onAppear { controller.appear() }
        .onDisappear { controller.disappear() }
        .onChange(of: scenePhase) { _, phase in
            controller.scenePhaseChanged(active: phase == .active)
        }
        .onChange(of: controller.recap != nil) { _, finished in
            guard finished else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                recapIsFullScreen = horizontalSizeClass == .regular
                showingRecap = true
            }
        }
        #if os(iOS)
        .onChange(of: connectivityManager.watchRequestedStart) { _, requested in
            guard requested else { return }
            connectivityManager.watchRequestedStart = false
            controller.startAfterCountdown()
        }
        .onChange(of: connectivityManager.watchRequestedStop) { _, requested in
            guard requested else { return }
            connectivityManager.watchRequestedStop = false
            if isRunning { controller.stop(); dismiss() }
        }
        .onChange(of: connectivityManager.incomingWatchAnchor) { _, anchor in
            if let anchor { controller.adopt(anchor) }
        }
        #endif
        .overlay {
            if let count = countdownValue {
                countdownOverlay(count)
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showingPlan) {
            SessionPreviewView(plan: controller.plan,
                               currentStep: isRunning ? controller.engine?.current : nil,
                               tint: options.tint)
        }
        #if os(macOS)
        // The player is already a sheet here, and a second sheet on top of it isn't dependable on
        // the Mac, so the recap takes over the player's own content instead.
        .overlay {
            if showingRecap {
                recapView.background(.background)
            }
        }
        #else
        .sheet(isPresented: Binding(get: { showingRecap && !recapIsFullScreen }, set: { showingRecap = $0 })) {
            recapView
        }
        .fullScreenCover(isPresented: Binding(get: { showingRecap && recapIsFullScreen }, set: { showingRecap = $0 })) {
            recapView
        }
        #endif
    }

    @ViewBuilder
    private var recapView: some View {
        if let recap = controller.recap {
            WorkoutRecapView(
                completedExercises: recap.totals.completedExercises,
                totalExerciseTime: recap.totals.workSeconds,
                totalRestTime: recap.totals.restSeconds,
                totalCalories: controller.activeCalories,
                peakHeartRate: recap.peakHeartRate,
                averageHeartRate: recap.averageHeartRate,
                hrZoneDurations: controller.completedZoneDurations,
                intention: options.intention,
                selectedFocusAreas: options.focusAreas,
                title: options.completeTitle,
                trends: recap.trends,
                onDismiss: {
                    // Dismissing the player takes the recap it presented away in the same transition.
                    dismiss()
                }
            )
        }
    }
}
