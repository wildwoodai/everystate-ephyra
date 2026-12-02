// Drop-in JSONL trace recorder for iOS & macOS apps (SwiftUI / UIKit / AppKit) targeting `everystate conform`.
// Compiled only in DEBUG builds so Release / App Store binaries carry zero overhead.
//
// Upgrades:
//   - Thread-safe (`NSLock`) so both `@MainActor` ViewModels and background Swift `actor`s can log cleanly.
//   - Actively rejects `NSNull`, `Float`, `Double`, and `NaN` in DEBUG (which `everystate conform` rejects).

import Foundation

#if DEBUG
public final class ConformObserver: @unchecked Sendable {
    public static let shared = ConformObserver()

    private let lock = NSLock()
    private let traceURL: URL?
    private var fileHandle: FileHandle?

    private init() {
        let env = ProcessInfo.processInfo.environment
        if let path = env["CONFORM_TRACE_PATH"], !path.isEmpty {
            self.traceURL = URL(fileURLWithPath: path)
        } else if env["CONFORM_TRACE_AUTO"] == "1" {
            self.traceURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("conform_trace.jsonl")
        } else {
            self.traceURL = nil
        }

        if let url = traceURL {
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            self.fileHandle = try? FileHandle(forWritingTo: url)
            _ = try? self.fileHandle?.seekToEnd()
        }
    }

    /// Recursively verify no `NSNull` or floating-point numbers appear in TLA+ state.
    private static func validateTlaValue(_ value: Any, path: String) {
        if value is NSNull {
            assertionFailure("ConformObserver: \(path) is NSNull; everystate conform rejects null — use sentinel string")
            return
        }
        if value is Double || value is Float {
            assertionFailure("ConformObserver: \(path) is floating-point; everystate conform requires Int — scale to integer")
            return
        }
        if let arr = value as? [Any] {
            for (idx, item) in arr.enumerated() {
                validateTlaValue(item, path: "\(path)[\(idx)]")
            }
            return
        }
        if let dict = value as? [String: Any] {
            for (k, v) in dict where k != "..." {
                validateTlaValue(v, path: "\(path).\(k)")
            }
        }
    }

    /// Record one TLA+ observation line at a state commit point (`action: nil` for `Init`).
    public func record(
        action: String?,
        params: Any? = nil,
        state: [String: Any]
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = fileHandle else { return }

        Self.validateTlaValue(state, path: "state")

        var payload: [String: Any] = [
            "ts": Int64(Date().timeIntervalSince1970 * 1000),
            "state": state
        ]
        if let action = action {
            payload["action"] = action
        }
        if let params = params {
            payload["params"] = params
        }

        guard JSONSerialization.isValidJSONObject(payload),
              var data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        else {
            assertionFailure("ConformObserver: state contains non-JSON value")
            return
        }
        data.append(0x0A) // '\n'
        try? handle.write(contentsOf: data)
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        try? fileHandle?.synchronize()
        try? fileHandle?.close()
        fileHandle = nil
    }
}
#else
public final class ConformObserver: @unchecked Sendable {
    public static let shared = ConformObserver()
    @inlinable public func record(action: String?, params: Any? = nil, state: [String: Any]) {}
    @inlinable public func close() {}
}
#endif
