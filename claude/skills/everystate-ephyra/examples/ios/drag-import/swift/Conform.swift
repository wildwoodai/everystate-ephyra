// Records one JSON line per model step for `everystate conform`, from the app itself.
// Off unless the app is launched with CONFORM_TRACE set:
//   SIMCTL_CHILD_CONFORM_TRACE=1 xcrun simctl launch booted <bundle id>
//   or, in a UI test, app.launchEnvironment["CONFORM_TRACE"] = "1"
// Call it on the main thread only, so entries are in the order the steps happened. Forward the web
// editor's steps through the existing script message handler to this same function, so JS and native
// steps land in one ordered log.
// Pull the log:  cp "$(xcrun simctl get_app_container booted <bundle id> data)/tmp/conform.jsonl" run.jsonl
import Foundation

enum Conform {
    static let url: URL? = ProcessInfo.processInfo.environment["CONFORM_TRACE"] == nil
        ? nil
        : FileManager.default.temporaryDirectory.appendingPathComponent("conform.jsonl")

    /// `action` is the spec's action name (nil for the initial state); `state` holds only the
    /// variables this code knows, under the spec's names.
    static func observe(_ action: String?, _ state: [String: Any]) {
        #if DEBUG
        guard let url else { return }
        var entry: [String: Any] = ["state": state]
        if let action { entry["action"] = action }
        guard var line = try? JSONSerialization.data(withJSONObject: entry) else { return }
        line.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
        #endif
    }
}

// In the pan handler:      Conform.observe("PickUp", ["held": photoID])
// In the import callback:  Conform.observe("FinishImport", ["layout": layout.map { $0 ?? "" }])
