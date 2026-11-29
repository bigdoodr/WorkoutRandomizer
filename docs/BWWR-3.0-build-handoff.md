# Handoff: build Bodyweight WorkoutRandomizer 3.0 (for Claude in Xcode)

Paste each phase into the Xcode plugin in order. Stop after each one and check the result before starting the next. Screenshot mode and captures come later, in a separate handoff, once this builds.

---

## Phase 0: Context and ground rules

> You're working in the WorkoutRandomizer repo on branch `rebuild/core-engine` (version 3.0, commit `1c9f3f7`). Read `docs/REBUILD-3.0.md` first.
>
> Ground rules:
> - Stay on `rebuild/core-engine`. Don't merge to main; Xcode Cloud builds from main.
> - Don't change behaviour in `Shared/Core/`. It is unit-tested (`WorkoutRandomizerTests/SessionCoreTests.swift`, 37 tests). Fix the app layer to fit it. If a core API is genuinely wrong, say so and stop instead of changing it.
> - Don't hand-edit `project.pbxproj` to add files. The folders are synchronized groups. `Shared/` is already in both the iPhone and Watch targets.
> - Don't bump the marketing version (it's 3.0). Leave build numbers to Xcode Cloud (next build must be 70 or higher).

## Phase 1: Build the iPhone target and fix errors

> Build the WorkoutRandomizer scheme for an iOS Simulator. The app layer in `WorkoutRandomizer/Session/`, the Generator, Saved and Stretch views, and both connectivity managers have never been compiled. Fix every error with the smallest change, preferring API shapes already used elsewhere in the codebase.
>
> Likely areas:
> - concurrency in `SessionController.loadVideo` (`Task.detached` → `MainActor.run`) and `FeedbackPlayer` (code moved unchanged from the 2.3 player);
> - `UNNotificationContent.interruptionLevel`;
> - `ActivityKit` calls in `SessionLiveActivity`;
> - `LoopingVideoView` (a UIViewRepresentable).
>
> Then run the unit tests (`WorkoutRandomizerTests`). Report the build warnings you didn't fix and why.

## Phase 2: Build the Watch target and the Mac destination

> Build `WorkoutRandomizer for Watch`. Its `WorkoutConnectivityManager` now runs `SessionEngine` from a `SessionSync` (protocol version 3). Fix errors the same way.
>
> Then build the iPhone scheme for My Mac (the app is multiplatform). Mac isn't a capture target for 3.0, but it has to keep building.

## Phase 3: Add the Live Activity widget extension

> Follow `WorkoutRandomizerWidgets/README.md`:
> 1. Create a Widget Extension target named `WorkoutRandomizerWidgets`, with Include Live Activity, embedded in WorkoutRandomizer, iOS 18.6.
> 2. Replace its template Swift files with the two in `WorkoutRandomizerWidgets/`.
> 3. Add `Shared/LiveActivity` to the target's membership.
>
> Build. Then, in the simulator, start a generated workout, lock the screen and confirm the Lock Screen activity counts down and changes at each step.

## Phase 4: Smoke test in the simulator, then commit

> Run through each of these and report what you see:
> 1. **Generate:** a 10-min Standard, a Pyramid with a single-sided exercise in the pool, and Blocks with 2 sets. Check that Preview groups rounds or blocks, and that moving or deleting a slot leaves the other slots' durations alone.
> 2. **Start:** pause, skip while paused (the next video must not play), and let a rest run. Up Next on a rest names the next exercise.
> 3. **Background the app for about 40 s mid-workout:** notifications arrive at step changes. On return, one cue plays, not a burst.
> 4. **Finish:** the recap shows "Your Week"; Saved ▸ History lists the session. A stopped workout must not appear.
> 5. **A saved routine:** no rest after the last exercise.
> 6. **A stretch session with Both Sides:** Get Ready, Hold/Move and side tags show.
> 7. **The Watch simulator paired:** it follows the phone and taps on step changes; Skip and Pause on the Watch move the phone.
>
> Commit your fixes to `rebuild/core-engine` and push. Reply with:
> - what you changed;
> - remaining warnings;
> - anything that looked wrong. Don't redesign; list it.

---

## Your manual steps (not for the plugin)

- **Real-device test on the iPhone Duo and Watch** (same build on both; the protocol changed). Run:
  - a generated workout with a warm-up;
  - a stretch routine;
  - one generated workout where you lock the phone mid-rest for a minute.
  
  Check that the Watch keeps tapping, that the notifications arrive, and that the Live Activity counts down. Paste the plugin's report and your findings into the chat.
- After that, Claude writes the screenshot-mode and capture handoff (`appstore-captures` branch).
