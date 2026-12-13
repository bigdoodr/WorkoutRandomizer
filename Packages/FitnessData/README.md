# FitnessData

Shared Swift code for WorkoutRandomizer and ExpandableExerciseTimer. It reads the
two data files on bigdoodr.github.io:

- `fitness/v1/exercises.json`: the exercise database (both apps), including
  WorkoutRandomizer's exact catalog fields.
- `fitness/v1/routines.json`: routines Casey adds over time, for each app's Saved tab.

Foundation only, so it builds and tests on Linux. Packs are data only (App Review 2.5.2).

## How a file is loaded

`RemoteFile` keeps three copies and uses the newest by `revision`:

1. the copy bundled in the app (always there, works offline),
2. the last good download in Caches/FitnessData/<source>/,
3. a fresh download, checked at most once a day with an ETag.

A download whose `minFormat` is newer than the app understands, or whose revision is
older than the bundled copy, is ignored. A failed check keeps the local copy.

## Pointing a test build at a draft branch

The address comes from, in order:

1. the `FitnessDataBaseURL` user default (in Xcode: scheme, Run, Arguments, add
   `-FitnessDataBaseURL https://raw.githubusercontent.com/bigdoodr/bigdoodr.github.io/<branch>/fitness/v1/`),
2. the `FITNESS_DATA_BASE_URL` environment variable,
3. `https://bigdoodr.github.io/fitness/v1/`.

Only https addresses are used. Each address gets its own cache folder, so a draft
download never leaks into a normal build.

## Pieces

- `FitnessSource`: the address and its override.
- `RemoteFile<File>`: bundled + cache + daily refresh for any versioned file.
- `ExerciseLibrary`: lookups by id or name, equipment checks, swaps, variations.
- `WorkoutRandomizerCatalog`: WorkoutRandomizer's catalog (focus area, level, entries)
  rebuilt from the new file, matching today's `/exercises.json` exactly.
- `RoutineFile`, `FeedRoutine`, `FeedStep`: the routine file.
- `FeedInbox`: remembers which feed routines an app has seen, added or had deleted, so
  new ones can go into Saved once and a deleted one stays deleted.

## Tests

    swift test
    FITNESS_V1_DIR=<site checkout>/fitness/v1 swift test   # also checks the real files
