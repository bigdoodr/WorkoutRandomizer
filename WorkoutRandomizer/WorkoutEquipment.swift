//  WorkoutEquipment.swift
//  Bodyweight WorkoutRandomizer
//
//  The equipment buttons on the Generate tab. The catalog names what an exercise needs with a
//  label ("Resistance Band"); this gives each label its button text and SF Symbol, and decides
//  which exercises the chosen equipment allows.

import Foundation

nonisolated struct WorkoutEquipment: Identifiable, Equatable, Sendable {
    /// The catalog's label. "None" stands for exercises that need nothing.
    let id: String
    /// Short text for the button.
    let title: String
    /// SF Symbol name.
    let icon: String

    static let none = "None"

    /// Equipment an exercise can go without: jump rope moves work just as well with an imaginary rope.
    static let optional: Set<String> = ["Jump Rope"]

    /// Every label the app has a symbol for, in button order.
    private static let known: [WorkoutEquipment] = [
        WorkoutEquipment(id: none, title: "None", icon: "nosign"),
        WorkoutEquipment(id: "Chair/Box/Bench", title: "Chair / Box", icon: "chair"),
        WorkoutEquipment(id: "Pull-Up Bar", title: "Pull-Up Bar", icon: "figure.play"),
        WorkoutEquipment(id: "Resistance Band", title: "Bands", icon: "lasso"),
        WorkoutEquipment(id: "Ab Roller", title: "Ab Roller", icon: "circle.dotted.circle"),
        WorkoutEquipment(id: "Exercise Ball", title: "Exercise Ball", icon: "circle.fill"),
        WorkoutEquipment(id: "Slam Ball", title: "Slam Ball", icon: "basketball.fill"),
        WorkoutEquipment(id: "Jump Rope", title: "Jump Rope", icon: "figure.jumprope"),
    ]

    /// The buttons to show: "None", then whatever the given exercises use. The catalog updates
    /// from the site between app releases, so equipment without exercises yet has no button, and
    /// a label this version doesn't know gets a plain one at the end.
    static func options(for exercises: some Sequence<Exercise>) -> [WorkoutEquipment] {
        let used = Set(exercises.flatMap(\.equipment)).union([none])
        let unknown = used.subtracting(known.map(\.id)).sorted()
        return known.filter { used.contains($0.id) }
            + unknown.map { WorkoutEquipment(id: $0, title: $0, icon: "dumbbell") }
    }
}

nonisolated extension Exercise {
    /// Whether the exercise belongs in the Exercises tab when it's filtered to `filter`: it uses
    /// any of the chosen equipment, or "None" is chosen and it can be done without any.
    /// An empty filter matches everything.
    func matches(equipmentFilter filter: Set<String>) -> Bool {
        if filter.isEmpty || !filter.isDisjoint(with: equipment) { return true }
        return filter.contains(WorkoutEquipment.none) && isAvailable(with: [WorkoutEquipment.none])
    }

    /// Whether `owned` covers everything the exercise needs. An exercise that needs nothing
    /// lists "None", so turning that button off leaves only the moves that use equipment.
    /// Optional equipment that isn't owned counts as needing nothing.
    func isAvailable(with owned: Set<String>) -> Bool {
        equipment.allSatisfy { item in
            owned.contains(item)
                || (WorkoutEquipment.optional.contains(item) && owned.contains(WorkoutEquipment.none))
        }
    }
}
