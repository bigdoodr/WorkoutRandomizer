import SwiftUI
import FitnessData
import AVKit
internal import UniformTypeIdentifiers
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(HealthKit)
import HealthKit
#endif

// MARK: - Models

// `SavedMoveType` and `SavedRoutineExercise` live in Shared/Core/CoreTypes.swift.

/// What kind of session a routine is, when that can't be inferred from its exercises. Stretch
/// routines mix holds and moving drills (Cat-Cow), so the hold-vs-move ratio alone would misfile
/// them as a workout when recording to Apple Health. `core` and `cardio` remember that a saved
/// workout was built from only those focus areas, which is what the live generator logs it by.
nonisolated enum SavedRoutineKind: String, Codable {
    case workout
    case stretch
    case core
    case cardio

    private static let coreAreas: Set<String> = ["Core", "Core: Strength"]
    private static let cardioAreas: Set<String> = ["Cardio"]
    private static let stretchAreas: Set<String> = [
        "Morning Stretches", "Evening Recovery", "Cool Down", "Warm-Up: Hips", "Warm-Up: Full Body"
    ]

    /// The kind a generated session falls into, from the focus areas that built it. Anything
    /// that isn't purely one of these is a general workout, logged by its Intention instead.
    static func forFocusAreas(_ areas: Set<String>) -> SavedRoutineKind {
        guard !areas.isEmpty else { return .workout }
        if areas.isSubset(of: coreAreas) { return .core }
        if areas.isSubset(of: cardioAreas) { return .cardio }
        if areas.isSubset(of: stretchAreas) { return .stretch }
        return .workout
    }

#if canImport(HealthKit)
    /// The activity this kind is always logged as, or nil when the Intention decides.
    var healthKitActivityType: HKWorkoutActivityType? {
        switch self {
        case .stretch: return .flexibility
        case .core: return .coreTraining
        case .cardio: return .mixedCardio
        case .workout: return nil
        }
    }
#endif
}

nonisolated struct SavedWorkoutRoutine: Identifiable, Codable {
    var id = UUID()
    let name: String
    let routineDescription: String
    let source: String
    let sourceURL: String
    var exercises: [SavedRoutineExercise]
    let accentColorName: String
    let systemImage: String
    /// The folder this routine is filed under. Optional (not defaulted) so routines saved by
    /// earlier versions still decode: nil reads as Uncategorized.
    var category: String? = nil
    var kind: SavedRoutineKind? = nil
    /// For a routine that came from the site's routine file: its id and revision there.
    /// Nil for routines the person made or the app ships.
    var feedID: String? = nil
    var feedRevision: Int? = nil
    /// The series this routine was added from in Browse Routines, e.g. "Set for Set HIIT".
    /// The Saved tab lists each series as one program; see `RoutineFolders.seriesSection`.
    var series: String? = nil

    var accentColor: Color {
        switch accentColorName {
        case "yellow":  return .yellow
        case "orange":  return .orange
        case "indigo":  return .indigo
        case "purple":  return .purple
        case "green":   return .green
        case "teal":    return .teal
        case "red":     return .red
        case "pink":    return .pink
        default:        return .blue
        }
    }

    /// What the routine actually runs: no rest after the final exercise (the player never
    /// plays one), so this matches the clock.
    var totalDurationSeconds: Int {
        PlanCompiler.routineSeconds(exercises)
    }

    var formattedDuration: String {
        Self.formatDuration(totalDurationSeconds)
    }

    static func formatDuration(_ seconds: Int) -> String {
        let m = seconds / 60
        let sec = seconds % 60
        return sec == 0 ? "\(m) min" : "\(m)m \(sec)s"
    }

    /// True for a stretch/mobility session. A routine tagged with a kind says so outright; an
    /// untagged one (built by hand, or saved before kinds existed) is judged by its hold-vs-move
    /// ratio — mostly holds reads as stretching. Stretch sessions have no Intention and no HR-zone
    /// target, so the detail screen and recap leave both out.
    var isFlexibilitySession: Bool {
        guard !exercises.isEmpty else { return false }
        if let kind { return kind == .stretch }
        let holds = exercises.filter { $0.moveType == .hold }.count
        return Double(holds) / Double(exercises.count) >= 0.8
    }

#if canImport(HealthKit)
    /// Classifies the routine for HealthKit: a tagged kind wins, then the hold-vs-move ratio for
    /// untagged routines, and otherwise whatever Intention the person picked before starting —
    /// the same order `WorkoutPlayerView.resolvedActivityType` uses for live workouts.
    func resolvedActivityType(intention: WorkoutIntention) -> HKWorkoutActivityType {
        guard !exercises.isEmpty else { return .other }
        if let fixed = kind?.healthKitActivityType { return fixed }
        if isFlexibilitySession { return .flexibility }
        return intention.healthKitActivityType
    }
#endif
}

// MARK: - Folders

/// A folder is not stored anywhere — it's just the set of routines that share a category name.
/// So a folder exists only while it has routines (built-in ones always do), and there's nothing
/// to keep in sync when a routine is saved, moved, or deleted.
struct RoutineFolder: Identifiable {
    let name: String
    let routines: [SavedWorkoutRoutine]
    let isBuiltIn: Bool

    var id: String { RoutineFolders.key(name) }
    var isUncategorized: Bool { id == RoutineFolders.key(RoutineFolders.uncategorizedName) }
}

/// A series added from Browse Routines, listed as one row under My Programs in the Saved tab.
/// Like a folder, it exists only while it has routines.
struct RoutineSeries: Identifiable {
    let name: String
    let routines: [SavedWorkoutRoutine]

    var id: String { RoutineFolders.key(name) }

    /// Its program on the website, or nil when the file no longer has it.
    func program(in programs: [RoutineProgram]) -> RoutineProgram? {
        programs.first { $0.series.map { RoutineFolders.key($0) } == id }
    }
}

enum RoutineFolders {
    static let uncategorizedName = "Uncategorized"
    /// Built-in folders always appear, and a user routine saved under the same name joins them.
    static let builtInNames = ["Stretches", "Core"]

    /// Comparison key: case-, spacing- and edge-whitespace-insensitive, so "core", "Core " and
    /// "CORE" all land in one folder instead of three.
    static func key(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// The tidied spelling to store, or nil when there's nothing to file under (blank, or the
    /// literal "Uncategorized", which is what nil already means).
    static func normalizedName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let tidy = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !tidy.isEmpty, key(tidy) != key(uncategorizedName) else { return nil }
        return tidy
    }

    /// The series section a routine is listed in, or nil when it belongs in a folder. Filing a
    /// series routine in a folder takes it out of the section.
    static func seriesSection(_ routine: SavedWorkoutRoutine) -> String? {
        guard let series = normalizedName(routine.series) else { return nil }
        if let folder = normalizedName(routine.category), key(folder) != key(series) { return nil }
        return series
    }

    /// The added series, in the order their first routine was added.
    static func series(user: [SavedWorkoutRoutine]) -> [RoutineSeries] {
        var order: [String] = []
        var names: [String: String] = [:]
        var buckets: [String: [SavedWorkoutRoutine]] = [:]
        for routine in user {
            guard let name = seriesSection(routine) else { continue }
            let k = key(name)
            if names[k] == nil {
                names[k] = name
                order.append(k)
            }
            buckets[k, default: []].append(routine)
        }
        return order.map { RoutineSeries(name: names[$0] ?? $0, routines: buckets[$0] ?? []) }
    }

    /// Moves routines added by earlier versions, which filed them in the feed's folder, into
    /// their series' section. Ones the person filed somewhere else stay where they are.
    static func movingSeriesFolders(in saved: [SavedWorkoutRoutine], feed: [FeedRoutine]) -> [SavedWorkoutRoutine] {
        saved.map { routine in
            guard routine.series == nil, let feedID = routine.feedID,
                  let entry = feed.first(where: { $0.id == feedID }),
                  let series = normalizedName(entry.series),
                  normalizedName(routine.category).map({ key($0) }) == normalizedName(entry.category).map({ key($0) })
            else { return routine }
            var moved = routine
            moved.series = series
            moved.category = nil
            return moved
        }
    }

    /// Built-in folders (fixed order) and user folders (alphabetical, Uncategorized last, only
    /// when non-empty). Routines in a series section are left out. Within a folder, built-in routines come first. A folder's display name
    /// is the first spelling seen, except built-ins, which always use their canonical name.
    static func folders(
        preloaded: [SavedWorkoutRoutine],
        user: [SavedWorkoutRoutine]
    ) -> (builtIn: [RoutineFolder], user: [RoutineFolder]) {
        var names: [String: String] = [:]
        var buckets: [String: [SavedWorkoutRoutine]] = [:]
        for routine in preloaded + user where seriesSection(routine) == nil {
            let display = normalizedName(routine.category) ?? uncategorizedName
            let k = key(display)
            if names[k] == nil { names[k] = display }
            buckets[k, default: []].append(routine)
        }

        let builtInKeys = Set(builtInNames.map { key($0) })
        let uncategorizedKey = key(uncategorizedName)

        let builtIn = builtInNames.map {
            RoutineFolder(name: $0, routines: buckets[key($0)] ?? [], isBuiltIn: true)
        }
        var userFolders = buckets.keys
            .filter { !builtInKeys.contains($0) && $0 != uncategorizedKey }
            .sorted { (names[$0] ?? "").localizedCaseInsensitiveCompare(names[$1] ?? "") == .orderedAscending }
            .map { RoutineFolder(name: names[$0] ?? $0, routines: buckets[$0] ?? [], isBuiltIn: false) }
        if let loose = buckets[uncategorizedKey], !loose.isEmpty {
            userFolders.append(RoutineFolder(name: uncategorizedName, routines: loose, isBuiltIn: false))
        }
        return (builtIn, userFolders)
    }

    /// Names worth offering as one-tap choices when filing a routine.
    static func suggestedNames(user: [SavedWorkoutRoutine]) -> [String] {
        let grouped = folders(preloaded: [], user: user)
        return builtInNames + grouped.user.filter { !$0.isUncategorized }.map(\.name)
    }

    static func renaming(_ routines: [SavedWorkoutRoutine], from old: String, to new: String) -> [SavedWorkoutRoutine] {
        let oldKey = key(old)
        let newName = normalizedName(new)
        return routines.map { routine in
            guard seriesSection(routine) == nil,
                  key(normalizedName(routine.category) ?? uncategorizedName) == oldKey else { return routine }
            var moved = routine
            moved.category = newName
            return moved
        }
    }

    static func removing(_ routines: [SavedWorkoutRoutine], category: String) -> [SavedWorkoutRoutine] {
        let target = key(category)
        return routines.filter { seriesSection($0) != nil || key(normalizedName($0.category) ?? uncategorizedName) != target }
    }
}

// MARK: - Saved Routine Store

@MainActor
@Observable
final class SavedRoutineStore {
    static let shared = SavedRoutineStore()
    private static let storageKey = "userSavedRoutines_v1"

    private(set) var routines: [SavedWorkoutRoutine] = []

    private init() {
        if let data = UserDefaults.appData.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([SavedWorkoutRoutine].self, from: data) {
            routines = decoded
        }
    }

    func save(_ routine: SavedWorkoutRoutine) {
        if let idx = routines.firstIndex(where: { $0.id == routine.id }) {
            routines[idx] = routine
        } else {
            routines.append(routine)
        }
        persist()
    }

    func delete(at offsets: IndexSet) {
        offsets.forEach { RoutineFeed.shared.noteDeleted(routines[$0]) }
        routines.remove(atOffsets: offsets)
        persist()
    }

    func delete(id: UUID) {
        routines.filter { $0.id == id }.forEach { RoutineFeed.shared.noteDeleted($0) }
        routines.removeAll { $0.id == id }
        persist()
    }

    func move(_ id: UUID, toCategory category: String?) {
        guard let idx = routines.firstIndex(where: { $0.id == id }) else { return }
        routines[idx].category = RoutineFolders.normalizedName(category)
        persist()
    }

    /// Gives series routines saved by earlier versions their series section.
    func moveSeriesFolders(feed: [FeedRoutine]) {
        let moved = RoutineFolders.movingSeriesFolders(in: routines, feed: feed)
        guard moved.map(\.series) != routines.map(\.series) else { return }
        routines = moved
        persist()
    }

    func renameCategory(from old: String, to new: String) {
        routines = RoutineFolders.renaming(routines, from: old, to: new)
        persist()
    }

    func deleteCategory(_ category: String) {
        routines = RoutineFolders.removing(routines, category: category)
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(routines) {
            UserDefaults.appData.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Pre-loaded Athlean-X Routines

enum PreloadedRoutines {
    static let all: [SavedWorkoutRoutine] = [morningStretches, bedtimeStretches, absWorkout]

    static let morningStretches = SavedWorkoutRoutine(
        name: "5 Stretches Every Morning",
        routineDescription: "A full-body morning stretch sequence to loosen up your hips, back, and lower body. Do this before you start your day.",
        source: "Athlean-X",
        sourceURL: "https://youtu.be/eU2y-i7mt5Q?si=3pNLFzsHEhxZgU3M",
        exercises: [
            SavedRoutineExercise(name: "Squat Fold",            duration: 60, singleSided: false, moveType: .hold),
            SavedRoutineExercise(name: "Side Bridge & Reach",   duration: 30, singleSided: true,  moveType: .hold),
            SavedRoutineExercise(name: "QL Pull Through",       duration: 30, singleSided: true,  moveType: .hold),
            SavedRoutineExercise(name: "Hip Switch & Lean",     duration: 30, singleSided: true,  moveType: .hold),
            SavedRoutineExercise(name: "London Bridge",         duration: 30, singleSided: true,  moveType: .move),
        ],
        accentColorName: "yellow",
        systemImage: "sunrise.fill",
        category: "Stretches",
        kind: .stretch
    )

    static let bedtimeStretches = SavedWorkoutRoutine(
        name: "Do This Right Before Bed",
        routineDescription: "A calming evening stretch routine to release tension and prepare your body for sleep.",
        source: "Athlean-X",
        sourceURL: "https://youtu.be/0JeQlfQ5iCg?si=_xYp3xxabq-H0omR",
        exercises: [
            SavedRoutineExercise(name: "Standing Calf Stretch",         duration: 30, singleSided: true,  moveType: .hold),
            SavedRoutineExercise(name: "Child's Pose",                  duration: 30, singleSided: false, moveType: .hold),
            SavedRoutineExercise(name: "Raised Forearms Child's Pose",   duration: 30, singleSided: false, moveType: .hold),
            SavedRoutineExercise(name: "Modified Pigeon Pose",          duration: 30, singleSided: true,  moveType: .hold),
            SavedRoutineExercise(name: "Supine Spinal Twist",           duration: 30, singleSided: true,  moveType: .hold),
        ],
        accentColorName: "indigo",
        systemImage: "moon.stars.fill",
        category: "Stretches",
        kind: .stretch
    )

    static let absWorkout = SavedWorkoutRoutine(
        name: "10 Minute Ab Workout",
        routineDescription: "A complete core circuit hitting every angle of your abs. 45 seconds on, 15 seconds rest. No equipment needed.",
        source: "Athlean-X",
        sourceURL: "https://youtu.be/i27K2ry9jEo?si=hetZqCfQWyWpgpXZ",
        exercises: [
            SavedRoutineExercise(name: "Crescent Tucks",         duration: 45, restDuration: 15, singleSided: false, restAfterEachSide: false, moveType: .move),
            SavedRoutineExercise(name: "Backward 7s",            duration: 45, restDuration: 15, singleSided: false, restAfterEachSide: false, moveType: .move),
            SavedRoutineExercise(name: "Swipers",                duration: 45, restDuration: 15, singleSided: false, restAfterEachSide: false, moveType: .move),
            SavedRoutineExercise(name: "Side Cycles",            duration: 45, restDuration: 15, singleSided: true,  restAfterEachSide: true,  moveType: .move),
            SavedRoutineExercise(name: "Mountain Hip Dips",      duration: 45, restDuration: 15, singleSided: false, restAfterEachSide: false, moveType: .move),
            SavedRoutineExercise(name: "Frog V-Ups",             duration: 45, restDuration: 15, singleSided: false, restAfterEachSide: false, moveType: .move),
            SavedRoutineExercise(name: "Side Scissor Crunches",  duration: 45, restDuration: 15, singleSided: true,  restAfterEachSide: true,  moveType: .move),
            SavedRoutineExercise(name: "Corpse Crunch",          duration: 45, restDuration: 0,  singleSided: false, restAfterEachSide: false, moveType: .move),
        ],
        accentColorName: "orange",
        systemImage: "figure.core.training",
        category: "Core",
        kind: .core
    )
}

// MARK: - Saved Routines List

extension SavedWorkoutRoutine {
    /// A copy with a fresh id (and fresh exercise ids), so it saves alongside the original
    /// rather than replacing it.
    func duplicated() -> SavedWorkoutRoutine {
        var copy = filed(name: name, category: category)
        copy.id = UUID()
        copy.series = series
        copy.exercises = exercises.map { exercise in
            var e = exercise
            e.id = UUID()
            return e
        }
        return copy
    }

    /// The same routine under a new name and folder (name and category are fixed at creation).
    func filed(name: String, category: String?) -> SavedWorkoutRoutine {
        SavedWorkoutRoutine(
            id: id,
            name: name,
            routineDescription: routineDescription,
            source: source,
            sourceURL: sourceURL,
            exercises: exercises,
            accentColorName: accentColorName,
            systemImage: systemImage,
            category: RoutineFolders.normalizedName(category),
            kind: kind
        )
    }
}

struct SavedRoutinesView: View {
    @State private var store = SavedRoutineStore.shared
    @State private var showingBuilder = false
    @State private var folderToRename: RoutineFolder?
    @State private var renameText = ""
    @State private var folderToDelete: RoutineFolder?
    @State private var programToRemove: RoutineSeries?
    @State private var showingImporter = false
    @State private var showImportAlert = false
    @State private var importAlertTitle = ""
    @State private var importAlertMessage = ""

    var body: some View {
        let grouped = RoutineFolders.folders(preloaded: PreloadedRoutines.all, user: store.routines)
        let added = RoutineFolders.series(user: store.routines)
        let programs = RoutineFeed.shared.programs
        List {
            // 3.0: finished sessions, the weekly streak and this week's totals.
            Section {
                NavigationLink {
                    HistoryView()
                } label: {
                    HistorySummaryRow()
                }
                .accessibilityIdentifier("saved.history")
            }

            // Routines added on the website (fitness/v1/routines.json). Browse them and tap Add
            // to copy one into its program below (or My Routines if it's in none).
            Section {
                NavigationLink {
                    BrowseRoutinesView()
                } label: {
                    BrowseRoutinesRow()
                }
                .accessibilityIdentifier("saved.browse")
            }

            Section("Built-in") {
                ForEach(grouped.builtIn) { folder in
                    NavigationLink {
                        SavedFolderView(folderID: folder.id)
                    } label: {
                        FolderRow(folder: folder)
                    }
                }
            }

            if !added.isEmpty {
                Section("My Programs") {
                    ForEach(added) { series in
                        let program = series.program(in: programs)
                        NavigationLink {
                            SavedProgramView(seriesID: series.id)
                        } label: {
                            ProgramRow(title: program?.title ?? series.name, source: program?.source,
                                       count: series.routines.count, look: series.routines.first)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                programToRemove = series
                            } label: {
                                Label("Remove Program", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        if let index = offsets.first { programToRemove = added[index] }
                    }
                }
            }

            Section {
                if grouped.user.isEmpty {
                    Text("Save a generated workout, a stretch routine, or one you build yourself and it shows up here, in the folder you choose.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(grouped.user) { folder in
                    NavigationLink {
                        SavedFolderView(folderID: folder.id)
                    } label: {
                        FolderRow(folder: folder)
                    }
                    .swipeActions(edge: .leading) {
                        if !folder.isUncategorized {
                            Button {
                                renameText = folder.name
                                folderToRename = folder
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                }
                .onDelete { offsets in
                    if let index = offsets.first { folderToDelete = grouped.user[index] }
                }
            } header: {
                Text("My Routines")
            }
        }
        .navigationTitle("Saved Routines")
        .toolbar {
#if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
#endif
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingImporter = true
                } label: {
                    Label("Import Routine", systemImage: "square.and.arrow.down")
                }
                Button {
                    showingBuilder = true
                } label: {
                    Label("Build Your Own", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $showingBuilder) {
            BuildYourOwnRoutineView()
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .alert(importAlertTitle, isPresented: $showImportAlert) {
            Button("OK") { }
        } message: {
            Text(importAlertMessage)
        }
        .alert("Rename Folder", isPresented: Binding(
            get: { folderToRename != nil },
            set: { if !$0 { folderToRename = nil } }
        )) {
            TextField("Folder name", text: $renameText)
            Button("Cancel", role: .cancel) { }
            Button("Rename") {
                if let folder = folderToRename,
                   RoutineFolders.normalizedName(renameText) != nil {
                    store.renameCategory(from: folder.name, to: renameText)
                }
            }
        }
        .confirmationDialog(
            "Delete this folder?",
            isPresented: Binding(
                get: { folderToDelete != nil },
                set: { if !$0 { folderToDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: folderToDelete
        ) { folder in
            Button("Delete \"\(folder.name)\" and \(folder.routines.count) routine\(folder.routines.count == 1 ? "" : "s")", role: .destructive) {
                store.deleteCategory(folder.name)
            }
        }
        .confirmationDialog(
            "Remove this program?",
            isPresented: Binding(
                get: { programToRemove != nil },
                set: { if !$0 { programToRemove = nil } }
            ),
            titleVisibility: .visible,
            presenting: programToRemove
        ) { series in
            Button("Remove \(series.routines.count) routine\(series.routines.count == 1 ? "" : "s")", role: .destructive) {
                series.routines.forEach { store.delete(id: $0.id) }
            }
        } message: { _ in
            Text("You can add it again from Browse Routines.")
        }
    }

    /// Reads a routine file (the current format, or an older exported workout) and files it in
    /// the folder named in the file, or Uncategorized. A routine can be moved afterwards from
    /// its folder's context menu.
    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            let fallbackName = url.deletingPathExtension().lastPathComponent
            guard let data = try? Data(contentsOf: url),
                  let routine = RoutineImport.parse(data, fallbackName: fallbackName.isEmpty ? "Imported Workout" : fallbackName) else {
                presentImportAlert(
                    title: "Couldn't Import",
                    message: "That file isn't a routine this app can read, or it has no exercises."
                )
                return
            }
            store.save(routine)
            let folder = RoutineFolders.seriesSection(routine)
                ?? RoutineFolders.normalizedName(routine.category) ?? RoutineFolders.uncategorizedName
            presentImportAlert(
                title: "Routine Imported",
                message: "\"\(routine.name)\" was added to \"\(folder)\"."
            )
        case .failure(let error):
            presentImportAlert(title: "Couldn't Import", message: error.localizedDescription)
        }
    }

    /// The file picker is still leaving when its completion runs, and an alert raised in that
    /// window can be dropped — so wait a beat.
    private func presentImportAlert(title: String, message: String) {
        importAlertTitle = title
        importAlertMessage = message
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            showImportAlert = true
        }
    }
}

private struct FolderRow: View {
    let folder: RoutineFolder

    private var tint: Color {
        switch folder.name {
        case "Stretches" where folder.isBuiltIn: return .teal
        case "Core" where folder.isBuiltIn: return .orange
        default: return folder.isUncategorized ? .gray : .indigo
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8)
                .fill(tint)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(.white)
                        .font(.title3)
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.name)
                    .font(.body)
                    .fontWeight(.medium)
                Text("\(folder.routines.count) routine\(folder.routines.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The routines in one folder. Looked up by id on every render rather than handed a snapshot,
/// so deleting or moving a routine updates the list — and a folder that empties out closes.
struct SavedFolderView: View {
    let folderID: String
    @State private var store = SavedRoutineStore.shared
    @State private var routineToMove: SavedWorkoutRoutine?
    @State private var routineToExport: SavedWorkoutRoutine?
    @Environment(\.dismiss) private var dismiss

    private var folder: RoutineFolder? {
        let grouped = RoutineFolders.folders(preloaded: PreloadedRoutines.all, user: store.routines)
        return (grouped.builtIn + grouped.user).first { $0.id == folderID }
    }

    private func isBuiltIn(_ routine: SavedWorkoutRoutine) -> Bool {
        PreloadedRoutines.all.contains { $0.id == routine.id }
    }

    var body: some View {
        let current = folder
        List {
            if let current, !current.routines.isEmpty {
                ForEach(current.routines) { routine in
                    SavedRoutineLink(
                        routine: routine,
                        isBuiltIn: isBuiltIn(routine),
                        onExport: { routineToExport = routine },
                        onMove: { routineToMove = routine }
                    )
                }
            } else {
                Text("No routines in this folder.")
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(current?.name ?? "Folder")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        .onChange(of: current == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .routineMovingAndExporting(moving: $routineToMove, exporting: $routineToExport)
    }
}

/// The routines in one added program. Looked up by id on every render, like `SavedFolderView`.
private struct SavedProgramView: View {
    let seriesID: String
    @State private var store = SavedRoutineStore.shared
    @State private var routineToMove: SavedWorkoutRoutine?
    @State private var routineToExport: SavedWorkoutRoutine?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let series = RoutineFolders.series(user: store.routines).first { $0.id == seriesID }
        let program = series?.program(in: RoutineFeed.shared.programs)
        let names = program?.shortNames ?? [:]
        List {
            ForEach(series?.routines ?? []) { routine in
                SavedRoutineLink(
                    routine: routine,
                    title: routine.feedID.flatMap { names[$0] },
                    isBuiltIn: false,
                    onExport: { routineToExport = routine },
                    onMove: { routineToMove = routine }
                )
            }
        }
        .navigationTitle(program?.title ?? series?.name ?? "Program")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        .onChange(of: series == nil) { _, isGone in
            if isGone { dismiss() }
        }
        .routineMovingAndExporting(moving: $routineToMove, exporting: $routineToExport)
    }
}

/// One saved routine's row: opens the routine, with Export, Change Folder and Delete on swipe
/// and in the context menu. Shared by folders and programs.
private struct SavedRoutineLink: View {
    let routine: SavedWorkoutRoutine
    /// Shown instead of the routine's name, without the part its program's names share.
    var title: String?
    let isBuiltIn: Bool
    let onExport: () -> Void
    let onMove: () -> Void

    var body: some View {
        NavigationLink(destination: SavedRoutineDetailView(routine: routine)) {
            RoutineRow(routine: routine, title: title, showsSource: title == nil)
        }
        .swipeActions(edge: .leading) {
            Button(action: onExport) {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .tint(.green)
        }
        .swipeActions(edge: .trailing) {
            if !isBuiltIn {
                Button(role: .destructive) {
                    SavedRoutineStore.shared.delete(id: routine.id)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .contextMenu {
            Button(action: onExport) {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            if !isBuiltIn {
                Button(action: onMove) {
                    Label("Change Folder…", systemImage: "folder")
                }
                Button(role: .destructive) {
                    SavedRoutineStore.shared.delete(id: routine.id)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }
}

/// Presents the Change Folder sheet and the file exporter for `SavedRoutineLink` rows.
private struct RoutineMovingAndExporting: ViewModifier {
    @Binding var moving: SavedWorkoutRoutine?
    @Binding var exporting: SavedWorkoutRoutine?
    // Held separately so the document outlives the picker closing.
    @State private var document: RoutineDocument?
    @State private var filename = "Routine"
    @State private var showingExporter = false

    func body(content: Content) -> some View {
        content
            .onChange(of: exporting?.id) { _, _ in
                guard let routine = exporting else { return }
                // Slashes would read as folders in the suggested filename.
                filename = routine.name.replacingOccurrences(of: "/", with: "-")
                document = RoutineDocument(routine: routine)
                showingExporter = true
                exporting = nil
            }
            .fileExporter(
                isPresented: $showingExporter,
                document: document,
                contentType: .json,
                defaultFilename: filename
            ) { result in
                if case .failure(let error) = result {
                    print("Routine export failed: \(error.localizedDescription)")
                }
                document = nil
            }
            .sheet(item: $moving) { routine in
                SaveRoutinePromptView(
                    title: "Change Folder",
                    initialName: routine.name,
                    initialCategory: routine.category ?? "",
                    showsName: false,
                    confirmLabel: "Move",
                    seriesName: routine.series
                ) { _, category in
                    SavedRoutineStore.shared.move(routine.id, toCategory: category)
                }
            }
    }
}

private extension View {
    func routineMovingAndExporting(moving: Binding<SavedWorkoutRoutine?>, exporting: Binding<SavedWorkoutRoutine?>) -> some View {
        modifier(RoutineMovingAndExporting(moving: moving, exporting: exporting))
    }
}

/// Free-text folder field with the existing folders offered as one-tap choices, so reusing a
/// folder doesn't depend on retyping its name exactly.
struct CategoryField: View {
    @Binding var text: String
    @State private var store = SavedRoutineStore.shared

    var body: some View {
        TextField("Folder (optional)", text: $text)
#if os(iOS)
            .textInputAutocapitalization(.words)
#endif
        let suggestions = RoutineFolders.suggestedNames(user: store.routines)
        OverflowScrollRow(items: suggestions) { name in
            let isSelected = RoutineFolders.key(text) == RoutineFolders.key(name)
            Button { text = name } label: {
                Text(name)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(isSelected ? Color.blue : Color.gray.opacity(0.15))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

/// "Save as Routine" prompt: a name and an optional folder. Also reused, without the name
/// field, to move an existing routine to another folder.
struct SaveRoutinePromptView: View {
    let title: String
    var showsName = true
    var confirmLabel = "Save"
    /// Set when moving a series routine: leaving the folder blank puts it in its series section.
    var seriesName: String?
    let onSave: (String, String?) -> Void

    @State private var name: String
    @State private var category: String
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        initialName: String,
        initialCategory: String = "",
        showsName: Bool = true,
        confirmLabel: String = "Save",
        seriesName: String? = nil,
        onSave: @escaping (String, String?) -> Void
    ) {
        self.title = title
        self.showsName = showsName
        self.confirmLabel = confirmLabel
        self.seriesName = seriesName
        self.onSave = onSave
        _name = State(initialValue: initialName)
        _category = State(initialValue: initialCategory)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                if showsName {
                    Section("Name") {
                        TextField("Routine Name", text: $name)
                    }
                }
                Section {
                    CategoryField(text: $category)
                } header: {
                    Text("Folder")
                } footer: {
                    Text(seriesName.map { "Leave blank to keep it in the \($0) section." }
                         ?? "Leave blank to file it under Uncategorized.")
                }
            }
            .groupedFormOnMac()
            .navigationTitle(title)
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmLabel) {
                        onSave(trimmedName, RoutineFolders.normalizedName(category))
                        dismiss()
                    }
                    .disabled(showsName && trimmedName.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .macSheetSize(minWidth: 440, minHeight: 300)
    }
}

struct RoutineRow: View {
    let routine: SavedWorkoutRoutine
    /// Shown instead of the routine's name, e.g. without the part its program's names share.
    var title: String?
    var showsSource = true

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8)
                .fill(routine.accentColor)
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: routine.systemImage)
                        .foregroundStyle(.white)
                        .font(.title3)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(title ?? routine.name)
                    .font(.body)
                    .fontWeight(.medium)
                HStack(spacing: 6) {
                    if showsSource {
                        Text(routine.source)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("\(routine.exercises.count) exercises")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(routine.formattedDuration)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Routine Detail

struct SavedRoutineDetailView: View {
    let routine: SavedWorkoutRoutine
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
    @State private var selectedIntention: WorkoutIntention = .generalFitness

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // Header card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(routine.source)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            Text(routine.name)
                                .font(.title2)
                                .fontWeight(.bold)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(routine.formattedDuration)
                                .font(.title3)
                                .fontWeight(.semibold)
                                .foregroundStyle(routine.accentColor)
                            Text("total")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !routine.routineDescription.isEmpty {
                        Text(routine.routineDescription)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !routine.sourceURL.isEmpty, let url = URL(string: routine.sourceURL) {
                        Link(destination: url) {
                            Label("Watch on YouTube", systemImage: "play.rectangle.fill")
                                .font(.caption)
                                .foregroundStyle(routine.accentColor)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding()
                .background(.gray.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // Exercise list
                VStack(alignment: .leading, spacing: 8) {
                    Text("Exercises")
                        .font(.title3)
                        .fontWeight(.semibold)

                    ForEach(Array(routine.exercises.enumerated()), id: \.offset) { index, ex in
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 22, alignment: .trailing)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(ex.name)
                                    .font(.subheadline)
                                HStack(spacing: 6) {
                                    Text(ex.moveType.rawValue)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(ex.moveType == .hold ? Color.teal.opacity(0.15) : Color.orange.opacity(0.15))
                                        .foregroundStyle(ex.moveType == .hold ? .teal : .orange)
                                        .clipShape(Capsule())
                                    if ex.singleSided {
                                        Text("Each side")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(ex.duration)s")
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                                    .foregroundStyle(routine.accentColor)
                                if ex.restDuration > 0 {
                                    Text("+ \(ex.restDuration)s rest")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(.gray.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                // Intention — frames the HR-zone targets and recap for this session, same as
                // the generator's own Intention picker (WorkoutGeneratorView.swift). Stretching
                // has no HR-zone target to frame, so stretch routines skip it.
                if !routine.isFlexibilitySession {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Intention")
                            .font(.title3)
                            .fontWeight(.semibold)
                        OverflowScrollRow(items: WorkoutIntention.allCases) { intent in
                            Button { selectedIntention = intent } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: intent.icon)
                                        .font(.subheadline)
                                    Text(intent.rawValue)
                                        .font(.caption2)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(selectedIntention == intent ? intent.bannerColor : Color.gray.opacity(0.1))
                                .foregroundStyle(selectedIntention == intent ? .white : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Start button
                Button {
                    playerIsFullScreen = prefersFullScreenPlayer
                    showingPlayer = true
                } label: {
                    HStack {
                        Image(systemName: "play.fill")
                        Text("Start Routine")
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(routine.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.top, 4)
            }
            .padding()
        }
        .navigationTitle(routine.name)
#if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        // Compact width keeps the sheet; regular width goes full screen.
        .sheet(isPresented: Binding(
            get: { showingPlayer && !playerIsFullScreen },
            set: { showingPlayer = $0 }
        )) {
            SavedRoutinePlayerView(routine: routine, intention: selectedIntention)
        }
#if os(iOS)
        .fullScreenCover(isPresented: Binding(
            get: { showingPlayer && playerIsFullScreen },
            set: { showingPlayer = $0 }
        )) {
            SavedRoutinePlayerView(routine: routine, intention: selectedIntention)
        }
#endif
    }
}

// MARK: - History row

/// The Saved tab's way into History: the streak and this week at a glance.
private struct HistorySummaryRow: View {
    @State private var history = WorkoutHistoryStore.shared

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "flame.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("History").font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        let week = history.thisWeek
        let streak = history.streakWeeks
        guard !history.entries.isEmpty else { return "Finished sessions show up here" }
        let workouts = week.workouts == 1 ? "1 workout" : "\(week.workouts) workouts"
        return "\(streak)-week streak · \(workouts), \(week.minutes) min this week"
    }
}

// MARK: - Saved Routine Player

/// Plays a saved or built-in routine. 3.0: a thin wrapper — the routine is compiled to a session
/// plan and run by the shared `SessionPlayerView`, the same player generated workouts and
/// stretches use. (Its 2.x player kept its own step list, which rested after the last exercise.)
struct SavedRoutinePlayerView: View {
    let routine: SavedWorkoutRoutine
    var intention: WorkoutIntention = .generalFitness

    var body: some View {
        SessionPlayerView(plan: plan, options: options)
    }

    private var plan: SessionPlan {
        #if canImport(HealthKit)
        let activity: UInt? = routine.resolvedActivityType(intention: intention).rawValue
        #else
        let activity: UInt? = nil
        #endif
        return PlanCompiler.compile(routine: routine.exercises, title: routine.name, activityTypeRaw: activity)
    }

    private var options: SessionOptions {
        let stretching = routine.isFlexibilitySession
        return SessionOptions(
            intention: stretching ? nil : intention,
            focusAreas: routine.kind == .core ? ["Core"] : [],
            tint: routine.accentColor,
            noun: stretching ? "Stretch" : "Exercise",
            navigationTitle: routine.name,
            completeTitle: stretching ? "Stretch Complete!" : "Workout Complete!",
            symbol: stretching ? "figure.flexibility" : routine.systemImage,
            showsIntentionBanner: !stretching,
            showsMoveType: stretching
        )
    }
}
