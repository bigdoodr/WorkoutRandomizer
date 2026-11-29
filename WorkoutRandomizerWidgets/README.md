# WorkoutRandomizerWidgets (Live Activity)

These files aren't in any target yet. A widget extension is a new target, and a target can't be
added safely by hand-editing `project.pbxproj`, so it's done once in Xcode:

1. File ▸ New ▸ Target ▸ **Widget Extension**. Name: `WorkoutRandomizerWidgets`.
   Check **Include Live Activity**; leave Configuration App Intent unchecked.
   Embed in: **WorkoutRandomizer**. iOS deployment target 18.6 (same as the app).
2. Xcode creates its own `WorkoutRandomizerWidgets` folder with template files. Delete the
   template Swift files and keep this folder's two Swift files instead (the bundle and
   `WorkoutLiveActivityWidget.swift`). Keep the generated `Info.plist` and asset catalog.
3. Add the `Shared/LiveActivity` folder to the widget target's membership
   (it holds `WorkoutActivityAttributes`, which the app target already compiles).
4. The app's Info.plist needs `NSSupportsLiveActivities = YES` (already added in 3.0).

Until the target exists the app builds and runs normally; `SessionLiveActivity` requests an
activity, and with no extension to draw it nothing appears.
