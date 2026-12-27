import XCTest

final class TmpHowToTests: XCTestCase {
    @MainActor private func snap(_ name: String) {
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]!.replacingOccurrences(of: " ", with: "")
        for (index, screen) in XCUIScreen.screens.enumerated() {
            try? screen.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(device)-\(name)-s\(index).png"))
        }
        print("SHOT \(device)-\(name)")
    }
    @MainActor func testHowTo() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        for scene in ["player", "rest"] {
            app.launchArguments = ["-screenshotMode", "-screenshotScene", scene]
            app.launch()
            Thread.sleep(forTimeInterval: 15)
            let button = app.buttons["session.howTo"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 20), scene)
            print("HITTABLE \(scene) \(button.isHittable) \(button.frame) window \(app.windows.firstMatch.frame)")
            snap("\(scene)-1closed")
            guard button.exists else { continue }
            button.tap()
            Thread.sleep(forTimeInterval: 3)
            XCTAssertEqual(button.value as? String, "Expanded")
            snap("\(scene)-2open")
        }
    }
}
