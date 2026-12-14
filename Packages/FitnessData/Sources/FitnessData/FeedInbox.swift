import Foundation

/// What an app remembers about the routine feed, so routines aren't added twice and a routine
/// the person deleted doesn't come back.
///
/// Works for either way of showing new routines:
/// - added straight into Saved: on each load, add every routine in `pending(...)` and call
///   `markAdded`; when the person deletes one, call `markRemoved`.
/// - a Browse screen: list the feed, call `markAdded` when they tap Add.
///
/// `updates(...)` lists routines the person has whose `revision` went up in the feed. The feed
/// never changes a saved copy by itself; the app decides whether to offer the update.
public struct FeedInbox: Codable, Equatable, Sendable {
    /// Feed routine id to the revision the person has.
    public private(set) var known: [String: Int]
    /// Feed routines the person deleted. They're never added again.
    public private(set) var removed: Set<String>

    public init() {
        known = [:]
        removed = []
    }

    /// Routines for `app` that the person doesn't have yet: not added before, not deleted, and
    /// not one the app already has compiled in.
    public func pending(in file: RoutineFile, app: FitnessApp) -> [FeedRoutine] {
        file.routines(for: app).filter {
            known[$0.id] == nil && !removed.contains($0.id) && $0.builtInID(for: app) == nil
        }
    }

    /// Routines the person has whose feed revision is newer than their copy.
    public func updates(in file: RoutineFile, app: FitnessApp) -> [FeedRoutine] {
        file.routines(for: app).filter {
            guard let have = known[$0.id], !removed.contains($0.id) else { return false }
            return $0.revision > have
        }
    }

    public func has(_ id: String) -> Bool { known[id] != nil && !removed.contains(id) }

    /// The person now has this routine (added, or updated to this revision).
    public mutating func markAdded(_ routine: FeedRoutine) {
        known[routine.id] = routine.revision
        removed.remove(routine.id)
    }

    /// The person deleted their copy; don't add it again.
    public mutating func markRemoved(_ id: String) {
        removed.insert(id)
    }

    /// Lets a deleted routine be added again (for a "Restore routines" button).
    public mutating func forgetRemoved() {
        for id in removed { known[id] = nil }
        removed = []
    }

    // MARK: Storage

    public static func load(from defaults: UserDefaults, key: String) -> FeedInbox {
        guard let data = defaults.data(forKey: key),
              let inbox = try? JSONDecoder().decode(FeedInbox.self, from: data) else { return FeedInbox() }
        return inbox
    }

    public func save(to defaults: UserDefaults, key: String) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: key) }
    }
}
