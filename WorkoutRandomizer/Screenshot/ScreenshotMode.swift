//  ScreenshotMode.swift
//  Bodyweight WorkoutRandomizer
//
//  App Store capture mode (3.0). DEBUG builds only, and only active when the app is launched with
//  `-screenshotMode`; `-screenshotScene <name>` opens one scene directly so a UI test doesn't have
//  to tap through long flows. A normal launch never reaches any of this.
//
//  In this mode:
//   • No prompts: the tutorial, What's New, the video-mode prompt and Health access are skipped.
//   • The app's own data (history, saved routines, favourites, generator toggles) lives in a
//     scratch directory and a throwaway UserDefaults suite, seeded with fixed values.
//   • The catalog is pinned to the copy bundled in the app: no download.
//   • Every demo video a scene shows is downloaded first, and a scene only reports itself ready
//     (an invisible `screenshot.ready` element) once its video has a real frame, so a capture
//     never shows a spinner or a black frame.
//   • The workouts are hand-picked, not random, and the session starts from a chosen step and
//     elapsed time with no ticker, so countdowns hold still.
//
//  Scenes: generate, preview, player, rest, recap, history, exercises, timer, stretch, saved,
//  liveActivity.

#if DEBUG
import SwiftUI
import AVFoundation
import Observation
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

@MainActor
@Observable
final class ScreenshotMode {
    static let shared = ScreenshotMode()

    // MARK: Launch arguments

    nonisolated static let isActive: Bool = CommandLine.arguments.contains("-screenshotMode")

    /// The scene named by `-screenshotScene`, if any.
    nonisolated static let scene: String? = {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "-screenshotScene"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }()

    // MARK: Scratch storage

    private static let suiteName = "rocks.scruggsfam.productions.WorkoutRandomizer.screenshotMode"

    /// The defaults the app's own stores use in this mode, emptied on first use.
    static let defaults: UserDefaults = {
        let suite = UserDefaults(suiteName: suiteName) ?? .standard
        suite.removePersistentDomain(forName: suiteName)
        return suite
    }()

    /// Where history is kept in this mode, emptied on first use.
    static let directory: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenshotMode", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// `WorkoutHistoryStore.shared` reads this in place of Application Support.
    static var historyURL: URL { directory.appendingPathComponent("WorkoutHistory.json") }

    /// Unbuffered, so progress shows up when the output is redirected to a file.
    nonisolated static func log(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    // MARK: Readiness

    /// Every video a scene might show is on disk.
    private(set) var videosCached = false
    /// The scene's own content is on screen (set by the scene's hook).
    private(set) var sceneReady = false
    /// Videos that couldn't be fetched; a capture would be missing them, so say so loudly.
    private(set) var missingVideos: [String] = []

    var isReady: Bool { videosCached && sceneReady && missingVideos.isEmpty }

    /// Marks the scene ready after `delay` seconds, so views that load a still or two have time to.
    func markReady(after delay: Double = 1.0) {
        ScreenshotMode.log("[screenshot] markReady(after: \(delay))")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            sceneReady = true
            ScreenshotMode.log("[screenshot] scene ready")
        }
    }

    // MARK: Launch

    /// Called first thing at launch.
    static func prepare() {
        guard isActive else { return }
        overrideDefaults([
            // Skip the guide and What's New (a "seen" release newer than any real one).
            "lastSeenTutorialVersion": "99.0",
            "lastSeenTutorialBuild": 1,
            // No video-mode prompt; use a downloaded copy when there is one.
            "didPromptForVideoMode": true,
            "videoMode": VideoMode.downloadOnFirstLaunch.rawValue,
            // A demo age, so Settings has no "!" badge.
            "hrZone_manualAgeOverride": 35,
            // Silent: no tones or haptics.
            "enableSound_iOS_tv_vision": false,
            "enableSound_macOS": false,
            "enableHaptics_iOS_vision": false,
        ])
        #if os(iOS)
        UIView.setAnimationsEnabled(false)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        seedData()
        // Pyramid with warm-up and cool-down on, for the Timer scene (and a believable default).
        GeneratorSettings.shared.timerStyle = .pyramid
        Task { await shared.cacheVideos() }
    }

    /// Argument-domain values override @AppStorage and are never written to disk.
    private static func overrideDefaults(_ values: [String: Any]) {
        var domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        for (key, value) in values { domain[key] = value }
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    /// The tab each scene opens on.
    static var initialTab: RootTabView.AppTab? {
        switch scene {
        case "timer": return .timer
        case "exercises", "exerciseDetail": return .exercises
        case "saved", "history", "browse": return .saved
        case "generate", "generate_filters", "preview", "player", "rest", "recap", "stretch",
             "liveActivity", "lockscreen", "dynamicisland": return .generator
        default: return nil
        }
    }

    // MARK: Fixed workouts

    nonisolated static let fullTitle = "Cardio & Core Workout"

    /// Every catalog exercise by name (the bundled copy: the catalog is pinned in this mode).
    private static var catalog: [String: Exercise] {
        var result: [String: Exercise] = [:]
        for (_, byDifficulty) in ExerciseCatalog.shared.exercises {
            for (_, list) in byDifficulty { for exercise in list { result[exercise.name] = exercise } }
        }
        return result
    }

    private static func exercise(_ name: String) -> Exercise {
        catalog[name] ?? Exercise(name: name, videoPath: nil, equipment: ["None"])
    }

    /// Warm-up, two blocks, cool-down: for Preview, the generated list and the recap.
    static func fullDraft() -> WorkoutDraft {
        var slots: [DraftSlot] = []
        func add(_ name: String, _ seconds: Int, phase: SessionPhase = .main, round: String? = nil) {
            slots.append(DraftSlot(id: slots.count, exercise: exercise(name), phase: phase, baseDuration: seconds, roundLabel: round))
        }
        func rest(_ seconds: Int, phase: SessionPhase = .main, round: String? = nil) {
            slots.append(DraftSlot(id: slots.count, exercise: .rest(), phase: phase, baseDuration: seconds, roundLabel: round))
        }
        add("Arm Circles", 30, phase: .warmUp)
        add("Leg Swings", 30, phase: .warmUp)
        rest(10, phase: .warmUp)
        let b1 = "Block 1 of 2", b2 = "Block 2 of 2"
        add("Push-Ups", 30, round: b1);          rest(15, round: b1)
        add("Squat Jumps", 30, round: b1);       rest(15, round: b1)
        add("Mountain Climbers", 30, round: b1); rest(15, round: b1)
        add("Punching Skaters: Punch Across", 30, round: b2); rest(15, round: b2)
        add("Bicycle Crunches", 30, round: b2)
        add("Standing Quad Stretch", 30, phase: .coolDown)
        add("Child's Pose", 30, phase: .coolDown)
        return WorkoutDraft(slots: slots, style: .blocks)
    }

    /// Five moves, no warm-up or cool-down, so "Exercise 2 of 5" and "next: Exercise 3 of 5" read
    /// right in the player and rest scenes.
    static func fiveMoveDraft() -> WorkoutDraft {
        var slots: [DraftSlot] = []
        let names = ["Push-Ups", "Squat Jumps", "Mountain Climbers", "Punching Skaters: Punch Across", "Bicycle Crunches"]
        for (index, name) in names.enumerated() {
            slots.append(DraftSlot(id: slots.count, exercise: exercise(name), baseDuration: 30))
            if index < names.count - 1 {
                slots.append(DraftSlot(id: slots.count, exercise: .rest(), baseDuration: 15))
            }
        }
        return WorkoutDraft(slots: slots, style: .standard)
    }

    static func plan(for draft: WorkoutDraft, title: String = fullTitle) -> SessionPlan {
        PlanCompiler.compile(draft: draft, title: title, activityTypeRaw: nil)
    }

    /// The plan a session scene runs: the five-move one for the player and rest, the full one for
    /// the recap. The Live Activity shows the player's moment.
    static func sessionPlan() -> SessionPlan {
        switch scene {
        case "recap": return plan(for: fullDraft())
        default: return plan(for: fiveMoveDraft())
        }
    }

    /// Stretches for the Stretch scene (all in the bundled catalog).
    static let stretchNames = [
        "Cat-Cow Stretch", "World's Greatest Stretch", "Thread the Needle", "Seated Forward Fold",
        "Child's Pose", "Standing Quad Stretch",
    ]

    static func stretches() -> [Exercise] { stretchNames.map(exercise) }

    /// 3.1: the exerciseDetail scene searches the Exercises tab for this text, then opens this
    /// move's detail sheet (video, muscles and how-to steps).
    nonisolated static let detailSearchText = "push"
    nonisolated static let detailExerciseName = "Push-Ups"

    // MARK: Videos

    /// Every clip any scene can show: the fixed workouts, the stretches, and the Cardio filter.
    private var requiredVideoPaths: [String] {
        var paths = Set<String>()
        let draft = Self.fullDraft()
        for slot in draft.slots { if let p = slot.exercise.videoPath { paths.insert(p) } }
        for exercise in Self.stretches() { if let p = exercise.videoPath { paths.insert(p) } }
        // The exerciseDetail scene's sheet.
        if let p = Self.exercise(Self.detailExerciseName).videoPath { paths.insert(p) }
        if let cardio = ExerciseCatalog.shared.exercises["Cardio"] {
            for (_, list) in cardio { for exercise in list { if let p = exercise.videoPath { paths.insert(p) } } }
        }
        return paths.sorted()
    }

    /// Downloads the clips (a no-op for any already in the cache) and warms their stills.
    func cacheVideos() async {
        let paths = requiredVideoPaths
        let manager = VideoManager.shared
        manager.ensureCacheDirectory()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            manager.downloadAll(relativePaths: paths, progress: { _, _ in }, completion: { continuation.resume() })
        }
        missingVideos = paths.filter { !FileManager.default.fileExists(atPath: manager.localURL(forRelativePath: $0).path) }
        #if os(iOS)
        for path in paths where missingVideos.isEmpty {
            _ = await VideoThumbnails.shared.image(for: manager.localURL(forRelativePath: path))
        }
        #endif
        videosCached = true
        ScreenshotMode.log("[screenshot] videos cached; missing: \(missingVideos.count)")
    }

    /// Gives a loaded clip a real frame: wait until it's ready, show about a second in, and pause.
    func settle(player: AVPlayer, item: AVPlayerItem) {
        Task { @MainActor in
            var waited = 0.0
            while item.status != .readyToPlay && waited < 20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 0.1
            }
            await player.seek(to: CMTime(seconds: 1.0, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            player.pause()
            // The layer needs a moment to draw the frame it was just given.
            try? await Task.sleep(nanoseconds: 800_000_000)
            sceneReady = true
        }
    }

    // MARK: Reporting to the capture script

    /// A line the capture script reads from the app's output; flushed so it arrives at once.
    nonisolated static func emit(_ line: String) {
        print(line)
        fflush(stdout)
    }

    #if os(macOS)
    /// The Mac window, sized and placed so it captures at 2880 x 1800 px (16:10, so it fills the
    /// App Store frame), at the top left of a Retina display when one is connected.
    static func sizeMacWindow() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil }) else { return }
            window.setFrame(macCaptureFrame(for: window), display: true)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// The biggest App Store Mac size (16:10: 2880 x 1800, 2560 x 1600, 1440 x 900 or 1280 x 800 pixels)
    /// whose window fits the screen: a 2880 x 1800 capture needs a 1440 x 900-point window, which a
    /// display scaled to 1352 x 878 points (a 14" MacBook Pro set to larger text) can't show, so that
    /// display gets 2560 x 1600 (1280 x 800 points). A Retina display is used when one is connected.
    static func macCaptureFrame(for window: NSWindow) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.backingScaleFactor >= 2 }) ?? window.screen ?? NSScreen.main
        // Everything below the menu bar, the Dock's space included: the window may sit behind the Dock,
        // because the capture is of the window itself. Leaving the Dock's space out would make a
        // 1440 x 900-point window too tall for a 1512 x 982-point screen.
        let visible = screen.map { NSRect(x: $0.frame.minX, y: $0.frame.minY, width: $0.frame.width,
                                           height: $0.visibleFrame.maxY - $0.frame.minY) }
            ?? NSRect(x: 0, y: 0, width: 1512, height: 944)
        let scale = max(screen?.backingScaleFactor ?? 1, 1)
        let pixelSizes: [NSSize] = [NSSize(width: 2880, height: 1800), NSSize(width: 2560, height: 1600),
                                    NSSize(width: 1440, height: 900), NSSize(width: 1280, height: 800)]
        let size = pixelSizes.map { NSSize(width: $0.width / scale, height: $0.height / scale) }
            .first { $0.width <= visible.width && $0.height <= visible.height } ?? NSSize(width: 640, height: 400)
        return NSRect(x: visible.minX, y: visible.maxY - size.height, width: size.width, height: size.height)
    }

    /// The window as `screencapture -R x,y,w,h` wants it: points, origin at the top left of the main screen.
    private static func captureRect() -> String? {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil }),
              let mainScreen = NSScreen.screens.first else { return nil }
        let f = window.frame
        return "\(Int(f.minX)),\(Int(mainScreen.frame.maxY - f.maxY)),\(Int(f.width)),\(Int(f.height))"
    }
    #endif

    /// Called once when the scene is ready: tells the script (and on the Mac, where the window is).
    static func reportReady() {
        #if os(macOS)
        if let rect = captureRect() { emit("WORKOUTRANDOMIZER_CAPTURE_RECT=\(rect)") }
        // The window's number, for `screencapture -l`, which saves the window at full Retina
        // resolution (a region capture with -R can come out at one pixel per point).
        if let window = NSApp.windows.first(where: { $0.isVisible && $0.sheetParent == nil }) {
            emit("WORKOUTRANDOMIZER_WINDOW_ID=\(window.windowNumber)")
        }
        #endif
        emit("WORKOUTRANDOMIZER_READY=1")
        #if os(iOS)
        // The Dynamic Island shows over the Home Screen, so once it has reported the app steps aside.
        if scene == "dynamicisland" {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 800_000_000)
                UIControl().sendAction(#selector(URLSessionTask.suspend), to: UIApplication.shared, for: nil)
            }
        }
        #endif
    }

    // MARK: Live stats

    /// 142 bpm in zone 3 with 186 active calories, through the same properties the Watch's
    /// messages fill in, and zone times for the recap.
    static func applyLiveMetrics() {
        #if os(iOS)
        let watch = WorkoutConnectivityManager.shared
        watch.mirroredSessionStateChanged(active: true)
        watch.heartRate = 142
        watch.activeCalories = 186
        watch.watchZoneIndex = 2
        watch.completedZoneDurations = [
            ("Zone 1", 55), ("Zone 2", 190), ("Zone 3", 420), ("Zone 4", 160), ("Zone 5", 35),
        ]
        #endif
    }

    // MARK: Seeded data

    private static func seedData() {
        let defaults = Self.defaults
        let encoder = JSONEncoder()

        // Generator toggles, read by GeneratorSettings when it's first used.
        defaults.set(true, forKey: "addWarmUp")
        defaults.set(true, forKey: "addCoolDown")

        // Favourites.
        let favourites: Set<String> = [
            "Punching Skaters: Punch Across", "Punching Skaters: Punch Up, Punch Down", "Punching Skaters: 4 Corners",
            "Fast Feet Punches", "Squat Jumps", "Push-Ups",
            "Mountain Climbers", "Child's Pose", "Cat-Cow Stretch",
        ]
        if let data = try? encoder.encode(favourites) { defaults.set(data, forKey: "favoriteExerciseNames_v1") }

        // Two of the user's own routines, in a folder.
        if let data = try? encoder.encode(userRoutines()) { defaults.set(data, forKey: "userSavedRoutines_v1") }

        // About nine finished workouts over three weeks, one of them stopped early.
        try? WorkoutHistory.save(historyEntries(), to: historyURL)
    }

    private static func userRoutines() -> [SavedWorkoutRoutine] {
        [
            SavedWorkoutRoutine(
                name: "Morning",
                routineDescription: "A quick wake-up: mobility first, then a few easy moves.",
                source: "My routine", sourceURL: "",
                exercises: [
                    SavedRoutineExercise(name: "Arm Circles", duration: 30, restDuration: 5, moveType: .move),
                    SavedRoutineExercise(name: "Leg Swings", duration: 30, restDuration: 5, singleSided: true, moveType: .move),
                    SavedRoutineExercise(name: "Cat-Cow Stretch", duration: 30, restDuration: 5, moveType: .move),
                    SavedRoutineExercise(name: "Child's Pose", duration: 30, moveType: .hold),
                ],
                accentColorName: "orange", systemImage: "sunrise.fill",
                category: "My Routines", kind: .workout),
            SavedWorkoutRoutine(
                name: "Leg Day",
                routineDescription: "Jumps and holds for the legs, no equipment.",
                source: "My routine", sourceURL: "",
                exercises: [
                    SavedRoutineExercise(name: "Squat Jumps", duration: 40, restDuration: 20, moveType: .move),
                    SavedRoutineExercise(name: "Mountain Climbers", duration: 40, restDuration: 20, moveType: .move),
                    SavedRoutineExercise(name: "Standing Quad Stretch", duration: 30, restDuration: 0, singleSided: true, moveType: .hold),
                ],
                accentColorName: "green", systemImage: "figure.run",
                category: "My Routines", kind: .workout),
        ]
    }

    /// Nine sessions: two this week, four last week, three the week before, so the streak reads 3.
    private static func historyEntries() -> [WorkoutHistoryEntry] {
        let calendar = Calendar.current
        let now = Date()
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now.addingTimeInterval(-3 * 86_400)
        func day(_ weeksAgo: Int, _ days: Int, hour: Int) -> Date {
            let base = calendar.date(byAdding: .day, value: days - 7 * weeksAgo, to: weekStart) ?? weekStart
            return calendar.date(bySettingHour: hour, minute: 15, second: 0, of: base) ?? base
        }
        // This week's sessions are placed before now whatever day it is.
        // Sensible times of day where the clock allows: this morning or midday, and the day before.
        let hour = calendar.component(.hour, from: now)
        let recent: Date = {
            let morning = calendar.date(bySettingHour: hour >= 14 ? 12 : 7, minute: 30, second: 0, of: now) ?? now
            return (hour >= 9 && morning < now.addingTimeInterval(-1_800)) ? morning : now.addingTimeInterval(-2 * 3_600)
        }()
        let earlier: Date = {
            let before = calendar.date(byAdding: .day, value: -1, to: recent) ?? recent.addingTimeInterval(-86_400)
            return before >= weekStart ? before : max(weekStart.addingTimeInterval(1_800), recent.addingTimeInterval(-10_800))
        }()

        func entry(_ date: Date, _ title: String, _ kind: SessionKind, work: Int, rest: Int, _ exercises: [String],
                   hr: Double? = nil, stopped: Bool = false) -> WorkoutHistoryEntry {
            WorkoutHistoryEntry(date: date, title: title, kind: kind, workSeconds: work, restSeconds: rest,
                                exercises: exercises, averageHeartRate: hr, peakHeartRate: hr.map { $0 + 24 },
                                stoppedEarly: stopped ? true : nil)
        }
        let cardio = ["Squat Jumps", "Mountain Climbers", "Push-Ups", "Bicycle Crunches", "Punching Skaters: Punch Across"]
        let stretch = ["Cat-Cow Stretch", "World's Greatest Stretch", "Thread the Needle", "Seated Forward Fold"]
        return [
            entry(recent, fullTitle, .generated, work: 600, rest: 180, cardio + ["Arm Circles", "Leg Swings"], hr: 141),
            entry(earlier, "Morning Stretches", .stretch, work: 480, rest: 60, stretch, hr: 96),
            entry(day(1, 5, hour: 18), fullTitle, .generated, work: 540, rest: 170, cardio, hr: 138),
            entry(day(1, 3, hour: 7), "5 Stretches Every Morning", .stretch, work: 300, rest: 30, Array(stretch.prefix(3)), hr: 92),
            entry(day(1, 2, hour: 17), "10 Minute Ab Workout", .routine, work: 240, rest: 90, ["Crescent Tucks", "Swipers", "Side Cycles"], hr: 129, stopped: true),
            entry(day(1, 0, hour: 12), "Legs & Glutes Workout", .generated, work: 660, rest: 210, ["Squat Jumps", "Glute Bridges", "Lunges", "Wall Sit"], hr: 135),
            entry(day(2, 5, hour: 19), "Chest & Triceps Workout", .generated, work: 600, rest: 180, ["Push-Ups", "Decline Push-Ups", "Diamond Push-Ups"], hr: 132),
            entry(day(2, 3, hour: 8), "Morning Stretches", .stretch, work: 420, rest: 60, stretch, hr: 94),
            entry(day(2, 1, hour: 18), "Cardio & Legs Workout", .generated, work: 720, rest: 200, cardio, hr: 146),
        ]
    }
}

// MARK: - Opening History directly

/// The Saved tab's stack, opened onto History for the `history` scene, or Browse Routines for the
/// `browse` scene (so no tap is needed, on iOS or the Mac).
struct ScreenshotSavedStack<Root: View>: View {
    @State private var path: [String] = []
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $path) {
            root().navigationDestination(for: String.self) { screen in
                if screen == "browse" { BrowseRoutinesView() } else { HistoryView() }
            }
        }
        // Pushed once the tab is up, not at creation: a path filled in at launch left the Mac
        // without a window.
        .onAppear {
            guard ScreenshotMode.isActive, let scene = ScreenshotMode.scene, ["history", "browse"].contains(scene) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { path = [scene] }
        }
    }
}

// MARK: - Chrome

/// An invisible element the UI test waits for, and an error marker if a scene can't be shown right.
struct ScreenshotReadyMarker: View {
    private let shot = ScreenshotMode.shared

    var body: some View {
        ZStack {
            if shot.isReady {
                Rectangle().fill(Color.clear).frame(width: 2, height: 2)
                    .accessibilityElement().accessibilityLabel("ready")
                    .accessibilityIdentifier("screenshot.ready")
            } else if !shot.missingVideos.isEmpty {
                Text("Missing videos: \(shot.missingVideos.joined(separator: ", "))")
                    .font(.system(size: 1)).foregroundStyle(.clear)
                    .accessibilityIdentifier("screenshot.error")
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    /// Screenshot mode's root treatment: no animation, the readiness marker, and telling the capture
    /// script when the scene is ready.
    func screenshotModeChrome() -> some View {
        self
            .transaction { if ScreenshotMode.isActive { $0.animation = nil } }
            .overlay(alignment: .topLeading) { if ScreenshotMode.isActive { ScreenshotReadyMarker() } }
            #if os(macOS)
            .onAppear { if ScreenshotMode.isActive { ScreenshotMode.sizeMacWindow() } }
            #endif
            .onChange(of: ScreenshotMode.shared.isReady) { _, ready in
                if ready && ScreenshotMode.isActive { ScreenshotMode.reportReady() }
            }
    }
}

#endif
