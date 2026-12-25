// RoutineFeed.swift
// Routines Casey adds to the site's routine file (fitness/v1/routines.json), read through the
// shared FitnessData package: the copy bundled in the app, the last download, and a fresh check
// at most once a day (every launch in a test build pointed at a draft branch).
//
// Routines that are already built into the app carry `builtIn` in the file and are never added
// a second time. FeedInbox remembers which feed routines were added or deleted, so a routine is
// added once and one the person deleted stays deleted.

import FitnessData
import Foundation
import Observation

@MainActor
@Observable
final class RoutineFeed {
    static let shared = RoutineFeed()

    /// The routine file in use: the newer of the last download and the bundled copy.
    private(set) var file: RoutineFile?

    private static let inboxKey = "routineFeedInbox_v1"
    private var inbox: FeedInbox

    private static let routineFile = RemoteFile<RoutineFile>(
        fileName: "routines.json",
        bundledData: { Bundle.main.url(forResource: "fitness-routines", withExtension: "json").flatMap { try? Data(contentsOf: $0) } }
    )

    private init() {
        file = Self.routineFile.loadLocal()?.file
        inbox = FeedInbox.load(from: .standard, key: Self.inboxKey)
    }

    /// Check the site for a newer routine file. Call this on app launch; pass `force` when the
    /// person asks (pull to refresh), which skips the once-a-day limit.
    func refresh(force: Bool = false) async {
        SavedRoutineStore.shared.moveSeriesFolders(feed: routines)
        switch await Self.routineFile.refresh(force: force || FitnessSource.isOverridden()) {
        case .updated(let newer):
            file = newer
            SavedRoutineStore.shared.moveSeriesFolders(feed: routines)
        case .failed(let error):
            print("RoutineFeed: routine file check failed, using the local copy. Error: \(error.localizedDescription)")
        case .ignored(let reason):
            print("RoutineFeed: ignored a download: \(reason)")
        case .skipped, .unchanged:
            break
        }
    }

    /// Every routine in the file that this app can play.
    var routines: [FeedRoutine] { file?.routines(for: .workoutRandomizer) ?? [] }

    /// What the Browse screen lists: routines from the site that aren't built into the app.
    var browsable: [FeedRoutine] {
        routines.filter { $0.builtInID(for: .workoutRandomizer) == nil && SavedWorkoutRoutine(feed: $0) != nil }
    }

    /// The Browse screen's rows: a series, or a routine in none.
    var programs: [RoutineProgram] { RoutineProgram.programs(in: browsable) }

    /// How many of those aren't in Saved yet.
    var notYetAddedCount: Int { browsable.filter { !isInSaved($0) }.count }

    /// Routines not yet added to Saved, not deleted, and not already built into the app.
    var pending: [FeedRoutine] {
        file.map { inbox.pending(in: $0, app: .workoutRandomizer) } ?? []
    }

    /// True when this routine is in Saved now.
    func isInSaved(_ routine: FeedRoutine) -> Bool {
        SavedRoutineStore.shared.routines.contains { $0.feedID == routine.id }
    }

    /// Copies a feed routine into Saved. Does nothing if it's already there.
    @discardableResult
    func addToSaved(_ routine: FeedRoutine) -> Bool {
        guard !isInSaved(routine), let saved = SavedWorkoutRoutine(feed: routine) else { return false }
        SavedRoutineStore.shared.save(saved)
        inbox.markAdded(routine)
        inbox.save(to: .standard, key: Self.inboxKey)
        return true
    }

    /// Called when a routine is deleted from Saved, so a feed routine stays deleted.
    func noteDeleted(_ routine: SavedWorkoutRoutine) {
        guard let feedID = routine.feedID else { return }
        inbox.markRemoved(feedID)
        inbox.save(to: .standard, key: Self.inboxKey)
    }
}

extension SavedWorkoutRoutine {
    /// A saved routine made from a feed routine, or nil if WorkoutRandomizer can't play it.
    init?(feed: FeedRoutine) {
        guard feed.isPlayable(in: .workoutRandomizer) else { return nil }
        let exercises = feed.steps.compactMap { step -> SavedRoutineExercise? in
            guard let seconds = step.seconds, seconds > 0 else { return nil }
            return SavedRoutineExercise(
                name: RenamedExercises.canonical(step.name),
                duration: seconds,
                restDuration: step.rest ?? 0,
                singleSided: step.isTwoSided,
                restAfterEachSide: step.restEachSide ?? false,
                moveType: step.isMove ? .move : .hold
            )
        }
        guard !exercises.isEmpty else { return nil }
        self.init(
            name: feed.name,
            routineDescription: feed.description ?? "",
            source: feed.credit?.name ?? "",
            sourceURL: feed.credit?.url ?? "",
            exercises: exercises,
            accentColorName: feed.accent ?? "blue",
            systemImage: feed.icon ?? "figure.flexibility",
            // A series routine goes in its series' section instead of a folder.
            category: feed.series == nil ? RoutineFolders.normalizedName(feed.category) : nil,
            kind: feed.kind.flatMap(SavedRoutineKind.init(rawValue:))
        )
        feedID = feed.id
        feedRevision = feed.revision
        series = RoutineFolders.normalizedName(feed.series)
    }
}
