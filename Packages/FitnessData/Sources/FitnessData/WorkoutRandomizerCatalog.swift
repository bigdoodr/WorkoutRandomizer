import Foundation

/// The file-level lists WorkoutRandomizer needs in order.
public struct WorkoutRandomizerLists: Codable, Equatable, Sendable {
    public var focusAreas: [String]
    public var difficulties: [String]
}

/// WorkoutRandomizer's own fields on an exercise, kept exactly as its older catalog had them.
public struct WorkoutRandomizerFields: Codable, Equatable, Sendable {
    /// Each `[focus area, level]` list the exercise appears in, with the app's level names.
    public var listedUnder: [[String]]
    public var extraCategories: [String]?
    public var relatedFocusAreas: [String]?
    /// `move` or `hold`; only set on warm-up, cool-down and stretch exercises.
    public var mode: String?
    public var singleSided: Bool?
    /// The app's own equipment labels, such as `Chair/Box/Bench`. Absent means none.
    public var equipment: [String]?
}

/// One exercise in WorkoutRandomizer's catalog layout (the shape of `/exercises.json`).
public struct WorkoutRandomizerCatalogEntry: Codable, Equatable, Sendable {
    public var name: String
    public var videoPath: String?
    public var equipment: [String]?
    public var singleSided: Bool?
    public var isMovement: Bool?
    public var additionalCategories: [String]?
    public var relatedFocusAreas: [String]?
}

/// WorkoutRandomizer's catalog layout: focus area, then level, then exercises.
public struct WorkoutRandomizerCatalog: Codable, Equatable, Sendable {
    public var focusAreas: [String]
    public var difficulties: [String]
    public var exercises: [String: [String: [WorkoutRandomizerCatalogEntry]]]

    /// Rebuilds the catalog from the shared file. Nil when the file has no WorkoutRandomizer
    /// lists. Exercises keep the file's order within each list.
    public init?(_ file: ExerciseFile) {
        guard let lists = file.workoutRandomizer else { return nil }
        focusAreas = lists.focusAreas
        difficulties = lists.difficulties
        var grouped: [String: [String: [WorkoutRandomizerCatalogEntry]]] = [:]
        for exercise in file.exercises {
            guard let wr = exercise.workoutRandomizer, exercise.apps.contains(.workoutRandomizer) else { continue }
            let entry = WorkoutRandomizerCatalogEntry(
                name: exercise.name,
                videoPath: exercise.video,
                equipment: (wr.equipment?.isEmpty ?? true) ? ["None"] : wr.equipment,
                singleSided: wr.singleSided,
                isMovement: wr.mode.map { $0 == "move" },
                additionalCategories: (wr.extraCategories?.isEmpty ?? true) ? nil : wr.extraCategories,
                relatedFocusAreas: (wr.relatedFocusAreas?.isEmpty ?? true) ? nil : wr.relatedFocusAreas
            )
            for pair in wr.listedUnder where pair.count == 2 {
                grouped[pair[0], default: [:]][pair[1], default: []].append(entry)
            }
        }
        exercises = grouped
    }

    public init(focusAreas: [String], difficulties: [String], exercises: [String: [String: [WorkoutRandomizerCatalogEntry]]]) {
        self.focusAreas = focusAreas
        self.difficulties = difficulties
        self.exercises = exercises
    }
}
