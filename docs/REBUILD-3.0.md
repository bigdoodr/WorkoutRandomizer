# Bodyweight WorkoutRandomizer 3.0: core engine rebuild

Branch: `rebuild/core-engine` (from `main` at `48499dd`, tag `v2.3-69`).

## Why

2.3 ran a workout three different ways:

- **Generated workouts** used `WorkoutPlayerView`. It had its own inline plan/anchor clock.
- **Saved routines** used `SavedRoutinePlayerView`, on `PlanPlayerClock`.
- **Stretches** used `StretchPlayerView`, also on `PlanPlayerClock`.

Each player had its own step list, audio graph, video handling, Watch handoff and recap stats. Together that was about 4,600 lines. The generator built routines inside a SwiftUI view. It recognised a rest by the name "Rest" and a side by a "(Left)" suffix.

Bugs found in the audit and fixed here:

| Symptom | Cause | Fix |
|---|---|---|
| With the iPhone locked, no cues played on the phone **or the Watch** | The phone's timer was suspended, there were no notifications, and Watch haptics came only from the phone's `feedback` messages | The "audio" background mode keeps the app running while locked, so it plays its own cues on time; fallback notifications for when it can't; the Watch plays cues from its own engine; a Live Activity |
| After unlocking, a burst of end and start sounds played, one pair per missed step | Catch-up advanced one step at a time, with cues for each | `SessionEngine.tick` reports one change, with `passed: n`; the player plays one cue |
| Skipped exercises counted as completed | All players appended to "completed" on any step change | The engine logs each step as completed or skipped, with the seconds spent |
| Pyramid could play a Left side with no Right, and played Right before Left on the way down | The half-pass pick overshot by one and was trimmed; `reversed()` flipped the pairs | `balancedUnits(exact:)` never splits a pair; the mirror reverses whole units |
| A saved routine rested after its last exercise, and its total counted that rest | `buildSteps()` always added the rest | `PlanCompiler` drops it; `totalDurationSeconds` uses the compiled plan |
| Reordering or deleting in the preview changed other slots' Pyramid/Blocks durations | Durations came from position, and overrides were keyed by index | Durations are resolved once at generation and stored on each `DraftSlot` |
| A custom exercise named "Rest" was treated as a rest; saving stored "X (Left)" and "X (Right)" as two exercises | Rest and side were encoded in the name | `Exercise.isRest` and `Side`; Save merges a pair into one single-sided entry |
| A generated single-sided move counted as two in "N of M" | The owner key was the slot index | `SessionStep.exerciseIndex` is shared by both sides |
| Skipping while paused started the next video | `nextExercise()` always autoplayed | Video autoplays only while running |
| Every player sent a `timerUpdate` every second, plus a snapshot on each transition | Legacy 2.x protocol | Removed (see Watch protocol) |

## Architecture

```
Generator settings + pool ─▶ WorkoutGenerator ─▶ WorkoutDraft (editable slots) ─┐
Saved routine ──────────────────────────────────────────────────────────────────┼─▶ PlanCompiler ─▶ SessionPlan
Stretch session ────────────────────────────────────────────────────────────────┘                        │
                                                                                                          ▼
                                                SessionEngine (pure value; every call takes `now`; emits events)
                                                 ├─ SessionPresentation (labels: same on iPhone, Mac, Watch)
                                                 ├─ upcomingCues (notifications) · currentStepEndDate (Live Activity)
                                                 └─ log → totals (recap) → WorkoutHistory
SessionController (iPhone/Mac): ticker, FeedbackPlayer, video, Watch sync, notifications, Live Activity, history
Watch WorkoutConnectivityManager: the same SessionEngine from a SessionSync; plays its own haptics
```

**`Shared/Core/`** is Foundation only. It's compiled by both the iPhone and Watch targets through the existing `Shared` synchronized group:

- `CoreTypes.swift`: `Exercise` (now with `isRest`), `TimerStyle`, `RepeatingBlocksConfig`, `SavedMoveType`, `SavedRoutineExercise`.
- `WorkoutTiming.swift`: the 2.x rules, moved here unchanged and no longer importing SwiftUI.
- `WorkoutGenerator.swift`: everything that used to be in `WorkoutGeneratorView.generateWorkout`. It takes an injected random number generator.
- `PlanCompiler.swift`: compiles generated, saved and stretch sessions into a `SessionPlan`.
- `SessionPlan.swift`: `SessionStep`, `SessionPlan` and `SessionSync`.
- `PlanClock.swift`: `ClockAnchor` and `PlanClock`. The 2.x math is unchanged, but it now works on durations.
- `SessionEngine.swift`: tick, pause, skip, adopt an anchor, end; the step log; cues; totals.
- `SessionPresentation.swift`: every label a player shows.
- `WorkoutHistory.swift`: history entries, the week streak, this week's totals, "last time" and comparisons.

**App layer, in `WorkoutRandomizer/Session/`:**

- `SessionController` and `SessionPlayerView`: one player, with the 2.3 Fitness+ layout kept.
- `FeedbackPlayer`: the main player's tones and haptics, unchanged.
- `IntentionCoach`: the HR nudges, unchanged.
- `SessionPreviewView`, `HistoryView`, `WorkoutHistoryStore`, `SessionNotifications`, `SessionLiveActivity`.

`SavedRoutinePlayerView` and `StretchPlayerView` are now small wrappers that compile a plan and present `SessionPlayerView`.

**Deleted:** `WorkoutPlayerView`, `PlanPlayerClock`, `StretchPlan`, `ExerciseNumbering`, `StretchRecapView`, and the 2.x `PlanSlot`, `WorkoutPlan` and `PlanSync` types.

## Watch protocol (hard cut: the Watch and iPhone must be on the same build)

- **iPhone → Watch:**
  - `sessionSync` (a `SessionSync` with `version: 3`) when a session starts. It's also kept in the application context.
  - `anchor` on Pause, Resume or Skip.
  - `control` with `workoutStopped`.
  - `workoutCompleted`.
  - `prepareToStart`, unchanged.
- **Watch → iPhone**, unchanged:
  - `anchor` (also in the application context), `requestStart` and `requestStop`.
  - Health metrics, zone data and zone thresholds.
  - `clockPing`.
- **Removed:**
  - iPhone → Watch: `workoutState`, `timerUpdate`, `planSync` and `feedback`.
  - Watch → iPhone: `requestPause` and `requestSkip`. The Watch always has a session now, so it sends anchors instead.
- A Watch that receives a `sessionSync` with a different `version` ignores it, and logs that to the Timing category.

## New in 3.0 (approved enhancements)

- **Lock-screen cues.** The app has the `audio` background mode. While a session runs, `FeedbackPlayer` loops silent audio on its own node (`beginKeepAlive` / `endKeepAlive`), so the app isn't suspended when the phone locks and the ticker, the tones and the Live Activity keep going on time. It restarts the loop after an audio interruption or a route change, and doesn't start it if Sound is off.
  - **Fallback notifications.** Just before the app goes to the background, up to 40 notifications are scheduled, one for each step change and one for the finish, using the system sound. Each is set 1.5 s *after* its cue is due, and the running app cancels it as it handles that step, so none is shown while the app is alive. If the app was suspended after all (for example an interruption), they fire. A Pause, Resume or Skip from the Watch while backgrounded rebuilds them. Coming back cancels the rest.
  - The interruption level is Time Sensitive, and the app has the Time Sensitive Notifications entitlement.
  - **Catching up.** A tick that follows a gap of 1.5 s or more (the app was suspended) plays only the cue for the current step, and queued tones are dropped when the app becomes active.
  - Permission is asked for at the first Start.
- **Live Activity and Dynamic Island.** `WorkoutActivityAttributes` lives in `Shared/LiveActivity`. The widget UI is in `WorkoutRandomizerWidgets/` (target `WorkoutRandomizerWidgetsExtension`, iOS only, embedded in the iPhone app). The Lock Screen card wraps the title to two lines, shows Rest and Paused states, and labels a rest's number as "Next".
- **Watch cues without the phone.** The Watch's engine fires `.start`, `.directionUp` and `.directionDown` at step changes, `.notification` at three seconds left, and `.success` at the end.
- **Workout preview.** The Preview button next to Start, and Plan in the player's toolbar, which marks the current step NOW.
  - The plan is grouped by warm-up, each round or block, and cool-down.
  - Each move shows a video still and when you last did it.
- **History and streaks.**
  - The Saved tab has a History row, which opens a screen with the week streak, this week's workouts and minutes, and a session list.
  - Sessions can be swiped to delete, or all cleared.
  - The recap has a Your Week card comparing this session with the last one like it.
  - History is stored in `Application Support/WorkoutHistory.json`, capped at 500 entries.
  - A session that runs to the end is recorded. So is one stopped early, provided at least one exercise was completed: it keeps the time actually spent and only the completed exercises, is marked "Stopped early", and counts toward the streak and this week's totals.
- **Looping Up Next.** On regular width, the Up Next card plays a muted loop of the next move during the session (`LoopingVideoView`, with `AVPlayerLooper`), in place of the still.
- **Labels.** Get Ready, Warm-Up/Cool-Down, Hold/Move (stretches), side and round/block appear as capsules above the name.

## Behaviour changes to know about

- On a rest, Up Next names the next *exercise*, not "Rest".
- A Pyramid run with "Shuffle Order" on now fills exactly the ladder, instead of sometimes running one slot over.
- Every session begins with the 3-2-1 countdown, whether it's started from the iPhone or the Watch. Stretches no longer use the lead-in Get Ready for this.
- Stopping early records what was done (see History above); the Stop dialog says so. Stopping before finishing any exercise records nothing.
- Editing a generated workout drops a stranded or doubled Rest (`WorkoutDraft.collapseRests()`, called by the editor after each move or delete).
- A Rest reads "Rest · next: Exercise N of M" in the player, since it carries the next exercise's number.
- A stop that reaches the Watch only through the application context now ends the Watch's HealthKit workout too.
- If the phone is locked when the session ends, the Watch shows "Finishing…" until the phone app is opened. The finish notification prompts for that.

## Tests

`WorkoutRandomizerTests/SessionCoreTests.swift` has 40 tests:

- the generator: every style, warm-up and cool-down, shuffled times, Perform All, the rest-name case and editing;
- side pairing across 300 Pyramid seeds and 100 Blocks seeds;
- the compiler for all three kinds of session;
- the engine: catch-up, warnings, pause, skip, Watch anchors, joining mid-session, cues, ending early and progress;
- phone and Watch label parity;
- history.

These tests were run on Swift 6.1.2 (Linux) against the same source files (`swift test` in a package that symlinks `Shared/Core`). The 2.x clock, stretch-plan and numbering suites were removed from `WorkoutRandomizerTests.swift` because the new suite replaces them.

## Verification

Built and run in Xcode for iPhone, Apple Watch and Mac, and tested on a device with a paired Watch (TestFlight): generated workouts, stretches, locking the phone mid-rest, finishing and stopping early. The one path not seen on a device is the fallback notifications taking over when the app is suspended.

Xcode Cloud numbers its own builds. It ignores the project's build number, and its next number is set in App Store Connect.

## Exercise catalog

The catalog's source of truth is `exercises.json` in the website repo (bigdoodr/bigdoodr.github.io), served at `https://bigdoodr.github.io/exercises.json`. The app downloads it at launch. `WorkoutRandomizer/exercises.json` is the bundled fallback: the app can't start without it when offline, and it supplies per-exercise flags that a downloaded copy lacks.

Don't edit the bundled copy by hand. `ci_scripts/ci_post_clone.sh` replaces it with the site's copy at the start of every Xcode Cloud build, and keeps the repo copy if the download or its check fails. For a local Xcode build, refresh it with `ci_scripts/ci_post_clone.sh` first.

Videos are looked up by exercise name, so renaming or removing an exercise on the site takes its video away from routines that use the old name, in every installed version.
