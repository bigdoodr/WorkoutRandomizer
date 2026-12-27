import XCTest

final class TmpFoldTests: XCTestCase {
    @MainActor private func fold(_ state: String) { host("hinge?state=\(state)") }
    @MainActor private func host(_ command: String) {
        let udid = ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? "booted"
        let done = expectation(description: "fold")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8765/\(command)&udid=\(udid)")!) { data, _, error in
            print("FOLD \(command)", data.flatMap { String(data: $0, encoding: .utf8) } ?? "", String(describing: error))
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 60)
        Thread.sleep(forTimeInterval: 4)
    }
    @MainActor private func snap(_ app: XCUIApplication, _ name: String) {
        let shots = XCUIScreen.screens.map { $0.screenshot() }
        let big = shots.max { $0.image.size.width * $0.image.size.height < $1.image.size.width * $1.image.size.height }!
        try? big.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(name).png"))
        print("SHOT \(name) window \(app.windows.firstMatch.frame) image \(big.image.size)")
    }
    @MainActor private func turn(tall: Bool, _ app: XCUIApplication) {
        for orientation in ["landscapeLeft", "portrait"] {
            let frame = app.windows.firstMatch.frame
            if (frame.height > frame.width) == tall { return }
            host("rotate?to=\(orientation)")
        }
    }
    @MainActor func testFold() throws {
        continueAfterFailure = true
        fold("flat")
        let app = XCUIApplication()
        for scene in ["player", "rest"] {
            app.launchArguments = ["-screenshotMode", "-screenshotScene", scene]
            app.launch()
            Thread.sleep(forTimeInterval: 14)
            turn(tall: true, app)
            snap(app, "\(scene)-1flat")
            fold("half")
            snap(app, "\(scene)-2laptop")
            turn(tall: false, app)
            snap(app, "\(scene)-3book")
            turn(tall: true, app)
            fold("flat")
            snap(app, "\(scene)-4flatagain")
        }
    }
}
