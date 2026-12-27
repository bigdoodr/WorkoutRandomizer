import Foundation
import XCTest
@testable import FitnessData

/// A fetcher that answers from a script and records what it was asked.
final class StubFetcher: HTTPFetching, @unchecked Sendable {
    var responses: [Result<FetchResponse, Error>]
    var requests: [(URL, String?)] = []
    init(_ responses: [Result<FetchResponse, Error>]) { self.responses = responses }
    func fetch(_ url: URL, ifNoneMatch etag: String?) async throws -> FetchResponse {
        requests.append((url, etag))
        return try responses.removeFirst().get()
    }
}

final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

func routinesJSON(revision: String, minFormat: Int = 1, routines: String = "[]") -> Data {
    Data(#"{"format":1,"minFormat":\#(minFormat),"revision":"\#(revision)","routines":\#(routines)}"#.utf8)
}

final class RevisionTests: XCTestCase {
    func testNaturalOrder() {
        XCTAssertEqual(Revision.compare("2026-12-13.9", "2026-12-13.10"), .orderedAscending)
        XCTAssertEqual(Revision.compare("2026-12-14", "2026-12-13.5"), .orderedDescending)
        XCTAssertEqual(Revision.compare("2026-12-13", "2026-12-13"), .orderedSame)
        XCTAssertEqual(Revision.compare("2026-12-13", "2026-12-13.1"), .orderedAscending)
    }
}

final class SourceTests: XCTestCase {
    func testOverrideOrder() {
        let defaults = UserDefaults(suiteName: "fd-tests-\(UUID().uuidString)")!
        XCTAssertEqual(FitnessSource.baseURL(defaults: defaults, environment: [:]), FitnessSource.defaultBaseURL)
        let env = [FitnessSource.environmentKey: "https://raw.githubusercontent.com/o/r/branch/fitness/v1"]
        XCTAssertEqual(FitnessSource.baseURL(defaults: defaults, environment: env).absoluteString,
                       "https://raw.githubusercontent.com/o/r/branch/fitness/v1/")
        defaults.set("https://example.com/x/", forKey: FitnessSource.defaultsKey)
        XCTAssertEqual(FitnessSource.baseURL(defaults: defaults, environment: env).absoluteString, "https://example.com/x/")
        defaults.set("http://insecure.example.com/", forKey: FitnessSource.defaultsKey)
        XCTAssertEqual(FitnessSource.baseURL(defaults: defaults, environment: [:]), FitnessSource.defaultBaseURL)
        XCTAssertTrue(FitnessSource.isOverridden(defaults: defaults, environment: env))
    }

    func testCacheFolders() {
        XCTAssertEqual(FitnessSource.cacheFolderName(for: FitnessSource.defaultBaseURL), "default")
        XCTAssertEqual(FitnessSource.cacheFolderName(for: URL(string: "https://raw.githubusercontent.com/b/s/claude/x-y/fitness/v1/")!),
                       "raw-githubusercontent-com-b-s-claude-x-y-fitness-v1")
    }
}

final class RemoteFileTests: XCTestCase {
    var caches: URL!
    override func setUp() {
        caches = FileManager.default.temporaryDirectory.appendingPathComponent("fd-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: caches) }

    func make(bundled: Data?, _ fetcher: StubFetcher, clock: Clock = Clock()) -> RemoteFile<RoutineFile> {
        RemoteFile(fileName: "routines.json", baseURL: FitnessSource.defaultBaseURL, bundledData: { bundled },
                   cachesDirectory: caches, fetcher: fetcher, now: { clock.now })
    }

    func testBundledUntilANewerDownload() async {
        let fetcher = StubFetcher([.success(.data(routinesJSON(revision: "2026-12-14"), etag: "\"a\""))])
        let file = make(bundled: routinesJSON(revision: "2026-12-13"), fetcher)
        XCTAssertEqual(file.loadLocal()?.origin, .bundled)
        guard case .updated(let got) = await file.refresh() else { return XCTFail("expected update") }
        XCTAssertEqual(got.revision, "2026-12-14")
        XCTAssertEqual(file.loadLocal()?.origin, .cache)
        XCTAssertEqual(file.loadLocal()?.file.revision, "2026-12-14")
        XCTAssertEqual(fetcher.requests.first?.0.absoluteString, "https://bigdoodr.github.io/fitness/v1/routines.json")
    }

    func testNewerBundleBeatsOlderCache() async {
        let fetcher = StubFetcher([.success(.data(routinesJSON(revision: "2026-12-14"), etag: nil))])
        _ = await make(bundled: routinesJSON(revision: "2026-12-13"), fetcher).refresh()
        // A later app build ships a newer copy than the old download.
        let newerBuild = make(bundled: routinesJSON(revision: "2026-12-20"), StubFetcher([]))
        XCTAssertEqual(newerBuild.loadLocal()?.origin, .bundled)
    }

    func testOncePerIntervalAndETag() async {
        let clock = Clock()
        let fetcher = StubFetcher([
            .success(.data(routinesJSON(revision: "2026-12-14"), etag: "\"a\"")),
            .success(.notModified),
        ])
        let file = make(bundled: routinesJSON(revision: "2026-12-13"), fetcher, clock: clock)
        _ = await file.refresh()
        guard case .skipped = await file.refresh() else { return XCTFail("should skip within a day") }
        clock.now += 25 * 60 * 60
        guard case .unchanged = await file.refresh() else { return XCTFail("expected 304") }
        XCTAssertEqual(fetcher.requests.map(\.1), [nil, "\"a\""])
    }

    func testIgnoresTooNewFormatAndOlderDownloads() async {
        let fetcher = StubFetcher([
            .success(.data(routinesJSON(revision: "2026-12-14", minFormat: 2), etag: nil)),
            .success(.data(routinesJSON(revision: "2026-12-01"), etag: nil)),
            .success(.data(Data("not json".utf8), etag: nil)),
        ])
        let file = make(bundled: routinesJSON(revision: "2026-12-13"), fetcher)
        for _ in 0..<3 {
            guard case .ignored = await file.refresh(force: true) else { return XCTFail("expected ignored") }
        }
        XCTAssertEqual(file.loadLocal()?.origin, .bundled)
    }

    func testFailureKeepsLocalCopy() async {
        let fetcher = StubFetcher([.failure(HTTPStatusError(status: 404))])
        let file = make(bundled: routinesJSON(revision: "2026-12-13"), fetcher)
        guard case .failed = await file.refresh() else { return XCTFail("expected failure") }
        XCTAssertTrue(file.isDue, "a failed check doesn't count as a check")
        XCTAssertEqual(file.loadLocal()?.file.revision, "2026-12-13")
    }

    func testDraftAddressUsesItsOwnCache() async {
        let draft = URL(string: "https://raw.githubusercontent.com/o/r/draft/fitness/v1/")!
        let fetcher = StubFetcher([.success(.data(routinesJSON(revision: "2027-01-01"), etag: nil))])
        let draftFile = RemoteFile<RoutineFile>(fileName: "routines.json", baseURL: draft,
                                                bundledData: { routinesJSON(revision: "2026-12-13") },
                                                cachesDirectory: caches, fetcher: fetcher)
        _ = await draftFile.refresh()
        let release = make(bundled: routinesJSON(revision: "2026-12-13"), StubFetcher([]))
        XCTAssertEqual(release.loadLocal()?.origin, .bundled)
        XCTAssertEqual(draftFile.loadLocal()?.origin, .cache)
    }
}

final class ExerciseLibraryTests: XCTestCase {
    let json = Data("""
    {"format":1,"minFormat":1,"revision":"r","credits":[],
     "equipment":[{"id":"bench","name":"Bench","kind":"gear"},
                  {"id":"box","name":"Box","kind":"gear","satisfiedBy":["bench"]},
                  {"id":"cable-machine","name":"Cable","kind":"cable"},
                  {"id":"resistance-band","name":"Band","kind":"gear"}],
     "muscles":[],"patterns":[],
     "exercises":[
      {"id":"step-ups","name":"Step Ups","pattern":"lunge","primary":["quads","glutes"],"secondary":[],
       "equipment":["box"],"apps":["eet","bwwr"],"aliases":["Box Step Ups"],
       "swaps":[{"to":"lunges","when":"no box"}]},
      {"id":"lunges","name":"Lunges","pattern":"lunge","primary":["quads","glutes"],"secondary":[],"equipment":[],"apps":["eet","bwwr"]},
      {"id":"split-squat","name":"Split Squat","pattern":"lunge","primary":["quads"],"secondary":[],"equipment":[],"apps":["eet","bwwr"]},
      {"id":"cable-lunge","name":"Cable Lunge","pattern":"lunge","primary":["glutes","quads"],"secondary":[],
       "equipment":["cable-machine"],"alternatives":[["resistance-band"]],"apps":["eet"]},
      {"id":"broken","name":5},
      "not an object",
      {"id":"future","name":"Future","apps":["eet","newapp"]}
     ]}
    """.utf8)

    func testDecodeSkipsBadEntries() throws {
        let file = try JSONDecoder().decode(ExerciseFile.self, from: json)
        XCTAssertEqual(file.exercises.map(\.id), ["step-ups", "lunges", "split-squat", "cable-lunge", "future"])
        XCTAssertEqual(file.exercises.last?.apps, [.exerciseTimer])
    }

    func testLookupsAndEquipment() throws {
        let lib = ExerciseLibrary(try JSONDecoder().decode(ExerciseFile.self, from: json))
        XCTAssertEqual(lib.exercise(named: "box  step ups")?.id, "step-ups")
        let stepUps = lib.exercise(id: "step-ups")!
        XCTAssertTrue(lib.canDo(stepUps, with: ["bench"]), "a bench counts as a box")
        XCTAssertFalse(lib.canDo(stepUps, with: []))
        let cable = lib.exercise(id: "cable-lunge")!
        XCTAssertTrue(lib.canDo(cable, with: ["resistance-band"]))
        XCTAssertFalse(lib.canDo(cable, with: ["bench"]))
        XCTAssertEqual(lib.exercises(for: .workoutRandomizer).count, 3)
    }

    func testAJumpRopeIsOptional() {
        let squats = ExerciseEntry(id: "jump-rope-squats", name: "Jump Rope - Squats", equipment: ["jump-rope"])
        let boxJumps = ExerciseEntry(id: "rope-box-jumps", name: "Rope Box Jumps", equipment: ["jump-rope", "box"])
        let lib = ExerciseLibrary(ExerciseFile(revision: "test", exercises: [squats, boxJumps]))
        XCTAssertTrue(lib.canDo(squats, with: []))
        XCTAssertFalse(lib.canDo(boxJumps, with: ["jump-rope"]), "the box is still needed")
        XCTAssertTrue(lib.canDo(boxJumps, with: ["box"]))
    }

    func testSwaps() throws {
        let lib = ExerciseLibrary(try JSONDecoder().decode(ExerciseFile.self, from: json))
        let swaps = lib.swaps(for: "step-ups", app: .workoutRandomizer)
        XCTAssertEqual(swaps.map(\.exercise.id), ["lunges", "split-squat"])
        XCTAssertEqual(swaps.first?.reason, "no box")
        let eet = lib.swaps(for: "step-ups", app: .exerciseTimer, owned: ["resistance-band"])
        XCTAssertEqual(eet.map(\.exercise.id), ["lunges", "cable-lunge", "split-squat"])
    }

    func testSearchOrder() throws {
        let lib = ExerciseLibrary(try JSONDecoder().decode(ExerciseFile.self, from: json))
        // Whole name first, then names starting with the query, then word starts, then anywhere.
        XCTAssertEqual(lib.search("lunges", app: .exerciseTimer).map(\.exercise.id), ["lunges"])
        XCTAssertEqual(lib.search("lu", app: .exerciseTimer).map(\.exercise.id), ["lunges", "cable-lunge"])
        XCTAssertEqual(lib.search("sq", app: .exerciseTimer).map(\.exercise.id), ["split-squat"])
        // Only the app's exercises.
        XCTAssertEqual(lib.search("lunge", app: .workoutRandomizer).map(\.exercise.id), ["lunges"])
        XCTAssertTrue(lib.search("   ", app: .exerciseTimer).isEmpty)
        XCTAssertTrue(lib.search("deadlift", app: .exerciseTimer).isEmpty)
    }

    func testSearchIgnoresSpacingPunctuationAndAliases() throws {
        let lib = ExerciseLibrary(try JSONDecoder().decode(ExerciseFile.self, from: json))
        let stepUps = lib.search("STEP-UPS", app: .exerciseTimer)
        XCTAssertEqual(stepUps.first?.exercise.id, "step-ups")
        XCTAssertEqual(stepUps.first?.matchedName, "Step Ups")
        XCTAssertEqual(stepUps.count, 1, "an exercise appears once even when its alias matches too")
        let alias = lib.search("box step", app: .exerciseTimer)
        XCTAssertEqual(alias.map(\.exercise.id), ["step-ups"])
        XCTAssertEqual(alias.first?.matchedName, "Box Step Ups")
        XCTAssertEqual(lib.search("stepups", app: .exerciseTimer).first?.exercise.id, "step-ups")
    }
}

final class FeedTests: XCTestCase {
    let feed = routinesJSON(revision: "r", routines: """
    [{"id":"stretch","revision":2,"name":"Stretch","apps":["bwwr","eet"],"style":"timed",
      "steps":[{"name":"Squat Fold","seconds":60},{"name":"Pigeon","seconds":30,"sides":2,"move":"hold"}]},
     {"id":"push","name":"Push","apps":["eet"],"style":"sets","builtIn":{"eet":"UUID-1"},
      "steps":[{"name":"Bench","sets":3,"reps":5}]},
     {"id":"pull","name":"Pull","apps":["bwwr","eet"],"style":"sets","steps":[{"name":"Rows","sets":3,"reps":8}]},
     {"id":"future","name":"Future","apps":["eet"],"style":"intervals","steps":[]},
     {"id":"bad-step","name":"Bad","apps":["eet"],"style":"sets","steps":[{"sets":3}]}]
    """)

    func testFiltering() throws {
        let file = try JSONDecoder().decode(RoutineFile.self, from: feed)
        XCTAssertEqual(file.routines.map(\.id), ["stretch", "push", "pull"])
        XCTAssertEqual(file.routines(for: .workoutRandomizer).map(\.id), ["stretch"], "sets routines aren't for WorkoutRandomizer")
        XCTAssertEqual(file.routines(for: .exerciseTimer).map(\.id), ["stretch", "push", "pull"])
        XCTAssertTrue(file.routines[0].steps[1].isTwoSided)
    }

    func testInbox() throws {
        let file = try JSONDecoder().decode(RoutineFile.self, from: feed)
        var inbox = FeedInbox()
        XCTAssertEqual(inbox.pending(in: file, app: .exerciseTimer).map(\.id), ["stretch", "pull"], "built-ins aren't added twice")
        for r in inbox.pending(in: file, app: .exerciseTimer) { inbox.markAdded(r) }
        XCTAssertTrue(inbox.pending(in: file, app: .exerciseTimer).isEmpty)
        inbox.markRemoved("pull")
        XCTAssertFalse(inbox.has("pull"))

        var newer = file
        newer.routines[0].revision = 3
        newer.routines[2].revision = 9
        XCTAssertEqual(inbox.updates(in: newer, app: .exerciseTimer).map(\.id), ["stretch"], "deleted routines get no updates")
        XCTAssertTrue(inbox.pending(in: newer, app: .exerciseTimer).isEmpty, "deleted routines stay deleted")

        let defaults = UserDefaults(suiteName: "fd-inbox-\(UUID().uuidString)")!
        inbox.save(to: defaults, key: "inbox")
        XCTAssertEqual(FeedInbox.load(from: defaults, key: "inbox"), inbox)
        inbox.forgetRemoved()
        XCTAssertEqual(inbox.pending(in: file, app: .exerciseTimer).map(\.id), ["pull"])
    }
}

/// Reads the real files when FITNESS_V1_DIR points at a checkout's fitness/v1 folder.
final class RealFileTests: XCTestCase {
    var dir: URL? {
        ProcessInfo.processInfo.environment["FITNESS_V1_DIR"].map { URL(fileURLWithPath: $0) }
    }

    func testExercises() throws {
        guard let dir else { throw XCTSkip("FITNESS_V1_DIR not set") }
        let data = try Data(contentsOf: dir.appendingPathComponent("exercises.json"))
        let file = try JSONDecoder().decode(ExerciseFile.self, from: data)
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(file.exercises.count, (raw["exercises"] as! [Any]).count, "every exercise decodes")
        let lib = ExerciseLibrary(file)
        XCTAssertNotNil(lib.exercise(named: "Squat Fold"))
        let catalog = try XCTUnwrap(WorkoutRandomizerCatalog(file))
        XCTAssertGreaterThanOrEqual(catalog.exercises.values.flatMap(\.values).map(\.count).reduce(0, +), 172)
        XCTAssertEqual(catalog.focusAreas.first, "Chest")
        // Every entry WorkoutRandomizer's catalog names has a matching exercise for swaps.
        for entry in catalog.exercises.values.flatMap(\.values).flatMap({ $0 }) {
            XCTAssertNotNil(lib.exercise(named: entry.name), entry.name)
        }
        if ProcessInfo.processInfo.environment["FITNESS_WR_CATALOG_OUT"] != nil {
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            try enc.encode(catalog).write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["FITNESS_WR_CATALOG_OUT"]!))
        }
    }

    func testRoutines() throws {
        guard let dir else { throw XCTSkip("FITNESS_V1_DIR not set") }
        let data = try Data(contentsOf: dir.appendingPathComponent("routines.json"))
        let file = try JSONDecoder().decode(RoutineFile.self, from: data)
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(file.routines.count, (raw["routines"] as! [Any]).count, "every routine decodes")
        XCTAssertEqual(file.routines(for: .workoutRandomizer).count, file.routines.filter { $0.apps.contains(.workoutRandomizer) }.count)
        // A built-in routine is never pending: it's already in the app.
        for app in FitnessApp.allCases {
            XCTAssertTrue(FeedInbox().pending(in: file, app: app).allSatisfy { $0.builtInID(for: app) == nil })
        }
    }
}

// MARK: - Programs

final class RoutineProgramTests: XCTestCase {
    private func routine(_ id: String, _ name: String, series: String? = nil, group: String? = nil, credit: String? = nil) -> FeedRoutine {
        FeedRoutine(id: id, name: name, apps: [.exerciseTimer], style: .sets, series: series, group: group,
                    credit: credit.flatMap { try? JSONDecoder().decode(Credit.self, from: Data(#"{"name":"\#($0)"}"#.utf8)) }, steps: [FeedStep(name: "Squat", sets: 3, reps: 10)])
    }

    func testProgramsGroupSeriesInFileOrder() {
        let programs = RoutineProgram.programs(in: [
            routine("a1", "Bro Split: Day 1: Legs", series: "Set for Set Bro Split", group: "Weekly Splits", credit: "Set For Set"),
            routine("solo", "Best Ab Workout", group: "At Home", credit: "Athlean-X"),
            routine("a2", "Bro Split: Day 2: Chest", series: "Set for Set Bro Split", group: "Weekly Splits", credit: "Set For Set"),
        ])
        XCTAssertEqual(programs.map(\.title), ["Bro Split", "Best Ab Workout"])
        XCTAssertEqual(programs.map(\.routines.count), [2, 1])
        XCTAssertEqual(programs.map(\.group), ["Weekly Splits", "At Home"])
        XCTAssertEqual(programs[0].shortNames, ["a1": "Day 1: Legs", "a2": "Day 2: Chest"])
        XCTAssertEqual(programs[1].shortNames, ["solo": "Best Ab Workout"])
        XCTAssertTrue(programs[0].matches("set for chest"))
        XCTAssertFalse(programs[0].matches("bro abs"))
        XCTAssertTrue(programs[0].matches("  "))
    }

    func testTitleKeepsASeriesThatIsOnlyItsMaker() {
        XCTAssertEqual(RoutineProgram.title("Athlean-X", source: "Athlean-X"), "Athlean-X")
        XCTAssertEqual(RoutineProgram.title("Classic 5×5", source: nil), "Classic 5×5")
    }

    func testShortNames() {
        func short(_ names: String...) -> [String] { RoutineProgram.shortened(names) }
        XCTAssertEqual(short("12-Week Muscle Gain Wk 1-4: Chest", "12-Week Muscle Gain Wk 5-8: Legs"), ["Wk 1-4: Chest", "Wk 5-8: Legs"])
        XCTAssertEqual(short("Recording Day 1: Push", "Recording Day 2: Pull"), ["Day 1: Push", "Day 2: Pull"])
        XCTAssertEqual(short("Full Body Plan: Workout A", "Full Body Plan: Workout B"), ["Workout A", "Workout B"])
        XCTAssertEqual(short("Push Pull Legs: Push A", "Push Pull Legs Strength: Push"), ["Push A", "Strength: Push"])
        XCTAssertEqual(short("Heavy Duty: A", "Mentzer Way: B"), ["Heavy Duty: A", "Mentzer Way: B"])
        XCTAssertEqual(short("Same", "Same"), ["Same", "Same"])
    }

    /// Every program in the site's file, when the tests run beside a checkout of it.
    func testEveryProgramInTheFileHasDistinctShortNames() throws {
        guard let dir = ProcessInfo.processInfo.environment["FITNESS_V1_DIR"] else { throw XCTSkip("FITNESS_V1_DIR not set") }
        let file = try JSONDecoder().decode(RoutineFile.self, from: Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("routines.json")))
        XCTAssertFalse(file.groups.isEmpty)
        for app in [FitnessApp.exerciseTimer, .workoutRandomizer] {
            for program in RoutineProgram.programs(in: file.routines(for: app).filter { $0.builtInID(for: app) == nil }) {
                let names = program.shortNames.values
                XCTAssertEqual(Set(names).count, program.routines.count, program.title)
                XCTAssertFalse(names.contains(""), program.title)
                XCTAssertTrue(program.group.map(file.groups.contains) ?? false, "\(program.title) has no group")
            }
        }
    }
}
