// swift-tools-version: 5.10
// FitnessData: the exercise database and hosted routine feed shared by Bodyweight
// WorkoutRandomizer and ExpandableExerciseTimer. Foundation only, so it builds for iPhone,
// Apple Watch and Mac, and its tests run on Linux.
import PackageDescription

let package = Package(
    name: "FitnessData",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14), .visionOS(.v1)],
    products: [
        .library(name: "FitnessData", targets: ["FitnessData"]),
    ],
    targets: [
        .target(name: "FitnessData"),
        .testTarget(name: "FitnessDataTests", dependencies: ["FitnessData"]),
    ]
)
