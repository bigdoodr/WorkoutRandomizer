import Foundation

/// Which app is reading the files. The files mark each exercise and routine with the apps that
/// can use it.
public enum FitnessApp: String, Codable, Sendable, CaseIterable {
    /// Bodyweight WorkoutRandomizer.
    case workoutRandomizer = "bwwr"
    /// ExpandableExerciseTimer.
    case exerciseTimer = "eet"
}

/// Where the hosted files live.
///
/// Release builds read `https://bigdoodr.github.io/fitness/v1/`. A test build can point at
/// another copy (such as a draft branch on GitHub) without a code change, by either:
/// - the launch argument `-FitnessDataBaseURL <url>` (Xcode: Edit Scheme > Run > Arguments
///   Passed On Launch), which lands in `UserDefaults`, or
/// - the environment variable `FITNESS_DATA_BASE_URL` (Edit Scheme > Run > Environment Variables).
///
/// Only `https` addresses are accepted. Each base address gets its own cache folder, so a
/// draft copy never leaks into a normal run.
public enum FitnessSource {
    public static let defaultBaseURL = URL(string: "https://bigdoodr.github.io/fitness/v1/")!
    public static let defaultsKey = "FitnessDataBaseURL"
    public static let environmentKey = "FITNESS_DATA_BASE_URL"

    /// The base address to read from, after any test-build override.
    public static func baseURL(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        for candidate in [defaults.string(forKey: defaultsKey), environment[environmentKey]] {
            if let url = validated(candidate) { return url }
        }
        return defaultBaseURL
    }

    /// True when `baseURL` isn't the release address, so an app can show that it's on test data.
    public static func isOverridden(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        baseURL(defaults: defaults, environment: environment) != defaultBaseURL
    }

    static func validated(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              var url = URL(string: raw), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        if !url.absoluteString.hasSuffix("/") { url = URL(string: url.absoluteString + "/")! }
        return url
    }

    /// A folder name for `baseURL`'s cache: letters and digits of its host and path.
    static func cacheFolderName(for baseURL: URL) -> String {
        if baseURL == defaultBaseURL { return "default" }
        let text = (baseURL.host ?? "") + baseURL.path
        let cleaned = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return String(cleaned).split(separator: "-").joined(separator: "-")
    }
}
