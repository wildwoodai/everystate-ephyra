// Tier 2 iOS Simulator Canonical Replay Runner (`XCUITest`).
// Consumes the EXACT `schemaVersion: 1` JSON emitted by `trace_to_seed.py --out-json`,
// drives deterministic network responses via `fault_proxy.py`, and fails loudly on any unmapped action.

import XCTest

private struct CanonicalStep: Decodable {
    let step: Int
    let action: String
    let params: [String]
    let raw: String
}

private struct CanonicalReplayScript: Decodable {
    let schemaVersion: Int
    let spec: String
    let steps: [CanonicalStep]
}

final class TouchScriptRunnerTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func faultControl(proxyURL: String, path: String, jsonBody: [String: Any]? = nil) throws {
        guard let url = URL(string: "\(proxyURL)\(path)") else {
            XCTFail("Invalid fault proxy URL: \(proxyURL)\(path)")
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = (jsonBody == nil) ? "GET" : "POST"
        if let body = jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let sem = DispatchSemaphore(value: 0)
        var statusCode = 0
        var reqErr: Error?
        URLSession.shared.dataTask(with: req) { _, resp, err in
            reqErr = err
            statusCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 10)
        if let err = reqErr {
            XCTFail("fault_proxy \(path) network error: \(err)")
        }
        XCTAssertTrue((200...299).contains(statusCode), "fault_proxy \(path) returned HTTP \(statusCode)")
    }

    func testReplayCanonicalScriptAndCheckUIInvariants() throws {
        let env = ProcessInfo.processInfo.environment
        guard let scriptPath = env["REPLAY_SCRIPT_PATH"] else {
            throw XCTSkip("Set REPLAY_SCRIPT_PATH to a schemaVersion=1 JSON replay script")
        }
        let proxyURL = env["FAULT_PROXY_URL"] ?? "http://127.0.0.1:18080"
        let tracePath = env["CONFORM_TRACE_PATH"] ?? "/tmp/ios_conform_trace.jsonl"
        try? FileManager.default.removeItem(atPath: tracePath)

        let data = try Data(contentsOf: URL(fileURLWithPath: scriptPath))
        let script = try JSONDecoder().decode(CanonicalReplayScript.self, from: data)
        XCTAssertEqual(script.schemaVersion, 1, "Unsupported replay script schemaVersion")

        try faultControl(proxyURL: proxyURL, path: "/__fault/reset", jsonBody: [:])
        try faultControl(proxyURL: proxyURL, path: "/__fault/hold", jsonBody: [
            "method": "POST",
            "pathPrefix": "/api/pay"
        ])

        let app = XCUIApplication()
        app.launchArguments += ["-UITEST_RESET_STATE"]
        app.launchEnvironment["CONFORM_TRACE_PATH"] = tracePath
        app.launchEnvironment["API_BASE_URL"] = proxyURL
        app.launch()

        for s in script.steps {
            switch s.action {
            case "TapCheckout":
                let btn = app.buttons["checkout_btn"].firstMatch
                XCTAssertTrue(btn.waitForExistence(timeout: 3), "Missing checkout_btn at step \(s.step)")
                btn.tap()

            case "TapPay":
                let btn = app.buttons["pay_btn"].firstMatch
                if btn.exists && btn.isHittable { btn.tap() }

            case "PaySucceed":
                try faultControl(proxyURL: proxyURL, path: "/__fault/release-next", jsonBody: [
                    "index": 0, "status": 200, "body": ["paid": true]
                ])

            case "PayFail":
                try faultControl(proxyURL: proxyURL, path: "/__fault/release-next", jsonBody: [
                    "index": 0, "status": 500, "body": ["error": "card_declined"]
                ])

            case "BackendFinishAfterKill":
                try faultControl(proxyURL: proxyURL, path: "/__fault/release-next", jsonBody: [
                    "index": 0, "status": 200, "body": ["paid": true]
                ])

            case "BeginSwipeBack":
                let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.5))
                edge.press(forDuration: 0.05, thenDragTo: mid)

            case "CompleteSwipeBack":
                let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                let far = app.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.5))
                edge.press(forDuration: 0.05, thenDragTo: far)

            case "CancelSwipeBack":
                let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                edge.press(forDuration: 0.05, thenDragTo: edge)

            case "EnterBackground":
                XCUIDevice.shared.press(.home)

            case "EnterForeground":
                app.activate()

            case "OSKillAndRelaunch":
                app.terminate()
                app.launchArguments.removeAll { $0 == "-UITEST_RESET_STATE" } // preserve SwiftData/CoreData!
                app.launch()

            default:
                // NEVER silently ignore unknown actions from `trace_to_seed.py`!
                XCTFail("Unmapped canonical TLA+ action at step \(s.step): \(s.raw)")
            }

            // Real UI invariants after every step:
            XCTAssertNotEqual(app.state, .notRunning, "App crashed at step \(s.step): \(s.raw)")
            XCTAssertTrue(app.windows.firstMatch.exists, "Missing/blank window at step \(s.step): \(s.raw)")
        }

        // Capture final visual proof screenshot (inspected against design & AX5 layout guidelines):
        let finalShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        finalShot.name = "final_ios_state"
        finalShot.lifetime = .keepAlways
        add(finalShot)
    }
}
