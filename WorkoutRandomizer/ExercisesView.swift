// ExercisesView.swift
// Shows all exercises grouped by Focus Area and Difficulty, with search, filters, and a detail
// sheet per exercise (demo video plus how-to cues from the exercise database)

import FitnessData
import SwiftUI
#if canImport(AVKit)
import AVKit
#endif

nonisolated let tmpVariant: Int = (1...3).first { CommandLine.arguments.contains("-equip\($0)") } ?? 0

struct CatalogEntry: Identifiable, Hashable {
    static func == (lhs: CatalogEntry, rhs: CatalogEntry) -> Bool {
        lhs.id == rhs.id
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
    
    let id = UUID()
    let focusArea: String
    let difficulty: String
    let exercise: Exercise
}

/// One tab for everything exercise-related: the bundled library and the user's own exercises.
/// Each child supplies its own title and toolbar (neither owns a NavigationStack), so only the
/// visible segment's toolbar shows. Switching segments rebuilds the child, so its filters
/// reset — keeping both alive would stack their toolbars on top of each other.
struct ExercisesHubView: View {
    private enum Segment: String, CaseIterable, Identifiable {
        case library = "Library"
        case mine = "Mine"
        var id: String { rawValue }
    }

    @State private var catalog = ExerciseCatalog.shared
    @State private var segment: Segment = .library

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $segment) {
                ForEach(Segment.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            switch segment {
            case .library:
                ExercisesView(exercisesByArea: catalog.exercises)
            case .mine:
                MyExercisesView(focusAreas: catalog.focusAreas, difficulties: catalog.difficulties)
            }
        }
    }
}

struct ExercisesView: View {
    // We will receive the same nested dictionary used in WorkoutGeneratorView
    let exercisesByArea: [String: [String: [Exercise]]]

    #if DEBUG
    // Screenshot mode opens the library filtered to Cardio, where the newer moves show.
    @State private var selectedArea: String = "All"
    #else
    @State private var selectedArea: String = "All"
    #endif
    @State private var selectedDifficulty: String = "All"
    /// Equipment labels to show; empty shows everything.
    @State private var equipmentFilter: Set<String> = tmpVariant > 0 ? ["Resistance Band"] : []
    @StateObject private var videoManager = VideoManager.shared

    private static let stretchAreaNames: Set<String> = [
        "Morning Stretches", "Evening Recovery", "Cool Down", "Warm-Up: Hips", "Warm-Up: Full Body"
    ]

    private var videoModeIsEnabled: Bool {
        videoManager.videoMode != VideoMode.none.rawValue
    }

    private var allVisibleHaveNoVideos: Bool {
        let sample = filteredCatalog.prefix(10)
        guard !sample.isEmpty else { return false }
        return !sample.contains { VideoManager.shared.url(for: $0.exercise.name) != nil }
    }

    private var regularAreasInFilter: [String] {
        groupedByArea.keys.filter { !Self.stretchAreaNames.contains($0) }.sorted()
    }

    private var stretchAreasInFilter: [String] {
        groupedByArea.keys.filter { Self.stretchAreaNames.contains($0) }.sorted()
    }

    private func stretchItemsForArea(_ area: String) -> [CatalogEntry] {
        (groupedByArea[area]?.values.flatMap { $0 } ?? [])
            .sorted { $0.exercise.name < $1.exercise.name }
    }

    /// The exercise whose detail sheet (video and how-to) is open.
    @State private var detailEntry: CatalogEntry? = nil
    @State private var searchText = ""
    @State private var catalog = ExerciseCatalog.shared

    private var regularAreas: [String] {
        exercisesByArea.keys.filter { !Self.stretchAreaNames.contains($0) }.sorted()
    }

    private var stretchAreas: [String] {
        exercisesByArea.keys.filter { Self.stretchAreaNames.contains($0) }.sorted()
    }

    private var difficulties: [String] {
        let base = ["Beginner", "Medium", "Hard", "Expert/Advanced"]
        return ["All"] + base
    }

    private var equipmentOptions: [WorkoutEquipment] {
        WorkoutEquipment.options(for: flattenedCatalog.map(\.exercise))
    }

    private func equipmentTitle(_ item: WorkoutEquipment) -> String {
        item.id == WorkoutEquipment.none ? "No Equipment" : item.title
    }

    private func equipmentBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { equipmentFilter.contains(id) },
            set: { isOn in
                if isOn { equipmentFilter.insert(id) } else { equipmentFilter.remove(id) }
            }
        )
    }

    /// "Equipment" when the filter is off, else the one chosen item or how many are chosen.
    private var equipmentFilterTitle: String {
        guard let first = equipmentFilter.first else { return "Equipment" }
        guard equipmentFilter.count == 1 else { return "\(equipmentFilter.count) Equipment Types" }
        return equipmentOptions.first { $0.id == first }.map(equipmentTitle) ?? first
    }

    private var flattenedCatalog: [CatalogEntry] {
        exercisesByArea.flatMap { focusArea, byDifficulty in
            byDifficulty.flatMap { difficulty, list in
                list.map { CatalogEntry(focusArea: focusArea, difficulty: difficulty, exercise: $0) }
            }
        }
    }

    private var searchKey: SearchKey? {
        let key = SearchKey(searchText)
        return key.compact.isEmpty ? nil : key
    }

    /// Whether the exercise's name, or one of its other names in the exercise database, matches
    /// what's typed in the search field. Case, spacing and punctuation don't matter, so
    /// "pushup" finds Push-Ups.
    private func matchesSearch(_ entry: CatalogEntry, _ typed: SearchKey) -> Bool {
        if SearchKey(entry.exercise.name).rank(for: typed) != nil { return true }
        let aliases = catalog.entry(named: entry.exercise.name)?.aliases ?? []
        return aliases.contains { SearchKey($0).rank(for: typed) != nil }
    }

    private var filteredCatalog: [CatalogEntry] {
        let typed = searchKey
        return flattenedCatalog.filter { entry in
            let matchesArea = (selectedArea == "All") || (entry.focusArea == selectedArea)
            let matchesDifficulty = (selectedDifficulty == "All") || (entry.difficulty == selectedDifficulty)
            guard matchesArea && matchesDifficulty,
                  entry.exercise.matches(equipmentFilter: equipmentFilter) else { return false }
            return typed.map { matchesSearch(entry, $0) } ?? true
        }
        .sorted { lhs, rhs in
            if lhs.focusArea != rhs.focusArea { return lhs.focusArea < rhs.focusArea }
            if lhs.difficulty != rhs.difficulty { return lhs.difficulty < rhs.difficulty }
            return lhs.exercise.name < rhs.exercise.name
        }
    }
    
    var body: some View {
        #if DEBUG
        ScrollViewReader { proxy in
            listBody
                .onAppear {
                    guard ScreenshotMode.isActive else { return }
                    if ScreenshotMode.scene == "exercises" {
                        // Screenshot mode: the Punching Skaters moves, a quarter of the way down.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            proxy.scrollTo("Punching Skaters: 4 Corners", anchor: UnitPoint(x: 0.5, y: 0.22))
                        }
                    } else if ScreenshotMode.scene == "exerciseDetail" {
                        // 3.1: a search, then one move's detail sheet with its video playing.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            searchText = ScreenshotMode.detailSearchText
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            detailEntry = flattenedCatalog.first { $0.exercise.name == ScreenshotMode.detailExerciseName }
                            ScreenshotMode.shared.markReady(after: 4.0)
                        }
                    }
                }
        }
        #else
        listBody
        #endif
    }

    private var listBody: some View {
        List {
            // Banner: distinguish mode-disabled vs. no recordings for this selection
            if !videoModeIsEnabled {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Video examples are disabled")
                            .font(.callout).bold()
                        Text("Switch to \"Stream\" or \"Download All\" on the main page to view video demos.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            } else if allVisibleHaveNoVideos {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No video recordings for this selection")
                            .font(.callout).bold()
                        Text("Video demonstrations haven't been added for these exercises yet.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            // Regular workout areas — alphabetical
            ForEach(regularAreasInFilter, id: \.self) { area in
                Section(header: Text(area)) {
                    let diffs: [String] = groupedByArea[area]?.keys.sorted() ?? []
                    ForEach(diffs, id: \.self) { diff in
                        let items: [CatalogEntry] = groupedByArea[area]?[diff] ?? []
                        if !items.isEmpty {
                            ForEach(items, id: \.exercise.name) { entry in
                                ExerciseRow(entry: entry, isStretch: false) {
                                    detailEntry = entry
                                }
                            }
                        }
                    }
                }
            }

            // Stretches — grouped at the bottom under one "Stretches" section
            if !stretchAreasInFilter.isEmpty {
                Section(header: HStack(spacing: 6) {
                    Image(systemName: "figure.cooldown")
                    Text("Stretches")
                }.foregroundStyle(.teal)) {
                    ForEach(stretchAreasInFilter, id: \.self) { area in
                        Text(area)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(.teal)
                            .listRowBackground(Color.teal.opacity(0.06))
                        ForEach(stretchItemsForArea(area), id: \.exercise.name) { entry in
                            ExerciseRow(entry: entry, isStretch: true) {
                                detailEntry = entry
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if filteredCatalog.isEmpty {
                if !equipmentFilter.isEmpty {
                    ContentUnavailableView {
                        Label("No Matching Exercises", systemImage: "lasso")
                    } description: {
                        Text("Nothing here uses the equipment you picked.")
                    } actions: {
                        Button("Clear Equipment Filter") { equipmentFilter = [] }
                    }
                } else if searchKey != nil {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search exercises")
        .navigationTitle("Exercises")
        .toolbar {
#if os(iOS)
            ToolbarItemGroup(placement: .topBarLeading) {
                Menu {
                    Picker("", selection: $selectedArea) {
                        Text("All").tag("All")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !regularAreas.isEmpty {
                        Picker("Workouts", selection: $selectedArea) {
                            ForEach(regularAreas, id: \.self) { area in
                                Text(area).tag(area)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                    if !stretchAreas.isEmpty {
                        Picker("Stretches", selection: $selectedArea) {
                            ForEach(stretchAreas, id: \.self) { area in
                                Text(area).tag(area)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                } label: {
                    Label(
                        selectedArea == "All" ? "Focus" : selectedArea,
                        systemImage: selectedArea == "All" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
                    )
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                equipmentMenu
                Menu {
                    Picker("Difficulty", selection: $selectedDifficulty) {
                        ForEach(difficulties, id: \.self) { diff in
                            Text(diff).tag(diff)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    Label(
                        selectedDifficulty == "All" ? "Difficulty" : selectedDifficulty,
                        systemImage: selectedDifficulty == "All" ? "dial.low" : "dial.high"
                    )
                }
            }
#else
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("", selection: $selectedArea) {
                        Text("All").tag("All")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !regularAreas.isEmpty {
                        Picker("Workouts", selection: $selectedArea) {
                            ForEach(regularAreas, id: \.self) { area in
                                Text(area).tag(area)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                    if !stretchAreas.isEmpty {
                        Picker("Stretches", selection: $selectedArea) {
                            ForEach(stretchAreas, id: \.self) { area in
                                Text(area).tag(area)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: selectedArea == "All"
                              ? "line.3.horizontal.decrease.circle"
                              : "line.3.horizontal.decrease.circle.fill")
                        if selectedArea != "All" {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                            Text(selectedArea)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(selectedArea == "All" ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor))
                }
            }
            ToolbarItem(placement: .automatic) {
                equipmentMenu
            }
            ToolbarItem(placement: .automatic) {
                Menu {
                    Picker("Difficulty", selection: $selectedDifficulty) {
                        ForEach(difficulties, id: \.self) { diff in
                            Text(diff).tag(diff)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: selectedDifficulty == "All" ? "dial.low" : "dial.high")
                        if selectedDifficulty != "All" {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                            Text(selectedDifficulty)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(selectedDifficulty == "All" ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor))
                }
            }
#endif
        }
        .sheet(item: $detailEntry) { entry in
            ExerciseDetailSheet(
                entry: entry,
                isStretch: Self.stretchAreaNames.contains(entry.focusArea)
            )
        }
    }

    /// Pick one or more kinds of equipment to see only the exercises that use them.
    private var equipmentMenu: some View {
        Menu {
            Section("Equipment") {
                ForEach(equipmentOptions) { item in
                    Toggle(isOn: equipmentBinding(item.id)) {
                        Label(equipmentTitle(item), systemImage: item.icon)
                    }
                }
            }
            if !equipmentFilter.isEmpty {
                Button("Clear Filter", systemImage: "xmark.circle") { equipmentFilter = [] }
            }
        } label: {
#if os(iOS)
            // The symbol has no filled version, so color shows that the filter is on.
            switch tmpVariant {
            case 1: Label(equipmentFilterTitle, systemImage: "lasso")
            case 2: Label { Text(equipmentFilterTitle) } icon: {
                Image(systemName: "lasso").symbolRenderingMode(.palette).foregroundStyle(Color.accentColor) }
            case 3: Image(systemName: "lasso").foregroundStyle(.white).padding(5).background(Color.accentColor, in: .circle)
            default: Label(equipmentFilterTitle, systemImage: "lasso")
            }
#else
            HStack(spacing: 4) {
                Image(systemName: "lasso")
                if !equipmentFilter.isEmpty {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                    Text(equipmentFilterTitle)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(equipmentFilter.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor))
#endif
        }
#if os(iOS)
        // Keep the menu open while picking several (not available on macOS).
        .menuActionDismissBehavior(.disabled)
#endif
        .tint(tmpVariant == 1 ? Color.accentColor : nil)
        .help("Filter by equipment")
        .accessibilityLabel("Equipment filter")
        .accessibilityValue(equipmentFilter.isEmpty ? "All" : equipmentFilterTitle)
    }

    // Build grouped structure once for List rendering
    private var groupedByArea: [String: [String: [CatalogEntry]]] {
        var result: [String: [String: [CatalogEntry]]] = [:]
        for entry in filteredCatalog {
            result[entry.focusArea, default: [:]][entry.difficulty, default: []].append(entry)
        }
        return result
    }
}

private struct ExerciseRow: View {
    let entry: CatalogEntry
    let isStretch: Bool
    /// Opens the exercise's detail sheet: its video and how to do it.
    let onOpen: () -> Void

    @State private var favorites = FavoritesStore.shared
    @State private var queue = RoutineBuilderQueue.shared

    private func addToRoutine() {
        queue.add(name: entry.exercise.name, singleSided: entry.exercise.singleSided, isStretch: isStretch)
    }

    var body: some View {
        let videoManager = VideoManager.shared
        let videoURL = videoManager.url(for: entry.exercise.name)
        let isFavorite = favorites.isFavorite(entry.exercise.name)

        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.exercise.name)
                    .font(.body)
                Text(entry.difficulty)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                favorites.toggle(entry.exercise.name)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? .yellow : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
            if videoURL != nil {
                Button {
                    onOpen()
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Watch \(entry.exercise.name)")
            } else if VideoMode(rawValue: videoManager.videoMode) != VideoMode.none {
                Text("No Video")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .italic()
            }
        }
        .contentShape(Rectangle())
        // The whole row opens the detail, with or without a video: it has the how-to as well.
        .onTapGesture { onOpen() }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the video and how to do it")
        .swipeActions(edge: .leading) {
            Button {
                addToRoutine()
            } label: {
                Label("Add to Routine", systemImage: "text.badge.plus")
            }
            .tint(.purple)
        }
        .contextMenu {
            Button {
                addToRoutine()
            } label: {
                Label("Add to Routine", systemImage: "text.badge.plus")
            }
        }
    }
}

