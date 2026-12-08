# WorkoutRandomizerWidgets (Live Activity)

The Lock Screen and Dynamic Island presentation of a running session. It's the
`WorkoutRandomizerWidgetsExtension` target, embedded in the iPhone app (iOS only; the embed and
the target dependency have an iOS platform filter so the Mac build still works).

- `WorkoutLiveActivityWidget.swift` draws the activity; `WorkoutRandomizerWidgetsBundle.swift` is the entry point.
- `WorkoutActivityAttributes` lives in `Shared/LiveActivity` and is compiled by the app and by this
  extension (set in the file's Target Membership).
- The app's `Info.plist` has `NSSupportsLiveActivities = YES`, and `SessionLiveActivity` starts and
  updates the activity.
- The extension's version and build number must match the app's, or App Store validation complains.
  Xcode Cloud overwrites the build number itself.
