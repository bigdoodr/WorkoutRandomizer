//  WorkoutGeneratorView.swift
//  Bodyweight WorkoutRandomizer
//
//  The main generator screen: focus/equipment/difficulty selection, timing config, and routine generation.
//  Extracted from WorkoutRandomizer.swift — no behaviour change.

import SwiftUI
import FitnessData
internal import UniformTypeIdentifiers
import Observation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(AVKit)
import AVKit
#endif
#if canImport(HealthKit)
import HealthKit
#endif
#if os(macOS)
import AppKit
#endif

struct WorkoutGeneratorView: View {
    /// Opens the Timer tab. Supplied by the tab container; the summary row calls it.
    var onOpenTimer: (() -> Void)? = nil
    /// Opens the Build Your Own sheet, where the My List exercises are edited.
    var onEditList: (() -> Void)? = nil

    /// Timer style, durations, rest and warm-up/cool-down — edited in the Timer tab.
    @State private var settings = GeneratorSettings.shared
    /// The exercises queued for Build Your Own — the "My List" source.
    @State private var queue = RoutineBuilderQueue.shared

    /// The focus areas that actually apply: the chips only matter for the Random source, so a
    /// stale selection can't leak into a My List workout's warm-up, name, or Health type.
    private var activeFocusAreas: Set<String> {
        settings.source == .myList ? [] : selectedFocusAreas
    }

    @State private var selectedFocusAreas: Set<String> = []
    @State private var selectedDifficulties: Set<String> = ["Beginner", "Medium", "Hard", "Expert/Advanced"]
    /// The generated workout: what the preview lists, Custom Timers edits, Save saves and Start runs.
    @State private var draft: WorkoutDraft?
    /// Difficulty of every exercise by name, looked up once per generated workout.
    @State private var difficultyByName: [String: String] = [:]
    /// The row a dragged exercise is over.
    @State private var dropTargetID: Int?
    @State private var showingPreview = false
    @State private var showingWorkout = false
    /// Whether the running player was presented full screen. Decided once, when the workout
    /// starts, and never re-evaluated: folding or unfolding a dual-screen iPhone mid-workout
    /// changes the size class, and switching between sheet and cover would rebuild the player
    /// and reset the session.
    @State private var playerIsFullScreen = false
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif
    @State private var isGenerating = false
    @State private var scrollToGeneratedToken = UUID()

    // Feedback settings — @AppStorage, not @State, so they survive a launch. Same keys as
    // SettingsView, which is how a change made there reaches the player.
    @AppStorage("enableSound_iOS_tv_vision") private var enableSound_iOS_tv_vision = true
    @AppStorage("enableHaptics_iOS_vision") private var enableHaptics_iOS_vision = true
    @AppStorage("enableSound_macOS") private var enableSound_macOS = true
    
    @State private var selectedEquipment: Set<String> = [WorkoutEquipment.none]
    @State private var selectedIntention: WorkoutIntention = .generalFitness
    /// Last app version the user was walked through. Empty means never — which covers a fresh
    /// install *and* anyone arriving from a build that predates this tracking, so every 1.x
    /// user gets the full 2.0 tour.
    @AppStorage("lastSeenTutorialVersion") private var lastSeenTutorialVersion = ""
    @AppStorage("lastSeenTutorialBuild") private var lastSeenTutorialBuild = 0
    /// The guide and the intention explainer share one presentation. They used to be independent
    /// `.sheet` modifiers, and on a first launch the video-mode dialog and the guide both went up
    /// in the same pass — SwiftUI presented one, silently swallowed the other, and then refused
    /// every later sheet ("only presenting a single sheet is supported").
    @State private var activeSheet: ActiveSheet? = nil
    /// The launch-time decision runs once, not on every return to this tab.
    @State private var didEvaluateGuide = false

    private enum ActiveSheet: Identifiable, Equatable {
        case guide(TutorialView.Mode)
        case intentionInfo
        /// Name-and-folder prompt for this routine. The routine travels inside the case so the
        /// sheet's content never depends on a second piece of state being set in time — reading
        /// separate state from the sheet closure showed a blank sheet on the first tap.
        case saveRoutine(SavedWorkoutRoutine)

        var id: String {
            switch self {
            case .guide(let mode): return "guide-\(mode.id)"
            case .intentionInfo: return "intentionInfo"
            case .saveRoutine: return "saveRoutine"
            }
        }

        static func == (lhs: ActiveSheet, rhs: ActiveSheet) -> Bool { lhs.id == rhs.id }
    }
    /// Where the last save landed, for the confirmation message.
    @State private var savedFolderName = ""
    @State private var confirmSaveAfterDismiss = false
    @State private var customExerciseStore = CustomExerciseStore.shared
    @State private var favorites = FavoritesStore.shared
    @State private var favoritesOnly = false
    @State private var showCustomTimers = false
    @State private var showSaveConfirmation = false
    /// Routine indices where each ladder round begins; empty for non-ladder styles.

    @StateObject private var videoManager = VideoManager.shared
    @State private var catalog = ExerciseCatalog.shared
    @State private var hrZones = HRZoneSettings.shared
    @AppStorage("videoMode") private var videoModeRaw: String = VideoMode.stream.rawValue
    @State private var showVideoModePrompt = false
    @State private var downloadProgress: (completed: Int, total: Int)? = nil
    
    var focusAreas: [String] { catalog.focusAreas }
    var difficulties: [String] { catalog.difficulties }
    var exercises: [String: [String: [Exercise]]] { catalog.exercises }
    private var equipmentOptions: [WorkoutEquipment] {
        let areas = exercises
        return WorkoutEquipment.options(for: workoutFocusAreas.flatMap { areas[$0]?.values.flatMap { $0 } ?? [] })
    }

    private static let stretchKeywords = ["Stretch", "Recovery", "Cool Down", "Warm-Up"]
    var workoutFocusAreas: [String] {
        focusAreas.filter { area in
            !Self.stretchKeywords.contains { area.contains($0) }
        }
    }

    private struct QuickFilter {
        let label: String
        let icon: String
        let keywordsAny: [String]
        let keywordsExclude: [String]
        let color: Color
        func areas(_ all: [String]) -> Set<String> {
            Set(all.filter { a in
                let lower = a.lowercased()
                return keywordsAny.contains { lower.contains($0) }
                    && !keywordsExclude.contains { lower.contains($0) }
            })
        }
    }

    private var quickFilters: [QuickFilter] {
        [
            // "All" matched via special-case toggle logic
            QuickFilter(label: "All", icon: "figure.mixed.cardio",
                        keywordsAny: workoutFocusAreas.map { $0.lowercased() }, keywordsExclude: [], color: .blue),
            // Selects the dedicated "Cardio" focus area; generateWorkout() also folds in
            // exercises cross-tagged additionalCategories: ["Cardio"] from other areas.
            QuickFilter(label: "Cardio", icon: "heart.fill",
                        keywordsAny: ["cardio"], keywordsExclude: [], color: .red),
            QuickFilter(label: "Core", icon: "figure.core.training",
                        keywordsAny: ["core"], keywordsExclude: [], color: .orange),
            QuickFilter(label: "Upper", icon: "figure.arms.open",
                        keywordsAny: ["upper", "arm", "shoulder", "chest", "back", "tricep", "bicep"], keywordsExclude: [], color: .purple),
            QuickFilter(label: "Lower", icon: "figure.walk",
                        keywordsAny: ["leg", "lower", "glute", "squat", "hip"], keywordsExclude: [], color: .green),
        ]
    }

    private func isFilterActive(_ filter: QuickFilter) -> Bool {
        let areas = filter.areas(workoutFocusAreas)
        if filter.label == "All" { return selectedFocusAreas.count == workoutFocusAreas.count }
        return !areas.isEmpty && areas.isSubset(of: selectedFocusAreas)
    }

    private func toggleFilter(_ filter: QuickFilter) {
        let areas = filter.areas(workoutFocusAreas)
        if filter.label == "All" {
            selectedFocusAreas = selectedFocusAreas.count == workoutFocusAreas.count
                ? [] : Set(workoutFocusAreas)
        } else if areas.isSubset(of: selectedFocusAreas) {
            selectedFocusAreas.subtract(areas)
        } else {
            selectedFocusAreas.formUnion(areas)
        }
    }

    @ViewBuilder
    private var focusAreaFilterRow: some View {
        OverflowScrollRow(items: quickFilters) { filter in
            Button { toggleFilter(filter) } label: {
                HStack(spacing: 5) {
                    Image(systemName: filter.icon)
                    Text(filter.label)
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isFilterActive(filter) ? filter.color : Color.gray.opacity(0.15))
                .foregroundStyle(isFilterActive(filter) ? .white : .primary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var difficultyFilterRow: some View {
        OverflowScrollRow(items: difficulties) { level in
            Button {
                if selectedDifficulties.contains(level) {
                    selectedDifficulties.remove(level)
                } else {
                    selectedDifficulties.insert(level)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: difficultyIcon(level))
                    Text(level)
                }
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selectedDifficulties.contains(level) ? Color.blue : Color.gray.opacity(0.15))
                .foregroundStyle(selectedDifficulties.contains(level) ? .white : .primary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// As many equal columns as fit: four on an iPhone, so eight buttons take two rows.
    private var equipmentGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 10)], spacing: 10) {
            ForEach(equipmentOptions) { item in
                let isSelected = selectedEquipment.contains(item.id)
                Button {
                    if isSelected {
                        selectedEquipment.remove(item.id)
                    } else {
                        selectedEquipment.insert(item.id)
                    }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.title2)
                            .frame(minHeight: 28)
                        Text(item.title)
                            .font(.caption2)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .padding(.horizontal, 4)
                    .background(isSelected ? Color.blue : Color.gray.opacity(0.1))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var generateButtonIsReady: Bool {
        switch settings.source {
        case .random: return !selectedFocusAreas.isEmpty && !selectedDifficulties.isEmpty
        case .myList: return !queue.items.isEmpty
        }
    }

    private func difficultyIcon(_ level: String) -> String {
        switch level {
        case "Beginner": return "1.circle.fill"
        case "Medium": return "2.circle.fill"
        case "Hard": return "3.circle.fill"
        case "Expert/Advanced": return "4.circle.fill"
        default: return "circle.fill"
        }
    }

    // The timing choices live in GeneratorSettings (edited from the Timer tab). These forward to
    // it under the names this file already used, so generation logic below reads as before.
    private var totalDuration: Int { get { settings.totalDuration } nonmutating set { settings.totalDuration = newValue } }
    private var exerciseDuration: Int { get { settings.exerciseDuration } nonmutating set { settings.exerciseDuration = newValue } }
    private var restDuration: Int { get { settings.restDuration } nonmutating set { settings.restDuration = newValue } }
    private var restLinkedToWork: Bool { get { settings.restLinkedToWork } nonmutating set { settings.restLinkedToWork = newValue } }
    private var restEvery: Int { get { settings.restEvery } nonmutating set { settings.restEvery = newValue } }
    private var shuffleExerciseTime: Bool { get { settings.shuffleExerciseTime } nonmutating set { settings.shuffleExerciseTime = newValue } }
    private var timerStyle: TimerStyle { get { settings.timerStyle } nonmutating set { settings.timerStyle = newValue } }
    private var blocksCount: Int { get { settings.blocksCount } nonmutating set { settings.blocksCount = newValue } }
    private var exercisesPerBlock: Int { get { settings.exercisesPerBlock } nonmutating set { settings.exercisesPerBlock = newValue } }
    private var blockDurations: [Int] { get { settings.blockDurations } nonmutating set { settings.blockDurations = newValue } }
    private var blocksTotalSets: Int { get { settings.blocksTotalSets } nonmutating set { settings.blocksTotalSets = newValue } }
    private var shuffleBlockSets: Bool { settings.shuffleBlockSets }
    private var shufflePyramidOrder: Bool { settings.shufflePyramidOrder }
    private var addWarmUp: Bool { settings.addWarmUp }
    private var addCoolDown: Bool { settings.addCoolDown }
    private var effectiveRestDuration: Int { settings.effectiveRestDuration }
    private var effectiveBlocksCycleRest: Int { settings.effectiveBlocksCycleRest }
    private var warmUpSummary: String { settings.warmUpSummary }
    private var coolDownSummary: String { settings.coolDownSummary }
    private var pyramidPlan: WorkoutTiming.PyramidPlan { settings.pyramidPlan }
    private func formatBlockTime(_ seconds: Int) -> String { settings.formatBlockTime(seconds) }


    /// The My List card: what's queued, how it will be used, and a shortcut to edit it.
    @ViewBuilder
    private var myListSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("My List")
                    .font(.title2)
                    .fontWeight(.semibold)
                Spacer()
                Button("Edit List") { onEditList?() }
                    .font(.subheadline)
            }

            if queue.items.isEmpty {
                Text("Nothing here yet. Swipe exercises in the Exercises tab to add them, or tap Edit List.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                let names = queue.items.map(\.name)
                Text("\(names.count) exercise\(names.count == 1 ? "" : "s"): \(names.prefix(3).joined(separator: ", "))\(names.count > 3 ? "…" : "")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Picker("How to use the list", selection: $settings.listMode) {
                ForEach(ListMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(!settings.performAllAvailable)

            if !settings.performAllAvailable {
                Text("Pyramid sets how many exercises it needs from the Total Duration, so your list is used as a pool to draw from.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if settings.listMode == .performAll {
                Text(performAllCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Shuffle order", isOn: $settings.shuffleListOrder)
                    .font(.subheadline)
            } else {
                Text("Fills the chosen length by drawing from your list, repeating exercises if needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(.gray.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .id("myListSection")
    }

    private var performAllCaption: String {
        switch timerStyle {
        case .blocks:
            return "Uses your list in order for each cycle: \(blocksCount * exercisesPerBlock) exercise slots per cycle, cycling back to the start if the list is shorter."
        case .addOn, .addOnTakeAway:
            return "Builds the ladder from your list in order, up to 10 exercises."
        default:
            return "Does every exercise in your list once, in order. The total length follows the list."
        }
    }

    /// One line describing the timer that will be applied, shown on the summary row.
    private var timerSummary: String {
        var parts = [timerStyle.shortLabel]
        switch timerStyle {
        case .blocks:
            parts.append("\(blocksCount) blocks × \(exercisesPerBlock)")
            parts.append("\(blocksTotalSets) cycle\(blocksTotalSets == 1 ? "" : "s")")
            parts.append(formatBlockTime(settings.blocksTotalSeconds))
        case .pyramid:
            parts.append("\(totalDuration) min")
        case .standard:
            parts.append("\(totalDuration) min")
            if shuffleExerciseTime {
                parts.append(restLinkedToWork ? "shuffled work, rest ½ of work" : "shuffled work, \(effectiveRestDuration)s rest")
            } else {
                parts.append("\(exerciseDuration)s work / \(settings.restBreakDuration)s rest")
            }
        case .addOn, .addOnTakeAway:
            parts.append("\(totalDuration) min")
            parts.append("\(exerciseDuration)s work / \(effectiveRestDuration)s rest")
        }
        if addWarmUp { parts.append("warm-up") }
        if addCoolDown { parts.append("cool-down") }
        return parts.joined(separator: " · ")
    }
    
    var body: some View {
        // The enclosing NavigationStack (and the title) live in GenerateHubView, which switches
        // between this and the stretch generator.
        Group {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {


                        // Source — Random draws from the focus areas below; My List uses the exercises
                        // queued in Build Your Own, with the timer style applied to them.
                        Picker("Source", selection: $settings.source) {
                            ForEach(GenerationSource.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)

                        if settings.source == .myList {
                            myListSection
                        }

                        if settings.source == .random {
                            // Focus Areas
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Focus Areas")
                                    .font(.title2)
                                    .fontWeight(.semibold)

                                // Quick filters — multi-select: tap to toggle each group
                                focusAreaFilterRow

                            }
                            .id("focusAreasSection")

                            // Equipment Available
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Equipment Available")
                                    .font(.title2)
                                    .fontWeight(.semibold)

                                equipmentGrid
                            }

                            // Difficulty — multi-select: tap to toggle each level
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Difficulty")
                                    .font(.title2)
                                    .fontWeight(.semibold)

                                difficultyFilterRow
                            }
                            .id("difficultySection")

                            // Favorites — restrict the pool to starred exercises only
                            if !favorites.names.isEmpty {
                                Toggle(isOn: $favoritesOnly) {
                                    HStack(spacing: 8) {
                                        Image(systemName: favoritesOnly ? "star.fill" : "star")
                                            .foregroundStyle(.yellow)
                                            .frame(width: 22)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Favorites Only")
                                                .font(.subheadline)
                                                .fontWeight(.medium)
                                            Text("Only use exercises you've starred on the Exercises tab")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .toggleStyle(.switch)
                            }
                        }

                        // Intention — single-select icon chips
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 6) {
                                Text("Intention")
                                    .font(.title2)
                                    .fontWeight(.semibold)
                                Button {
                                    activeSheet = .intentionInfo
                                } label: {
                                    Image(systemName: "info.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }

                            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 2), spacing: 10) {
                                ForEach(WorkoutIntention.allCases) { intent in
                                    Button { selectedIntention = intent } label: {
                                        VStack(spacing: 6) {
                                            Image(systemName: intent.icon)
                                                .font(.title2)
                                            Text(intent.rawValue)
                                                .font(.caption)
                                                .multilineTextAlignment(.center)
                                                .lineLimit(2)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(selectedIntention == intent ? intent.bannerColor : Color.gray.opacity(0.1))
                                        .foregroundStyle(selectedIntention == intent ? .white : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // Timer summary — style and lengths are set in the Timer tab; this is just a
                        // reminder of what will be applied, and a shortcut there.
                        Button { onOpenTimer?() } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Timer")
                                        .font(.title2)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(.primary)
                                    Text(timerSummary)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(.gray.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)



                        // Generate Button
                        Button {
                            if settings.source == .myList && queue.items.isEmpty {
                                withAnimation { proxy.scrollTo("myListSection", anchor: .top) }
                            } else if settings.source == .random && selectedFocusAreas.isEmpty {
                                withAnimation { proxy.scrollTo("focusAreasSection", anchor: .top) }
                            } else if settings.source == .random && selectedDifficulties.isEmpty {
                                withAnimation { proxy.scrollTo("difficultySection", anchor: .top) }
                            } else {
                                generateWorkout()
                                // Attempt to auto-scroll to the generated section after state updates
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    withAnimation {
                                        proxy.scrollTo(scrollToGeneratedToken, anchor: .top)
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                if isGenerating {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                    Text("Generating workout...")
                                } else if settings.source == .myList && queue.items.isEmpty {
                                    Text("Add exercises to My List first")
                                } else if settings.source == .random && selectedFocusAreas.isEmpty {
                                    Text("Focus Area(s) must be selected")
                                } else if settings.source == .random && selectedDifficulties.isEmpty {
                                    Text("Difficulty must be selected")
                                } else {
                                    Text("Generate Workout")
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(generateButtonIsReady ? Color.blue : Color.gray.opacity(0.3))
                            .foregroundStyle(generateButtonIsReady ? .white : .secondary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(isGenerating)
                        
                        if draft != nil {
                            Text("Workout generated below")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        
                        // Generated Routine
                        if let draft {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Generated Routine")
                                        .font(.title2)
                                        .fontWeight(.semibold)
                                    Spacer()
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            showCustomTimers.toggle()
                                            if !showCustomTimers { self.draft?.clearOverrides() }
                                        }
                                    } label: {
                                            Label(showCustomTimers ? "Timers On" : "Custom Timers",
                                                  systemImage: showCustomTimers ? "timer.circle.fill" : "timer.circle")
                                                .font(.caption)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(showCustomTimers ? Color.blue : Color.gray.opacity(0.15))
                                                .foregroundStyle(showCustomTimers ? .white : .primary)
                                                .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }

                                Text("\(SessionFormat.duration(draft.totalSeconds)) · \(draft.slots.filter { !$0.isRest }.count) moves")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)

                                if draft.slots.contains(where: isTooLong) {
                                    Label("Marked exercises are tough to keep up for this long. Shorten them with Custom Timers, or delete them.",
                                          systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                if draft.allowsReordering {
                                    Text("Drag an exercise to reorder. Rests stay in place.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(draft.slots.enumerated()), id: \.element.id) { index, slot in
                                        HStack {
                                            Text("\(index + 1).")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .frame(width: 30, alignment: .leading)
                                            Text(slot.displayName)
                                                .font(.subheadline)
                                                .foregroundStyle(slot.isRest ? .secondary : .primary)
                                            if isTooLong(slot) {
                                                Image(systemName: "exclamationmark.triangle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.orange)
                                                    .accessibilityLabel("Long for its difficulty")
                                            }
                                            Spacer()
                                            if showCustomTimers {
                                                HStack(spacing: 4) {
                                                    Text("\(slot.duration)s")
                                                        .font(.caption)
                                                        .foregroundStyle(slot.isRest ? .blue : .secondary)
                                                        .frame(minWidth: 32, alignment: .trailing)
                                                    Stepper(
                                                        value: Binding(
                                                            get: { slot.duration },
                                                            set: { self.draft?.setDuration($0, forSlot: slot.id) }
                                                        ),
                                                        in: 5...300, step: 5
                                                    ) { EmptyView() }
                                                    .labelsHidden()
                                                }
                                            }

                                            // Reorder/delete — disabled for ladder styles (Add-On,
                                            // Add-On + Take Away), whose round structure is derived
                                            // from the generated sequence itself. Durations stay
                                            // with their slot when it moves (3.0).
                                            if draft.allowsReordering {
                                                HStack(spacing: 10) {
                                                    Button {
                                                        self.draft?.move(at: index, by: -1)
                                                        self.draft?.collapseRests()
                                                    } label: {
                                                        Image(systemName: "chevron.up")
                                                    }
                                                    .disabled(index == 0)

                                                    Button {
                                                        self.draft?.move(at: index, by: 1)
                                                        self.draft?.collapseRests()
                                                    } label: {
                                                        Image(systemName: "chevron.down")
                                                    }
                                                    .disabled(index == draft.slots.count - 1)

                                                    Button(role: .destructive) {
                                                        self.draft?.delete(at: index)
                                                        self.draft?.collapseRests()
                                                    } label: {
                                                        Image(systemName: "trash")
                                                    }
                                                }
                                                .font(.caption)
                                                .buttonStyle(.plain)
                                                .foregroundStyle(.secondary)
                                                .padding(.leading, 6)
                                            }
                                        }
                                        .padding(.vertical, 2)
                                        .modifier(DraggableSlotRow(slot: slot, isEnabled: draft.allowsReordering,
                                                                   dropTargetID: $dropTargetID) { id in
                                            withAnimation { self.draft?.moveExercise(id, onto: slot.id) ?? false }
                                        })
                                    }
                                }
                                .padding()
                                .background(.gray.opacity(0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                
                                VStack(spacing: 8) {
                                    HStack(spacing: 8) {
                                        Button {
                                            showingPreview = true
                                        } label: {
                                            HStack {
                                                Image(systemName: "list.bullet.rectangle")
                                                Text("Preview")
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding()
                                            .background(Color.gray.opacity(0.15))
                                            .foregroundStyle(.primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                        }
                                        .accessibilityIdentifier("generator.preview")

                                        Button {
                                            startWorkout()
                                        } label: {
                                            HStack {
                                                Image(systemName: "play.fill")
                                                Text("Start Workout")
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding()
                                            .background(.green)
                                            .foregroundStyle(.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                        }
                                        .accessibilityIdentifier("generator.start")
                                    }

                                    // Export and Import live in the Saved tab now: save a routine
                                    // here, then export it from there.
                                    Button {
                                        saveGeneratedRoutine()
                                    } label: {
                                        HStack {
                                            Image(systemName: "bookmark.fill")
                                            Text("Save")
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(.purple)
                                        .foregroundStyle(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            }
                            .id(scrollToGeneratedToken)
                        }
                    }
                    .padding()
                }
                #if DEBUG
                // Screenshot mode: scroll to the generated list, with its heading a little below the top.
                .onChange(of: scrollToGeneratedToken) { _, token in
                    guard ScreenshotMode.isActive else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        proxy.scrollTo(token, anchor: UnitPoint(x: 0.5, y: 0.1))
                    }
                }
                #endif
            }
        }
        // Compact width keeps the familiar sheet. Regular width (the inner display of a
        // dual-screen iPhone, iPad) has the room for a full-screen player with a big video.
        .sheet(isPresented: Binding(
            get: { showingWorkout && !playerIsFullScreen },
            set: { showingWorkout = $0 }
        )) {
            workoutPlayer
        }
#if os(iOS)
        .fullScreenCover(isPresented: Binding(
            get: { showingWorkout && playerIsFullScreen },
            set: { showingWorkout = $0 }
        )) {
            workoutPlayer
        }
#endif
        .sheet(isPresented: $showingPreview) {
            if let plan = sessionPlan {
                SessionPreviewView(plan: plan, onStart: { startWorkout() })
            }
        }
        // One sheet for the guide and the intention explainer, so the two can never both try to
        // present. The video-mode prompt waits until neither is on screen.
        .sheet(item: $activeSheet, onDismiss: {
            if confirmSaveAfterDismiss {
                // Presenting the alert while the sheet is still leaving can drop it.
                confirmSaveAfterDismiss = false
                showSaveConfirmation = true
            } else {
                promptForVideoModeIfNeeded()
            }
        }) { sheet in
            switch sheet {
            case .guide(let mode):
                TutorialView(mode: mode)
            case .intentionInfo:
                IntentionInfoView()
            case .saveRoutine(let routine):
                SaveRoutinePromptView(title: "Save as Routine", initialName: routine.name) { name, category in
                    SavedRoutineStore.shared.save(routine.filed(name: name, category: category))
                    savedFolderName = category ?? RoutineFolders.uncategorizedName
                    confirmSaveAfterDismiss = true
                }
            }
        }
        .alert("Routine Saved", isPresented: $showSaveConfirmation) {
            Button("OK") { }
        } message: {
            Text("Saved to \"\(savedFolderName)\" in the Saved tab.")
        }
        .onAppear {
            #if DEBUG
            if ScreenshotMode.isActive { applyScreenshotScene(); return }
            #endif
            // The guide goes first and the video-mode prompt follows it, which is both the only
            // safe order and the better one: the Audio, Video & Settings page explains the
            // choice immediately before it gets asked.
            if !didEvaluateGuide {
                didEvaluateGuide = true
                if let mode = pendingGuideMode() {
                    activeSheet = .guide(mode)
                    return
                }
            }
            promptForVideoModeIfNeeded()
        }
        .task {
            await catalog.refresh()
        }
        .task {
            await RoutineFeed.shared.refresh()
        }
        .task {
            await hrZones.refreshFromHealthKit()
        }
        .confirmationDialog("Select Video Mode", isPresented: $showVideoModePrompt, titleVisibility: .visible) {
            Button(VideoMode.downloadOnFirstLaunch.rawValue) {
                videoModeRaw = VideoMode.downloadOnFirstLaunch.rawValue
                videoManager.videoMode = videoModeRaw
                videoManager.didPromptForVideoMode = true
                startVideoDownload()
            }
            Button(VideoMode.stream.rawValue) {
                videoModeRaw = VideoMode.stream.rawValue
                videoManager.videoMode = videoModeRaw
                videoManager.didPromptForVideoMode = true
            }
            Button(VideoMode.none.rawValue) {
                videoModeRaw = VideoMode.none.rawValue
                videoManager.videoMode = videoModeRaw
                videoManager.didPromptForVideoMode = true
            }
            Button("Cancel", role: .cancel) { }
        }
        .overlay(alignment: .center) {
            if let progress = downloadProgress {
                Color.black.opacity(0.4)
                    .cornerRadius(10)
                    .padding()
                    .overlay {
                        VStack(spacing: 20) {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(1.5)
                            Text("Downloading videos \(progress.completed) of \(progress.total)")
                                .foregroundStyle(.white)
                                .font(.headline)
                            Button("Cancel") {
                                VideoManager.shared.cancelAllDownloads()
                                downloadProgress = nil
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                        }
                        .padding(30)
                    }
            }
        }
    }
    
    #if DEBUG
    /// Screenshot mode: put the generator in the state a scene needs. The workouts are the fixed
    /// ones in ScreenshotMode, not random draws.
    private func applyScreenshotScene() {
        guard let scene = ScreenshotMode.scene else { return }
        let shot = ScreenshotMode.shared
        switch scene {
        case "generate":
            chooseScreenshotFilters()
            draft = ScreenshotMode.fullDraft()
            scrollToGeneratedToken = UUID()   // the onChange below scrolls to the list
            shot.markReady(after: 2.5)
        case "generate_filters":
            // The same page, left at the top: the goal, focus areas and difficulty.
            chooseScreenshotFilters()
            draft = ScreenshotMode.fullDraft()
            shot.markReady(after: 1.5)
        case "preview":
            chooseScreenshotFilters()
            draft = ScreenshotMode.fullDraft()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                showingPreview = true
                shot.markReady(after: 2.0)
            }
        case "player", "rest", "recap", "liveActivity", "lockscreen", "dynamicisland":
            chooseScreenshotFilters()
            runningPlan = ScreenshotMode.sessionPlan()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                playerIsFullScreen = prefersFullScreenPlayer
                showingWorkout = true   // the player marks the scene ready
            }
        default:
            break
        }
    }

    private func chooseScreenshotFilters() {
        selectedFocusAreas = ["Cardio", "Core", "Legs"]
        selectedDifficulties = ["Medium", "Hard"]
        selectedIntention = .cardioEndurance
    }
    #endif

    /// Kicked off by the first-launch video-mode prompt. Settings has its own button for the
    /// same job; both go through VideoManager so the key list is assembled in one place.
    private func startVideoDownload() {
        downloadProgress = (completed: 0, total: videoManager.videoPaths.count)
        videoManager.downloadAllKnownVideos(progress: { completed, total in
            downloadProgress = (completed: completed, total: total)
        }, completion: {
            downloadProgress = nil
        })
    }
    
    /// Which run of the guide, if any, this launch owes the user.
    ///
    /// Nothing recorded means the full tour — a first install, or an upgrade from a build that
    /// predated this tracking. Otherwise the user gets a "what's new" only when the running
    /// release is newer than the last one they saw *and* update pages are tagged in between: a
    /// build that documents nothing new should pass in silence rather than open an empty guide.
    private func pendingGuideMode() -> TutorialView.Mode? {
        guard let seen = TutorialView.lastSeenRelease(version: lastSeenTutorialVersion, build: lastSeenTutorialBuild) else {
            return .full
        }
        guard AppRelease.current > seen, TutorialView.hasPages(newerThan: seen) else { return nil }
        return .whatsNew(since: seen)
    }

    /// Ask which video mode to use, but never while something else is on screen.
    private func promptForVideoModeIfNeeded() {
        guard activeSheet == nil, !videoManager.didPromptForVideoMode else { return }
        showVideoModePrompt = true
    }

    /// Regular width gets the full-screen player; macOS has no full-screen cover.
    private var prefersFullScreenPlayer: Bool {
#if os(iOS)
        horizontalSizeClass == .regular
#else
        false
#endif
    }

    /// The session the player runs. Compiled when Start (or Preview) is tapped, from the draft as
    /// it stands after any edits.
    private var sessionPlan: SessionPlan? {
        guard let draft else { return nil }
        #if canImport(HealthKit)
        let activity: UInt? = (SavedRoutineKind.forFocusAreas(activeFocusAreas).healthKitActivityType
            ?? selectedIntention.healthKitActivityType).rawValue
        #else
        let activity: UInt? = nil
        #endif
        return PlanCompiler.compile(draft: draft, title: workoutTitle, activityTypeRaw: activity)
    }

    /// "Core & Legs Workout", "My List Workout". Sub-areas ("Core: Strength") are named for their
    /// parent so the title doesn't read "Core & Core: Strength Workout".
    private var workoutTitle: String {
        var seenAreas = Set<String>()
        let focusLabel = activeFocusAreas.sorted()
            .map { $0.components(separatedBy: ":").first ?? $0 }
            .filter { seenAreas.insert($0).inserted }
            .prefix(2)
            .joined(separator: " & ")
        return focusLabel.isEmpty
            ? (settings.source == .myList ? "My List Workout" : "My Workout")
            : "\(focusLabel) Workout"
    }

    @State private var runningPlan: SessionPlan?

    private func startWorkout() {
        guard let plan = sessionPlan else { return }
        runningPlan = plan
        playerIsFullScreen = prefersFullScreenPlayer
        showingWorkout = true
    }

    @ViewBuilder
    private var workoutPlayer: some View {
        if let plan = runningPlan {
            SessionPlayerView(plan: plan, options: SessionOptions(
                intention: selectedIntention,
                focusAreas: activeFocusAreas,
                tint: .green,
                noun: "Exercise",
                navigationTitle: "Workout",
                completeTitle: "Workout Complete!",
                symbol: "figure.mixed.cardio"
            ))
            // A stray scroll/swipe shouldn't be able to abruptly end an active routine —
            // stopping now requires the confirmed Stop button inside the player.
            .interactiveDismissDisabled(true)
        }
    }

    /// Gathers the pool from the catalog and the settings; `WorkoutGenerator` (Shared/Core) builds
    /// the routine.
    private func generateWorkout() {
        isGenerating = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            // Random draws from the focus areas and filters; My List uses the queue instead.
            let usingList = settings.source == .myList
            let listed = usingList ? myListExercises() : []
            let pool: [Exercise] = usingList ? uniqueByName(listed) : randomPool()

            var input = GeneratorInput(pool: pool)
            input.listed = listed
            input.performAll = settings.usesPerformAll
            input.shuffleListOrder = settings.shuffleListOrder
            input.style = timerStyle
            input.totalMinutes = totalDuration
            input.exerciseDuration = exerciseDuration
            input.restDuration = effectiveRestDuration
            input.restEvery = restEvery
            input.restLinkedToWork = restLinkedToWork
            input.shuffleExerciseTime = shuffleExerciseTime
            input.shuffleDurationOptions = Self.shuffleExerciseDurationOptions
            input.exercisesPerBlock = exercisesPerBlock
            input.blockDurations = blockDurations
            input.blocksTotalSets = blocksTotalSets
            input.shuffleBlockSets = shuffleBlockSets
            input.blocksCycleRest = effectiveBlocksCycleRest
            input.shufflePyramidOrder = shufflePyramidOrder
            if addWarmUp {
                input.warmUpCandidates = matchingSelectedFocus(preparationCandidates(categories: Self.warmUpCategories))
            }
            if addCoolDown {
                input.coolDownCandidates = matchingSelectedFocus(preparationCandidates(categories: Self.coolDownCategories))
            }
            input.warmUpSecondsPerMove = Self.warmUpSecondsPerMove
            input.coolDownSecondsPerHold = Self.coolDownSecondsPerHold
            input.coolDownHoldCount = Self.coolDownHoldCount

            var rng = SystemRandomNumberGenerator()
            if let built = WorkoutGenerator.generate(input, using: &rng) {
                difficultyByName = lookUpDifficulties()
                draft = built
                // With shuffled times there's no single duration that describes the routine, so
                // the per-slot values are shown straight away.
                showCustomTimers = timerStyle == .standard && shuffleExerciseTime
                scrollToGeneratedToken = UUID()
            }
            isGenerating = false
        }
    }

    /// Catalog difficulties plus the user's own exercises, whose own setting wins.
    private func lookUpDifficulties() -> [String: String] {
        var result = catalog.difficultyByName
        for custom in customExerciseStore.exercises { result[custom.name] = custom.difficulty }
        return result
    }

    private func isTooLong(_ slot: DraftSlot) -> Bool {
        !slot.isRest && DurationAdvice.isTooLong(slot.duration, difficulty: difficultyByName[slot.exercise.name])
    }

    // MARK: - My List source

    /// The My List queue as Exercise values, in order, duplicates kept. Catalog exercises keep
    /// their video, equipment and single-sided info; a My Exercises entry has no catalog record,
    /// so it becomes a basic exercise, the same way the random pool treats custom exercises.
    private func myListExercises() -> [Exercise] {
        var byName: [String: Exercise] = [:]
        for (_, byDifficulty) in exercises {
            for (_, list) in byDifficulty {
                for exercise in list where byName[exercise.name] == nil {
                    byName[exercise.name] = exercise
                }
            }
        }
        return queue.items.map { item in
            byName[item.name]
                ?? byName[RenamedExercises.canonical(item.name)]
                ?? Exercise(name: item.name, videoPath: nil, equipment: ["None"])
        }
    }

    private func uniqueByName(_ list: [Exercise]) -> [Exercise] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.name).inserted }
    }



    /// The Random source: exercises from the selected focus areas, difficulties and equipment,
    /// plus matching custom exercises, optionally limited to favorites.
    private func randomPool() -> [Exercise] {
        let allowedLevels = Array(selectedDifficulties)
        var pool: [Exercise] = []

        // Build exercise pool, filtered by selected equipment
        for area in selectedFocusAreas {
            for level in allowedLevels {
                if let areaExercises = exercises[area],
                   let levelExercises = areaExercises[level] {
                    let available = levelExercises.filter { $0.isAvailable(with: selectedEquipment) }
                    pool.append(contentsOf: available)
                }
            }
        }

        // Cardio bonus: fold in exercises cross-tagged additionalCategories: ["Cardio"]
        // from other focus areas (e.g. Squat Jumps under Legs, Mountain Climbers under
        // Core) even when that area isn't itself selected — mirrors how stretch routines
        // pull secondary-category exercises via exercisesByAdditionalCategory.
        if selectedFocusAreas.contains("Cardio") {
            let poolNames = Set(pool.map { $0.name })
            let cardioByLevel = catalog.exercisesByAdditionalCategoryAndDifficulty["Cardio"] ?? [:]
            for level in allowedLevels {
                guard let levelExercises = cardioByLevel[level] else { continue }
                let available = levelExercises.filter { ex in
                    !poolNames.contains(ex.name) && ex.isAvailable(with: selectedEquipment)
                }
                pool.append(contentsOf: available)
            }
        }

        // Merge user-defined custom exercises
        for custom in customExerciseStore.exercises {
            if selectedFocusAreas.contains(custom.focusArea) && allowedLevels.contains(custom.difficulty) && selectedEquipment.contains(WorkoutEquipment.none) {
                pool.append(Exercise(name: custom.name, videoPath: nil, equipment: ["None"]))
            }
        }

        if favoritesOnly {
            pool = pool.filter { favorites.isFavorite($0.name) }
        }
        return pool
    }

    
    // MARK: - Warm-up & cool-down

    private static let warmUpCategories = ["Warm-Up: Full Body", "Warm-Up: Hips"]
    private static let coolDownCategories = ["Cool Down"]
    /// Each warm-up move runs this long; cool-down holds run longer to be worth doing.
    private static var warmUpSecondsPerMove: Int { GeneratorSettings.warmUpSecondsPerMove }
    private static var coolDownSecondsPerHold: Int { GeneratorSettings.coolDownSecondsPerHold }
    private static var coolDownHoldCount: Int { GeneratorSettings.coolDownHoldCount }
    private static var shuffleExerciseDurationOptions: [Int] { GeneratorSettings.shuffleExerciseDurationOptions }

    /// Every stretch belonging to the given categories, whether by its own focus area or by
    /// cross-tag, deduplicated by name.
    private func preparationCandidates(categories: [String]) -> [Exercise] {
        var result: [Exercise] = []
        var seen = Set<String>()
        for category in categories {
            var found: [Exercise] = []
            if let byDifficulty = exercises[category] {
                found += byDifficulty.values.flatMap { $0 }
            }
            found += catalog.exercisesByAdditionalCategory[category] ?? []
            for exercise in found where !seen.contains(exercise.name) {
                seen.insert(exercise.name)
                result.append(exercise)
            }
        }
        return result
    }

    /// Narrow a stretch pool to the selected focus areas. An untagged stretch suits any focus,
    /// so it always stays in — that guarantees the pool is never empty, without a special case.
    private func matchingSelectedFocus(_ candidates: [Exercise]) -> [Exercise] {
        let matched = candidates.filter { exercise in
            exercise.relatedFocusAreas.isEmpty
                || !Set(exercise.relatedFocusAreas).isDisjoint(with: activeFocusAreas)
        }
        return matched.isEmpty ? candidates : matched
    }

    

    /// Saves the draft as a routine. Both sides of a single-sided exercise become one single-sided
    /// entry, and the routine remembers what kind of session it was, so replaying it from Saved is
    /// logged the way the live run would be.
    private func saveGeneratedRoutine() {
        guard let draft else { return }
        let routine = SavedWorkoutRoutine(
            name: workoutTitle,
            routineDescription: "",
            source: "My Routines",
            sourceURL: "",
            exercises: draft.savedExercises,
            accentColorName: "purple",
            systemImage: "dumbbell.fill",
            kind: SavedRoutineKind.forFocusAreas(activeFocusAreas)
        )
        activeSheet = .saveRoutine(routine)
    }
}

/// Drag and drop for one row of the generated list. Exercises can be dragged; any row can be
/// dropped on. The move happens on the drop, so a drag let go elsewhere changes nothing.
private struct DraggableSlotRow: ViewModifier {
    let slot: DraftSlot
    let isEnabled: Bool
    @Binding var dropTargetID: Int?
    /// Moves the slot with this id here; false if it can't.
    let onDropSlot: (Int) -> Bool

    /// Marks the dragged text as one of our rows, so text dragged in from elsewhere is ignored.
    private static let prefix = "workout-slot:"

    func body(content: Content) -> some View {
        if isEnabled {
            let target = content
                .contentShape(Rectangle())
                .background(dropTargetID == slot.id ? Color.blue.opacity(0.2) : .clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .onDrop(of: [.utf8PlainText], delegate: SlotDropDelegate(
                    slotID: slot.id, prefix: Self.prefix, dropTargetID: $dropTargetID, onDropSlot: onDropSlot))
            if slot.isRest {
                target
            } else {
                target.draggable("\(Self.prefix)\(slot.id)") {
                    Text(slot.displayName)
                        .font(.subheadline)
                        .padding(8)
                }
            }
        } else {
            content
        }
    }
}

/// Asks for a move rather than the default copy, which would put a "+" on the dragged row.
private struct SlotDropDelegate: DropDelegate {
    let slotID: Int
    let prefix: String
    @Binding var dropTargetID: Int?
    let onDropSlot: (Int) -> Bool

    func dropEntered(info: DropInfo) { dropTargetID = slotID }

    func dropExited(info: DropInfo) {
        if dropTargetID == slotID { dropTargetID = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dropTargetID = nil
        guard let provider = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        _ = provider.loadTransferable(type: String.self) { result in
            guard let item = try? result.get(), item.hasPrefix(prefix),
                  let id = Int(item.dropFirst(prefix.count)) else { return }
            Task { @MainActor in _ = onDropSlot(id) }
        }
        return true
    }
}

/// Explains what each Intention nudges you toward during a workout — which heart-rate zone it
/// pushes you into and which focus areas it suits best — so the choice on the generator screen
/// isn't a guess.
private struct IntentionInfoView: View {
    @Environment(\.dismiss) private var dismiss
    private static let zones = ["Zone 1", "Zone 2", "Zone 3", "Zone 4", "Zone 5"]

    private func bestFor(_ intention: WorkoutIntention) -> String {
        switch intention {
        case .generalFitness:
            return "A balanced default that suits any focus area."
        case .fatBurn:
            return "Best with Cardio or full-body sessions — sustained moderate effort maximizes fat oxidation."
        case .cardioEndurance:
            return "Best with Cardio-heavy sessions and longer intervals — builds your aerobic base."
        case .strengthPower:
            return "Best with Upper/Lower/Core strength sessions and short, powerful efforts."
        case .hiit:
            return "Doesn't change which exercises are picked — pair it with the Cardio quick filter for the classic max-effort intervals."
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Each intention nudges the same routine toward a different heart-rate target and gives you a different tip per zone while you work out.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(WorkoutIntention.allCases) { intention in
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: intention.icon)
                                .foregroundStyle(intention.bannerColor)
                            Text(intention.rawValue)
                                .font(.headline)
                        }
                        Text(bestFor(intention))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        ForEach(Self.zones, id: \.self) { zone in
                            HStack(alignment: .top, spacing: 8) {
                                Text(zone)
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(intention.bannerColor)
                                    .frame(width: 52, alignment: .leading)
                                Text(intention.tip(for: zone))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Intentions & HR Zones")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
