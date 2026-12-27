import XCTest

final class TmpHowToTests: XCTestCase {
    @MainActor private func snap(_ name: String) {
        let shots = XCUIScreen.screens.map { $0.screenshot() }
        let big = shots.max { $0.image.size.width * $0.image.size.height < $1.image.size.width * $1.image.size.height }!
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]!.replacingOccurrences(of: " ", with: "")
        try? big.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(device)-\(name).png"))
        print("SHOT \(device)-\(name)")
    }
    @MainActor func testHowTo() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        for scene in ["player", "rest", "stretch"] {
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
