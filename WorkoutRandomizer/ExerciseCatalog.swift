// ExerciseCatalog.swift
// Manages the exercise catalog. It comes from the site's exercise database,
// fitness/v1/exercises.json, through the shared FitnessData package: the copy bundled in the
// app, the last download, and a fresh check at launch, at most once an hour. When new exercises/videos are
// added to the site, the app picks them up automatically.
//
// The old catalog file (/exercises.json, bundled as exercises.json) is kept only as a last
// resort, for a build whose new file is missing or unreadable.
//
// Test builds can read a draft branch: add the launch argument
//   -FitnessDataBaseURL https://raw.githubusercontent.com/bigdoodr/bigdoodr.github.io/<branch>/fitness/v1/
// (see Packages/FitnessData/README.md). Such builds check for a new file on every launch.

import FitnessData
import Foundation
import Observation

// MARK: - Codable Models

struct CatalogExercise: Codable, Equatable {
    let name: String
    let videoPath: String?
    let equipment: [String]?
    let singleSided: Bool?
    let isMovement: Bool?
    let additionalCategories: [String]?
    /// Which workout focus areas this stretch actually addresses, used to match warm-ups and
    /// cool-downs to the routine. Absent means "suits any focus" and acts as a fallback.
    let relatedFocusAreas: [String]?

    func renamed(to newName: String) -> CatalogExercise {
        CatalogExercise(
            name: newName,
            videoPath: videoPath,
            equipment: equipment,
            singleSided: singleSided,
            isMovement: isMovement,
            additionalCategories: additionalCategories,
            relatedFocusAreas: relatedFocusAreas
        )
    }
}

struct CatalogData: Codable, Equatable {
    let focusAreas: [String]
    let difficulties: [String]
    let exercises: [String: [String: [CatalogExercise]]]
}

// MARK: - Renamed exercises

/// Catalog names that were retired in favour of another entry for the same exercise. Saved
/// routines, the My List queue and favorites store exercises by name, so a name that leaves
/// the catalog is still resolved through this map instead of losing its video.
/// Add an entry here, and ship it, before the old name is removed from the site's files.
enum RenamedExercises {
    static let currentName: [String: String] = [
        "Hip Flexor Lunge Stretch": "Hip Flexor Stretch",
        "Calf & Hamstring Wall Stretch": "Standing Calf Stretch",
        "Low Alternating Reverse Lunges": "Sprinter Plyo Lunges",
        "Lateral Shuffles": "Lateral Shuffles to Squats",
        "Skier Hops": "Ice Skaters",
    ]

    /// The catalog name to use for `name`: its replacement if it was retired, else itself.
    static func canonical(_ name: String) -> String {
        currentName[name] ?? name
    }

    /// `catalog` with its current names. The app can have a rename before the site's file does,
    /// so a retired name still listed there takes its new one. If the replacement is listed too,
    /// the retired entry is dropped instead of showing the exercise twice.
    static func apply(to catalog: CatalogData) -> CatalogData {
        let listed = Set(catalog.exercises.values.flatMap { $0.values.joined() }.map(\.name))
        return CatalogData(
            focusAreas: catalog.focusAreas,
            difficulties: catalog.difficulties,
            exercises: catalog.exercises.mapValues { levels in
                levels.mapValues { entries in
                    entries.compactMap { entry in
                        guard let current = currentName[entry.name] else { return entry }
                        return listed.contains(current) ? nil : entry.renamed(to: current)
                    }
                }
            }
        )
    }
}

// MARK: - ExerciseCatalog

@MainActor
@Observable
final class ExerciseCatalog {
    static let shared = ExerciseCatalog()

    /// The current exercise catalog data, ready to use.
    private(set) var data: CatalogData

    /// True while a remote fetch is in progress.
    private(set) var isLoading = false

    /// Non-nil if the most recent remote fetch failed (informational only; cached/bundled data is still used).
    private(set) var lastError: Error?

    /// The exercise database behind the catalog, for what the catalog itself doesn't carry:
    /// form cues, muscles and aliases. Nil only when the app fell back to the old catalog file.
    private(set) var library: ExerciseLibrary?

    /// The database entry for a catalog name (a retired name resolves to its replacement), or
    /// nil for a name the database doesn't have, such as one of the user's own exercises.
    func entry(named name: String) -> ExerciseEntry? {
        library?.exercise(named: RenamedExercises.canonical(name))
    }

    /// The exercise's form cues, in order. Empty when it has none yet.
    func cues(for name: String) -> [String] {
        entry(named: name)?.cues ?? []
    }

    /// Display names for muscle ids, such as "glutes" -> "Glutes".
    func muscleNames(_ ids: [String]) -> [String] {
        let all = library?.file.muscles ?? []
        return ids.map { id in all.first { $0.id == id }?.name ?? id.capitalized }
    }

    // Convenience accessors matching the old hardcoded properties
    var focusAreas: [String] { data.focusAreas }
    var difficulties: [String] { data.difficulties }
    var exercises: [String: [String: [Exercise]]] {
        data.exercises.mapValues { difficultyDict in
            difficultyDict.mapValues { catalogExercises in
                catalogExercises.map { Exercise(name: $0.name, videoPath: $0.videoPath, equipment: $0.equipment ?? ["None"], singleSided: $0.singleSided ?? false, isMovement: $0.isMovement ?? false, relatedFocusAreas: $0.relatedFocusAreas ?? []) }
            }
        }
    }

    /// Exercises keyed by secondary category (from additionalCategories), for stretch pool building.
    var exercisesByAdditionalCategory: [String: [Exercise]] {
        var result: [String: [Exercise]] = [:]
        for (_, difficultyDict) in data.exercises {
            for (_, catalogExercises) in difficultyDict {
                for ce in catalogExercises {
                    guard let additional = ce.additionalCategories else { continue }
                    let ex = Exercise(name: ce.name, videoPath: ce.videoPath, equipment: ce.equipment ?? ["None"], singleSided: ce.singleSided ?? false, isMovement: ce.isMovement ?? false, relatedFocusAreas: ce.relatedFocusAreas ?? [])
                    for category in additional {
                        result[category, default: []].append(ex)
                    }
                }
            }
        }
        return result
    }

    /// Exercises keyed by secondary category then difficulty (from additionalCategories),
    /// for pulling cross-tagged bonus exercises (e.g. "Cardio") into a difficulty-filtered pool.
    var exercisesByAdditionalCategoryAndDifficulty: [String: [String: [Exercise]]] {
        var result: [String: [String: [Exercise]]] = [:]
        for (_, difficultyDict) in data.exercises {
            for (level, catalogExercises) in difficultyDict {
                for ce in catalogExercises {
                    guard let additional = ce.additionalCategories else { continue }
                    let ex = Exercise(name: ce.name, videoPath: ce.videoPath, equipment: ce.equipment ?? ["None"], singleSided: ce.singleSided ?? false, isMovement: ce.isMovement ?? false, relatedFocusAreas: ce.relatedFocusAreas ?? [])
                    for category in additional {
                        result[category, default: [:]][level, default: []].append(ex)
                    }
                }
            }
        }
        return result
    }

    /// Flat dictionary of exercise name -> video path, for VideoManager.
    var videoPaths: [String: String] {
        var result: [String: String] = [:]
        for (_, difficultyDict) in data.exercises {
            for (_, exerciseList) in difficultyDict {
                for exercise in exerciseList {
                    if let path = exercise.videoPath {
                        result[exercise.name] = path
                    }
                }
            }
        }
        return result
    }

    /// The site's exercise database, read through the shared package.
    private static let databaseFile = RemoteFile<ExerciseFile>(
        fileName: "exercises.json",
        bundledData: { Bundle.main.url(forResource: "fitness-exercises", withExtension: "json").flatMap { try? Data(contentsOf: $0) } },
        // An unchanged file costs one small request, so new exercises can show up the same day.
        minimumInterval: 60 * 60
    )

    private init() {
        // Load the best available data synchronously so the UI is never empty:
        // 1. The exercise database: its last download or the bundled copy, whichever is newer
        // 2. The old catalog file (bundled exercises.json), only if the database can't be read
        let localFile: ExerciseFile?
        #if DEBUG
        // Screenshot mode never uses a downloaded copy, so a capture is repeatable.
        if ScreenshotMode.isActive {
            localFile = Bundle.main.url(forResource: "fitness-exercises", withExtension: "json")
                .flatMap { try? Data(contentsOf: $0) }
                .flatMap { Self.databaseFile.decode($0) }
        } else {
            localFile = Self.databaseFile.loadLocal()?.file
        }
        #else
        localFile = Self.databaseFile.loadLocal()?.file
        #endif
        if let file = localFile, let converted = Self.catalogData(from: file) {
            data = converted
            library = ExerciseLibrary(file)
        } else {
            data = Self.loadBundled()
        }
    }

    /// Check the site for a newer exercise database. Call this on app launch.
    func refresh() async {
        #if DEBUG
        if ScreenshotMode.isActive { return }
        #endif
        isLoading = true
        lastError = nil

        switch await Self.databaseFile.refresh(force: FitnessSource.isOverridden()) {
        case .updated(let file):
            if let decoded = Self.catalogData(from: file) {
                if decoded != data { data = decoded }
                // Cues and aliases can change without the catalog changing.
                library = ExerciseLibrary(file)
            }
        case .failed(let error):
            // The app continues with the downloaded or bundled copy.
            lastError = error
            print("ExerciseCatalog: exercise database check failed, using the local copy. Error: \(error.localizedDescription)")
        case .ignored(let reason):
            print("ExerciseCatalog: ignored a download: \(reason)")
        case .skipped, .unchanged:
            break
        }

        isLoading = false
    }

    /// WorkoutRandomizer's catalog as the exercise database describes it.
    private static func catalogData(from file: ExerciseFile) -> CatalogData? {
        guard let catalog = WorkoutRandomizerCatalog(file), !catalog.exercises.isEmpty else { return nil }
        return RenamedExercises.apply(to: CatalogData(
            focusAreas: catalog.focusAreas,
            difficulties: catalog.difficulties,
            exercises: catalog.exercises.mapValues { levels in
                levels.mapValues { entries in
                    entries.map {
                        CatalogExercise(
                            name: $0.name,
                            videoPath: $0.videoPath,
                            equipment: $0.equipment,
                            singleSided: $0.singleSided,
                            isMovement: $0.isMovement,
                            additionalCategories: $0.additionalCategories,
                            relatedFocusAreas: $0.relatedFocusAreas
                        )
                    }
                }
            }
        ))
    }

    // MARK: - Last-resort fallback

    /// The old catalog file bundled in the app.
    private static func loadBundled() -> CatalogData {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json"),
              let jsonData = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CatalogData.self, from: jsonData) else {
            fatalError("Missing or invalid bundled exercises.json — the app cannot function without exercise data.")
        }
        return RenamedExercises.apply(to: decoded)
    }
}
