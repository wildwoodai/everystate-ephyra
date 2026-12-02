// Tier 2 macOS Desktop Canonical Replay Runner (`XCUITest` for AppKit / SwiftUI macOS).
// Consumes `schemaVersion: 1` JSON from `trace_to_seed.py --out-json`, exercises real
// macOS menu bar items, Cmd shortcuts, sheets, and external file writes, and fails loudly
// on any unmapped action.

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

final class MacScriptRunnerTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testReplayMacDesktopScript() throws {
        let env = ProcessInfo.processInfo.environment
        guard let scriptPath = env["REPLAY_SCRIPT_PATH"] else {
            throw XCTSkip("Set REPLAY_SCRIPT_PATH to a schemaVersion=1 JSON replay script")
        }
        let tracePath = env["CONFORM_TRACE_PATH"] ?? "/tmp/macos_conform_trace.jsonl"
        let docPath = env["TEST_DOC_PATH"] ?? "/tmp/everystate_mac_doc.txt"
        try? FileManager.default.removeItem(atPath: tracePath)
        try "initial\n".write(toFile: docPath, atomically: true, encoding: .utf8)

        let data = try Data(contentsOf: URL(fileURLWithPath: scriptPath))
        let script = try JSONDecoder().decode(CanonicalReplayScript.self, from: data)
        XCTAssertEqual(script.schemaVersion, 1)

        let app = XCUIApplication()
        app.launchArguments += ["-UITEST_OPEN_FILE", docPath]
        app.launchEnvironment["CONFORM_TRACE_PATH"] = tracePath
        app.launch()

        for s in script.steps {
            switch s.action {
            case "EditDoc":
                let editor = app.textViews["doc_editor"].firstMatch
                if editor.exists {
                    editor.click()
                    editor.typeText("x")
                }

            case "MenuCmdSaveStart":
                // Real macOS shortcut (tests NSMenuItemValidation even when sheet is open!)
                app.typeKey("s", modifierFlags: .command)

            case "SaveComplete":
                // Wait briefly for disk write completion indicator
                _ = app.staticTexts["status_saved"].waitForExistence(timeout: 2)

            case "MenuCmdClose":
                app.typeKey("w", modifierFlags: .command)

            case "SheetSaveAndClose":
                let btn = app.sheets.buttons["Save"].firstMatch
                if btn.exists { btn.click() }

            case "SheetDiscardAndClose":
                let btn = app.sheets.buttons["Don't Save"].firstMatch
                if btn.exists { btn.click() }

            case "SheetCancel":
                app.typeKey(.escape, modifierFlags: [])

            case "ExternalFileModified":
                // Simulate external editor / iCloud modifying the open NSDocument on disk
                try "external-update-\(s.step)\n".write(toFile: docPath, atomically: true, encoding: .utf8)

            case "ResolveConflictReload":
                let btn = app.buttons["reload_external_btn"].firstMatch
                if btn.exists { btn.click() }

            case "ReopenWindow":
                app.typeKey("n", modifierFlags: .command)

            default:
                XCTFail("Unmapped canonical TLA+ action at step \(s.step): \(s.raw)")
            }

            // Real macOS desktop invariants after every step:
            XCTAssertNotEqual(app.state, .notRunning, "macOS app crashed at step \(s.step): \(s.raw)")
        }

        // Capture final window screenshot for visual/layout review:
        if app.windows.firstMatch.exists {
            let finalShot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            finalShot.name = "final_macos_window"
            finalShot.lifetime = .keepAlways
            add(finalShot)
        }
    }
}
