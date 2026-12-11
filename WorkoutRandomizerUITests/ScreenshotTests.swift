import XCTest

/// App Store screenshot capture (and the slow pass used for the preview video).
///
/// Driven by capture.sh through TEST_RUNNER_ env vars (the prefix is stripped):
///   SCREENSHOT_DEVICE        tag used in file names, e.g. iphone69, duo_outer, duo_inner
///   SCREENSHOT_LANG          e.g. en
///   SCREENSHOT_ORIENTATIONS  comma list: portrait, landscape
///   SCREENSHOT_SLOW          seconds to linger on each screen (default 0.8); used while recording
final class ScreenshotTests: XCTestCase {

    private var app: XCUIApplication!
    private let env = ProcessInfo.processInfo.environment

    private var deviceTag: String { env["SCREENSHOT_DEVICE"] ?? "device" }
    private var lang: String { env["SCREENSHOT_LANG"] ?? "en" }
    private var settle: TimeInterval { TimeInterval(env["SCREENSHOT_SLOW"] ?? "") ?? 0.8 }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            // Argument-domain defaults override @AppStorage: skip the onboarding guide
            // (a "seen" version newer than any release) and the video-mode prompt.
            "-lastSeenTutorialVersion", "99.0",
            "-lastSeenTutorialBuild", "1",
            "-didPromptForVideoMode", "YES",
            // A demo age so the Settings tab has no "!" badge.
            "-hrZone_manualAgeOverride", "35",
            "-AppleLanguages", "(\(lang))",
            "-AppleLocale", lang,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
        ]
    }

    // MARK: - Scenes
    //
    // One test per scene. Each launches the app in screenshot mode on that scene (seeded data, fixed
    // workout, no prompts), waits for the app to say the scene is ready (its demo video has a real
    // frame), scrolls where the scene needs it, and saves an attachment named "NN_scene".
    // capture.sh sets SCREENSHOT_SCENES (e.g. "01,02,03") so each device only runs the scenes it needs.

    @MainActor func testScene01Generate() throws {
        guard sceneWanted("01") else { throw XCTSkip("scene 01 not requested for this device") }
        try launchScene("generate")
        try waitUntilReady()
        pause(0.8)
        // The goal, focus areas and difficulty at the top of the page, then the generated list.
        attach("01_generate_filters")
        scroll(toTopOf: app.staticTexts["Generated Routine"].firstMatch, fraction: 0.14)
        pause(0.8)
        attach("01_generate")
    }

    @MainActor func testScene02Preview() throws { try capture("02", "preview") }
    @MainActor func testScene03Player() throws { try capture("03", "player") }
    @MainActor func testScene04Rest() throws { try capture("04", "rest") }

    @MainActor func testScene05Recap() throws {
        guard sceneWanted("05") else { throw XCTSkip("scene 05 not requested for this device") }
        try launchScene("recap")
        try waitUntilReady()
        pause(0.8)
        attach("05_recap")
        // A second frame lower down, for the heart-rate zones and Your Week.
        attach("05_recap_scrolled", after: { self.scrollDown(by: 0.55) })
    }

    @MainActor func testScene06History() throws { try capture("06", "history") }

    @MainActor func testScene07Exercises() throws {
        try capture("07", "exercises") {
            // Cardio, scrolled to where the newer Punching Skaters moves are.
            self.scroll(toTopOf: self.app.staticTexts["Punching Skaters: 4 Corners"].firstMatch, fraction: 0.26)
        }
    }

    @MainActor func testScene08Timer() throws { try capture("08", "timer") }

    @MainActor func testScene09Stretch() throws {
        try capture("09", "stretch") {
            self.scroll(toTopOf: self.app.staticTexts["Routine Preview"].firstMatch, fraction: 0.14)
        }
    }

    @MainActor func testScene10Saved() throws { try capture("10", "saved") }

    /// 12 is the Dynamic Island on the Home Screen, 11 the Lock Screen, both from one launch with the
    /// Live Activity running. (iPhone only.)
    @MainActor func testScene11And12LiveActivity() throws {
        guard sceneWanted("11") || sceneWanted("12") else { throw XCTSkip("not requested") }
        try launchScene("liveActivity")
        try waitUntilReady()
        pause(1.5)

        XCUIDevice.shared.press(.home)
        pause(2.5)
        if sceneWanted("12") { attach("12_dynamicisland") }

        // Lock, then wake to the Lock Screen (without unlocking).
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        pause(1.5)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        pause(2)
        // The first time, the system asks whether to allow Live Activities, right on the Lock Screen.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 2) { allow.tap(); pause(1.5) }
        if sceneWanted("11") { attach("11_lockscreen") }
    }

    /// A real 5-minute workout with no skipping: sets Total Duration to 5 min, starts it, grabs the
    /// player a little way in (`10_player`), then waits for the routine to finish on its own and
    /// grabs the recap (`11_recap`). Takes about 6 minutes; capture.sh's run_pass.sh records it.
    @MainActor
    func testWorkoutPass() throws {
        guard let orientation = requestedOrientations().first else { return }
        XCUIDevice.shared.orientation = orientation.value
        app.launch()
        pause(2)
        dismissHealthSheet()

        // Timer tab → 5 min total.
        if let timerTab = tabElement("Timer") {
            timerTab.tap()
            pause()
            let fiveMinutes = app.buttons["5 min"].firstMatch
            if fiveMinutes.waitForExistence(timeout: 4) { fiveMinutes.tap() }
            pause()
        }
        if let generateTab = tabElement("Generate") { generateTab.tap() }
        pause()

        // Generate.
        dismissHealthSheet()
        if app.buttons["All"].waitForExistence(timeout: 3) { app.buttons["All"].tap() }
        let generate = app.buttons["Generate Workout"]
        scrollUntilHittable(generate)
        guard generate.isHittable || generate.exists else { return }
        generate.tap()
        pause(1.5)

        // Start Workout → the player's own Start.
        let startWorkout = app.buttons["Start Workout"]
        scrollUntilHittable(startWorkout)
        guard startWorkout.isHittable || startWorkout.exists else { return }
        startWorkout.tap()
        // With Health still undecided the player asks for it first (after a short status check).
        pause(7)
        dismissHealthSheet()
        let start = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Start'")).firstMatch
        guard start.waitForExistence(timeout: 8) else { return }
        start.tap()

        // Let the first exercise get going, then take the player.
        pause(14)
        snap("10_player", orientation.name)

        // Run to the end, hands off.
        let recap = app.staticTexts["Workout Complete!"]
        XCTAssertTrue(recap.waitForExistence(timeout: 480), "The workout never reached its recap")
        pause(2)
        snap("11_recap", orientation.name)
        pause(4)
    }

    // MARK: - Helpers

    // MARK: - Scene helpers

    private func sceneWanted(_ number: String) -> Bool {
        guard let list = env["SCREENSHOT_SCENES"], !list.isEmpty else { return true }
        return list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains(number)
    }

    /// Launches the app on `scene` in screenshot mode.
    @MainActor
    private func launchScene(_ scene: String) throws {
        app = XCUIApplication()
        app.launchArguments += [
            "-screenshotMode", "-screenshotScene", scene,
            "-AppleLanguages", "(\(lang))", "-AppleLocale", lang,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL",
        ]
        if let orientation = requestedOrientations().first { XCUIDevice.shared.orientation = orientation.value }
        app.launch()
    }

    /// Waits for the invisible `screenshot.ready` element: the scene's content is up and its demo
    /// video has a real frame. Fails right away if the app reports a missing video instead.
    @MainActor
    private func waitUntilReady(timeout: TimeInterval = 240) throws {
        let ready = app.descendants(matching: .any)["screenshot.ready"]
        let failed = app.descendants(matching: .any)["screenshot.error"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if ready.exists { return }
            if failed.exists { XCTFail("The app could not get every demo video: \(failed.label)"); return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTFail("The scene was never ready")
    }

    @MainActor
    private func capture(_ number: String, _ scene: String, _ prepare: (() -> Void)? = nil) throws {
        guard sceneWanted(number) else { throw XCTSkip("scene \(number) not requested for this device") }
        try launchScene(scene)
        try waitUntilReady()
        pause(0.5)
        prepare?()
        pause(0.8)
        attach("\(number)_\(scene)")
    }

    /// Saves the screen as an attachment named `name` (capture.sh adds the device and language).
    @MainActor
    private func attach(_ name: String, after action: (() -> Void)? = nil) {
        action?()
        if action != nil { pause(0.8) }
        let attachment = XCTAttachment(screenshot: largestScreenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A slow drag of the page, so it lands where it's told instead of flicking on.
    @MainActor
    private func drag(by fractionOfHeight: CGFloat) {
        let window = app.windows.firstMatch
        let startY: CGFloat = fractionOfHeight > 0 ? 0.78 : 0.30
        let clamped = max(-0.5, min(0.5, fractionOfHeight))
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY - clamped))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    @MainActor
    private func scrollDown(by fraction: CGFloat) { drag(by: fraction) }

    /// Scrolls until `element`'s top sits `fraction` of the way down the window. Rows of a lazy list
    /// don't exist until they're near the screen, so first scroll to bring it in.
    @MainActor
    private func scroll(toTopOf element: XCUIElement, fraction: CGFloat, maxDrags: Int = 24) {
        let height = app.windows.firstMatch.frame.height
        guard height > 0 else { return }
        for _ in 0..<maxDrags {
            if !element.exists { drag(by: 0.4); continue }
            let offset = (element.frame.minY - height * fraction) / height
            if abs(offset) < 0.025 { return }
            drag(by: offset)
        }
    }


    /// Scroll toward `element` until it's tappable. On the Duo's inner display, gestures can be
    /// applied in a rotated frame, so if a vertical swipe doesn't move the element, try the
    /// other directions and keep using whichever one does.
    private func scrollUntilHittable(_ element: XCUIElement, maxSwipes: Int = 14) {
        let swipes: [() -> Void] = [
            { self.app.swipeUp() }, { self.app.swipeLeft() }, { self.app.swipeRight() }, { self.app.swipeDown() },
        ]
        var working = 0
        var count = 0
        while !element.isHittable && count < maxSwipes {
            let before = element.exists ? element.frame : .zero
            swipes[working]()
            count += 1
            guard element.exists, !element.isHittable else { continue }
            if element.frame == before, working < swipes.count - 1 { working += 1 }
        }
    }

    /// The tab bar's button on compact layouts, or the sidebar row on regular-width ones
    /// (the Duo's inner display), which may surface as a button, cell or static text.
    private func tabElement(_ label: String) -> XCUIElement? {
        _ = app.tabBars.buttons[label].waitForExistence(timeout: 3)
        let candidates = [app.tabBars.buttons[label], app.buttons[label], app.cells[label], app.staticTexts[label]]
        return candidates.first { $0.exists && $0.isHittable }
    }

    /// The Duo has two displays and `XCUIScreen.main` is the outer one, which is dark when the
    /// phone is open. For the inner pass (tag contains \"inner\") use the biggest display, which is where the app is.
    private func largestScreenshot() -> XCUIScreenshot {
        // Only the inner-display pass needs the big screen; everything else uses the main one.
        guard deviceTag.contains("inner") else { return XCUIScreen.main.screenshot() }
        let shots = XCUIScreen.screens.map { $0.screenshot() }
        return shots.max { $0.image.size.width * $0.image.size.height < $1.image.size.width * $1.image.size.height }
            ?? XCUIScreen.main.screenshot()
    }

    /// If the Health sheet is up, answers it the way a user would: Select All, Continue, a data
    /// range, Allow. (The sheet is the app's own prompt now, so it can appear before a workout.)
    private func dismissHealthSheet() {
        let all = app.cells["UIA.Health.AuthSheet.AllCategoryButton"]
        guard all.exists else { return }
        all.tap()
        pause(0.6)
        let proceed = app.buttons["Continue"].firstMatch
        scrollUntilHittable(proceed, maxSwipes: 8)
        if proceed.exists { proceed.tap() }
        pause(1.2)
        let range = app.staticTexts["Past 30 Days and Future Data"].firstMatch
        if range.waitForExistence(timeout: 3) { range.tap() }
        pause(0.6)
        let allow = app.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        pause(1.5)
    }

    private func snap(_ name: String, _ orientation: String) {
        dismissHealthSheet()
        let attachment = XCTAttachment(screenshot: largestScreenshot())
        // Exported by capture.sh as: iphone69_en_01_home_portrait
        attachment.name = "\(deviceTag)_\(lang)_\(name)_\(orientation)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Let transitions finish before capturing; longer in the slow (recording) pass.
    private func pause(_ minimum: TimeInterval = 0) {
        let seconds = max(settle, minimum)
        let done = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 2)
    }

    private func requestedOrientations() -> [(name: String, value: UIDeviceOrientation)] {
        let raw = env["SCREENSHOT_ORIENTATIONS"] ?? "portrait"
        return raw.split(separator: ",").compactMap {
            switch $0.trimmingCharacters(in: .whitespaces) {
            case "portrait": return ("portrait", .portrait)
            case "landscape": return ("landscape", .landscapeLeft)
            default: return nil
            }
        }
    }
}
