import SwiftUI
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

// MARK: - Stretch Routine Setup

/// One entry in the category row. "All" is a case rather than a button outside the loop so the
/// row is a single uniform sequence — which is what lets OverflowScrollRow measure and page it.
private enum CategoryChip: Hashable {
    case all
    case category(String)
}

struct StretchRoutineView: View {
    @State private var catalog = ExerciseCatalog.shared
    @State private var favorites = FavoritesStore.shared
    @State private var favoritesOnly = false
    @State private var selectedCategories: Set<String> = []
    @State private var holdDuration: Int = 20
    @State private var maxTotalMinutes: Int = 0   // 0 = no limit
    @State private var isOrdered: Bool = true
    @State private var bothSidesMode: Bool = true
    @State private var generatedStretches: [Exercise] = []
    @State private var showingPlayer = false
    /// Whether the running player was presented full screen. Decided once, when the session starts,
    /// and never re-evaluated: folding or unfolding a dual-screen iPhone mid-session changes the
    /// size class, and switching between sheet and cover would rebuild the player and reset it.
    @State private var playerIsFullScreen = false
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

    /// Regular width (the Duo's inner display, iPads) gets a full-screen player — room for the larger
    /// layout. macOS has no full-screen cover.
    private var prefersFullScreenPlayer: Bool {
#if os(iOS)
        horizontalSizeClass == .regular
#else
        false
#endif
    }
    @State private var showingSave = false
    @State private var showSaveConfirmation = false
    @State private var confirmSaveAfterDismiss = false
    @State private var savedFolderName = ""

    private let holdDurationOptions = [10, 15, 20, 30]

    private var stretchCategories: [String] {
        catalog.focusAreas.filter { area in
            ["Stretch", "Recovery", "Cool Down", "Warm-Up"].contains { area.contains($0) }
        }
    }

    private func categoryIcon(_ category: String) -> String {
        if category.contains("Morning") { return "sunrise.fill" }
        if category.contains("Evening") { return "moon.stars.fill" }
        if category.contains("Cool Down") { return "figure.cooldown" }
        if category.contains("Hips") { return "figure.flexibility" }
        if category.contains("Full Body") { return "figure.run" }
        return "figure.cooldown"
    }

    private func categoryColor(_ category: String) -> Color {
        if category.contains("Morning") { return .yellow }
        if category.contains("Evening") { return .indigo }
        if category.contains("Cool Down") { return .teal }
        if category.contains("Hips") { return .orange }
        if category.contains("Full Body") { return .green }
        return .teal
    }

    private func categoryShortLabel(_ category: String) -> String {
        if category.contains("Morning") { return "Morning" }
        if category.contains("Evening") { return "Evening" }
        if category.contains("Cool Down") { return "Cool Down" }
        if category.contains("Hips") { return "Hips" }
        if category.contains("Full Body") { return "Full Body" }
        return category
    }

    var body: some View {
        #if DEBUG
        ScrollViewReader { proxy in
            scrollBody
                .onAppear {
                    // Screenshot mode: the routine preview, a little below the top.
                    guard ScreenshotMode.isActive, ScreenshotMode.scene == "stretch" else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        proxy.scrollTo("routinePreview", anchor: UnitPoint(x: 0.5, y: 0.12))
                    }
                }
        }
        #else
        scrollBody
        #endif
    }

    private var scrollBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // Category selection
                VStack(alignment: .leading, spacing: 12) {
                    Text("Stretch Category")
                        .font(.title2)
                        .fontWeight(.semibold)

                    // "All" is folded into the item list as a case rather than sitting outside
                    // the loop, so the row is one uniform sequence the scroller can measure.
                    OverflowScrollRow(items: [CategoryChip.all] + stretchCategories.map(CategoryChip.category)) { entry in
                        switch entry {
                        case .all:
                            let allSelected = selectedCategories.count == stretchCategories.count
                            Button {
                                selectedCategories = allSelected ? [] : Set(stretchCategories)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "figure.cooldown")
                                    Text("All")
                                }
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(allSelected ? Color.teal : Color.gray.opacity(0.15))
                                .foregroundStyle(allSelected ? .white : .primary)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                        case .category(let category):
                            let isSelected = selectedCategories.contains(category)
                            let color = categoryColor(category)
                            Button {
                                if isSelected {
                                    selectedCategories.remove(category)
                                } else {
                                    selectedCategories.insert(category)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: categoryIcon(category))
                                    Text(categoryShortLabel(category))
                                }
                                .font(.subheadline)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSelected ? color : Color.gray.opacity(0.15))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Hold duration
                VStack(alignment: .leading, spacing: 12) {
                    Text("Hold Duration")
                        .font(.title2)
                        .fontWeight(.semibold)

                    HStack(spacing: 8) {
                        ForEach(holdDurationOptions, id: \.self) { sec in
                            Button {
                                holdDuration = sec
                            } label: {
                                Text("\(sec)s")
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(holdDuration == sec ? Color.teal : Color.gray.opacity(0.15))
                                    .foregroundStyle(holdDuration == sec ? .white : .primary)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    Text("Time to hold each stretch per side")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Favorites — restrict the pool to starred stretches only
                if !favorites.names.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: $favoritesOnly) {
                            HStack(spacing: 8) {
                                Image(systemName: favoritesOnly ? "star.fill" : "star")
                                    .foregroundStyle(.yellow)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Favorites Only")
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                    Text("Only use stretches you've starred on the Exercises tab")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .toggleStyle(.switch)
                    }
                }

                // Both sides mode
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $bothSidesMode) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.left.arrow.right")
                                .foregroundStyle(.teal)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Both Sides")
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                Text("Repeats single-sided stretches on left then right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.switch)
                }

                // Total time limit
                VStack(alignment: .leading, spacing: 12) {
                    Text("Total Time Limit")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Stepper(value: $maxTotalMinutes, in: 0...60) {
                        HStack {
                            Text("Time limit")
                                .font(.subheadline)
                            Spacer()
                            Text(maxTotalMinutes == 0 ? "No limit" : "\(maxTotalMinutes) min")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if maxTotalMinutes > 0 {
                        Text("Routine will be trimmed to fit within \(maxTotalMinutes) minutes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Order
                VStack(alignment: .leading, spacing: 8) {
                    Text("Order")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Toggle(isOn: $isOrdered) {
                        HStack(spacing: 8) {
                            Image(systemName: isOrdered ? "list.number" : "shuffle")
                                .foregroundStyle(.teal)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(isOrdered ? "Fixed Order" : "Randomized")
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                Text(isOrdered ? "Stretches play in the listed sequence" : "Stretches are shuffled into a random order")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .toggleStyle(.switch)
                }

                // Generate button
                Button {
                    generateStretches()
                } label: {
                    Text("Generate Stretch Routine")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(selectedCategories.isEmpty ? Color.gray : Color.teal)
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .disabled(selectedCategories.isEmpty)

                // Preview
                if !generatedStretches.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Routine Preview")
                            .font(.title2)
                            .fontWeight(.semibold)
                            .id("routinePreview")

                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(generatedStretches.enumerated()), id: \.offset) { index, stretch in
                                HStack {
                                    Text("\(index + 1).")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, alignment: .leading)
                                    Text(stretch.name)
                                        .font(.subheadline)
                                    Spacer()
                                    if bothSidesMode && stretch.singleSided {
                                        Image(systemName: "arrow.left.arrow.right")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(bothSidesMode && stretch.singleSided ? "\(holdDuration)s × 2" : "\(holdDuration)s")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding()
                        .background(.gray.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button {
                            playerIsFullScreen = prefersFullScreenPlayer
                            showingPlayer = true
                        } label: {
                            HStack {
                                Image(systemName: "play.fill")
                                Text("Start Stretch Routine")
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(.teal)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            showingSave = true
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
                        .sheet(isPresented: $showingSave, onDismiss: {
                            // Presenting the alert while the sheet is still leaving can drop it.
                            if confirmSaveAfterDismiss {
                                confirmSaveAfterDismiss = false
                                showSaveConfirmation = true
                            }
                        }) {
                            SaveRoutinePromptView(title: "Save Stretch Routine", initialName: defaultSaveName) { name, category in
                                SavedRoutineStore.shared.save(makeSavedRoutine(name: name, category: category))
                                savedFolderName = category ?? RoutineFolders.uncategorizedName
                                confirmSaveAfterDismiss = true
                            }
                        }
                        .alert("Routine Saved", isPresented: $showSaveConfirmation) {
                            Button("OK") { }
                        } message: {
                            Text("Saved to \"\(savedFolderName)\" in the Saved tab.")
                        }
                    }
                }
            }
            .padding()
        }
        // Compact width keeps the sheet; regular width goes full screen.
        .sheet(isPresented: Binding(
            get: { showingPlayer && !playerIsFullScreen },
            set: { showingPlayer = $0 }
        )) {
            stretchPlayer
        }
#if os(iOS)
        .fullScreenCover(isPresented: Binding(
            get: { showingPlayer && playerIsFullScreen },
            set: { showingPlayer = $0 }
        )) {
            stretchPlayer
        }
#endif
        .onAppear {
            if selectedCategories.isEmpty, let first = stretchCategories.first {
                selectedCategories = [first]
            }
            #if DEBUG
            // Screenshot mode: a fixed stretch routine, not a shuffled one.
            if ScreenshotMode.isActive && ScreenshotMode.scene == "stretch" {
                holdDuration = 20
                bothSidesMode = true
                generatedStretches = ScreenshotMode.stretches()
                ScreenshotMode.shared.markReady(after: 2.0)
            }
            #endif
        }
    }

    private var stretchPlayer: some View {
        StretchPlayerView(
            stretches: generatedStretches,
            holdDuration: holdDuration,
            bothSidesMode: bothSidesMode,
            onComplete: { },
            title: defaultSaveName
        )
    }

    private var defaultSaveName: String {
        let label = selectedCategories.sorted().prefix(2).joined(separator: " & ")
        guard !label.isEmpty else { return "My Stretch Routine" }
        // "Morning Stretches" already says it.
        return label.localizedCaseInsensitiveContains("stretch") ? label : "\(label) Stretch"
    }

    /// Flattens the preview into the saved-routine shape the way the stretch player runs it: one
    /// hold per stretch (two sides when Both Sides is on and the stretch is single-sided), with
    /// the player's short transition between stretches as the rest.
    private func makeSavedRoutine(name: String, category: String?) -> SavedWorkoutRoutine {
        let count = generatedStretches.count
        let exercises = generatedStretches.enumerated().map { index, stretch in
            SavedRoutineExercise(
                name: stretch.name,
                duration: holdDuration,
                restDuration: index < count - 1 ? StretchPlayerView.transitionDuration : 0,
                singleSided: bothSidesMode && stretch.singleSided,
                restAfterEachSide: false,
                moveType: stretch.isMovement ? .move : .hold
            )
        }
        return SavedWorkoutRoutine(
            name: name,
            routineDescription: "",
            source: "My Routines",
            sourceURL: "",
            exercises: exercises,
            accentColorName: "teal",
            systemImage: "figure.flexibility",
            category: category,
            kind: .stretch
        )
    }

    private func generateStretches() {
        var pool: [Exercise] = []
        var seen = Set<String>()
        let secondaryLookup = catalog.exercisesByAdditionalCategory

        for category in stretchCategories where selectedCategories.contains(category) {
            // Primary: exercises stored under this category
            if let difficultyDict = catalog.exercises[category] {
                for (_, exerciseList) in difficultyDict {
                    for ex in exerciseList where !seen.contains(ex.name) {
                        pool.append(ex)
                        seen.insert(ex.name)
                    }
                }
            }
            // Secondary: exercises from other categories that list this as an additional category
            if let additional = secondaryLookup[category] {
                for ex in additional where !seen.contains(ex.name) {
                    pool.append(ex)
                    seen.insert(ex.name)
                }
            }
        }
        if favoritesOnly {
            pool = pool.filter { favorites.isFavorite($0.name) }
        }

        var result = isOrdered ? pool : pool.shuffled()

        if maxTotalMinutes > 0 {
            let limitSec = maxTotalMinutes * 60
            var accumulated = 0
            var count = 0
            for stretch in result {
                let sides = (bothSidesMode && stretch.singleSided) ? 2 : 1
                let slotSec = holdDuration * sides + StretchPlayerView.transitionDuration
                if accumulated + slotSec > limitSec { break }
                accumulated += slotSec
                count += 1
            }
            result = Array(result.prefix(max(1, count)))
        }

        generatedStretches = result
    }
}

// MARK: - Stretch Player

/// Plays a generated stretch session. 3.0: compiles the stretches to a session plan (a Get Ready
/// before each stretch after the first, both sides in Both Sides mode) and runs it in the shared
/// `SessionPlayerView`.
struct StretchPlayerView: View {
    let stretches: [Exercise]
    let holdDuration: Int
    let bothSidesMode: Bool
    var onComplete: (() -> Void)? = nil
    /// What History calls the session ("Morning Stretches").
    var title: String = "Stretch Session"

    /// The "Get Ready" between stretches.
    static let transitionDuration = 5

    var body: some View {
        SessionPlayerView(plan: plan, options: SessionOptions(
            intention: nil,
            tint: .teal,
            noun: "Stretch",
            navigationTitle: "Stretching",
            completeTitle: "Stretch Complete!",
            symbol: "figure.flexibility",
            showsIntentionBanner: false,
            showsMoveType: true
        ))
    }

    private var plan: SessionPlan {
        #if canImport(HealthKit)
        let activity: UInt? = HKWorkoutActivityType.flexibility.rawValue
        #else
        let activity: UInt? = nil
        #endif
        return PlanCompiler.compile(
            stretches: stretches.map {
                PlanCompiler.StretchItem(name: $0.name, singleSided: $0.singleSided,
                                         videoPath: $0.videoPath, isMovement: $0.isMovement)
            },
            holdDuration: holdDuration,
            bothSides: bothSidesMode,
            transitionDuration: Self.transitionDuration,
            leadIn: false,
            title: title,
            activityTypeRaw: activity
        )
    }
}
