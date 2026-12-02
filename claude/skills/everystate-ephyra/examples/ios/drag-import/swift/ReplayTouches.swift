// A UI test that replays one generated touch sequence in the Simulator, to confirm a shrunk
// counterexample in the real app. Too slow to search with: use it on what the model or Ephyra found.
//   xcodebuild build-for-testing -scheme <UITest scheme> -destination 'platform=iOS Simulator,name=<device>'
//   TEST_RUNNER_TOUCH_OPS="$PWD/ops.json" xcodebuild test-without-building -scheme <UITest scheme> \
//     -destination 'platform=iOS Simulator,name=<device>' -only-testing:<UITest target>/ReplayTouches/testReplay
// xcodebuild strips the TEST_RUNNER_ prefix, so the test reads TOUCH_OPS. The path is on the Mac, which a
// Simulator test can read and a device test can't.
// ops.json: [{"op":"drag","from":[0.3,0.4],"to":[0.7,0.4]}, {"op":"backgroundFor","seconds":3}, ...]
// Points are fractions of the window, so one sequence works on every device size.
// Ops: tap, doubleTap, longPress (at), drag (from, to), pinch (scale, optional element), wait (seconds),
// background, backgroundFor (seconds), terminateInBackground, rotate (to: "landscape" or "portrait").
// Not possible from XCUITest: a pointercancel mid-drag, a web content process kill, or an import finishing
// at an exact moment. Reach those through a debug-only hook the test can trigger, added only with consent.
import XCTest

final class ReplayTouches: XCTestCase {
    func testReplay() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["TOUCH_OPS"], "set TEST_RUNNER_TOUCH_OPS")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let ops = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])

        let app = XCUIApplication()
        app.launchEnvironment["CONFORM_TRACE"] = "1"   // also record the run for `everystate conform`
        app.launch()

        func point(_ op: [String: Any], _ key: String) throws -> XCUICoordinate {
            let p = try XCTUnwrap(op[key] as? [Double], "\(key) must be [x, y]")
            return app.coordinate(withNormalizedOffset: CGVector(dx: p[0], dy: p[1]))
        }

        for (step, op) in ops.enumerated() {
            XCTContext.runActivity(named: "step \(step): \(op)") { _ in }
            switch op["op"] as? String {
            case "tap":
                try point(op, "at").tap()
            case "doubleTap":
                try point(op, "at").doubleTap()
            case "longPress":
                try point(op, "at").press(forDuration: 1.0)
            case "drag":
                try point(op, "from").press(forDuration: 0.3, thenDragTo: try point(op, "to"))
            case "pinch":
                // XCUICoordinate can't pinch: an element can, centered on itself. Name the element by
                // accessibility identifier or label (web content exposes aria-label as the label);
                // without one, the whole web view is pinched. scale > 1 zooms in, velocity matches its sign.
                let scale = try XCTUnwrap(op["scale"] as? Double)
                let target: XCUIElement
                if let name = op["element"] as? String {
                    target = app.descendants(matching: .any)
                        .matching(NSPredicate(format: "identifier == %@ OR label == %@", name, name)).firstMatch
                    XCTAssertTrue(target.waitForExistence(timeout: 5), "no element named \(name)")
                } else {
                    target = app.webViews.firstMatch
                }
                target.pinch(withScale: scale, velocity: scale > 1 ? 1 : -1)
            case "wait":
                Thread.sleep(forTimeInterval: op["seconds"] as? Double ?? 1)
            case "background":
                XCUIDevice.shared.press(.home)
                app.activate()
            case "backgroundFor":
                XCUIDevice.shared.press(.home)
                Thread.sleep(forTimeInterval: op["seconds"] as? Double ?? 3)
                app.activate()
            case "terminateInBackground":
                // The system ending a backgrounded app; the relaunch keeps launchEnvironment, so the
                // run's log and state restoration carry on.
                XCUIDevice.shared.press(.home)
                app.terminate()
                app.launch()
            case "rotate":
                XCUIDevice.shared.orientation = (op["to"] as? String) == "landscape" ? .landscapeLeft : .portrait
            default:
                XCTFail("unknown op at step \(step): \(op)")
            }
        }
        XCTAssertEqual(app.state, .runningForeground, "the app is no longer running")
    }
}
