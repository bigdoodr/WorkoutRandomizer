import XCTest

final class TmpProgramsTests: XCTestCase {
    @MainActor func testPrograms() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode", "-screenshotScene", "browse"]
        app.launch()
        func snap(_ n: String) {
            Thread.sleep(forTimeInterval: 1.5)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(n).png"))
        }
        func tap(_ e: XCUIElement, _ what: String) {
            XCTAssertTrue(e.waitForExistence(timeout: 20), "no \(what)")
            if e.exists { e.tap() }
        }
        func row(_ s: String) -> XCUIElement {
            app.buttons.containing(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
        }
        XCTAssertTrue(app.navigationBars["Browse Routines"].waitForExistence(timeout: 60))
        snap("1-browse")

        let back = { app.navigationBars.buttons.element(boundBy: 0).tap() }
        tap(row("HIIT"), "program row")
        snap("3-program")
        tap(app.buttons["Add every routine in HIIT"], "add button")
        snap("4-program-added")
        back(); Thread.sleep(forTimeInterval: 1); back()
        snap("5-tab")
        tap(row("HIIT"), "added row")
        snap("6-added-program")
        back(); Thread.sleep(forTimeInterval: 1)
        row("HIIT").press(forDuration: 1.2)
        tap(app.buttons["Remove Program"], "remove")
        snap("7-confirm")
        tap(row("Remove 5"), "confirm")
        snap("8-removed")
    }
}
