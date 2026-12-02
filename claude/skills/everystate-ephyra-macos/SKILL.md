---
name: everystate-ephyra-macos
argument-hint: "[what to check, e.g. Cmd+S while the save sheet is open]"
description: Use when a macOS desktop app (AppKit, SwiftUI, Mac Catalyst, or Electron/Tauri on Mac) needs real bugs found or a risky change verified, especially menu or Cmd-shortcut re-entrancy during sheets and saves, multi-window NSDocument races, NSUndoManager corruption, iCloud or external-edit overwrites, sandbox bookmarks, sleep/wake, or drag-and-drop payloads; or when macOS XCUITest should replay a model-checked race. Uses everystate (TLA+), Ephyra and XCUITest.
---

# macOS Desktop App Testing (everystate + Ephyra)

Verify native macOS desktop apps (AppKit, SwiftUI macOS, Mac Catalyst) and macOS
Electron/Tauri hosts using the **Two-Tier macOS Architecture** backed by the core
closed-loop workflow in [everystate-ephyra](../everystate-ephyra/SKILL.md).

> **Electron or Tauri app on macOS?** Also load
> [cross-platform-desktop-ipc.md](../everystate-ephyra/references/cross-platform-desktop-ipc.md)
> for dual-process IPC concurrency, Playwright `_electron`, and `WKWebView` testing.

## Shared References & macOS Examples (Load On Demand)

- **Core engine, E2E, security & repo contract:**
  [everystate-reference.md](../everystate-ephyra/references/everystate-reference.md),
  [ephyra-reference.md](../everystate-ephyra/references/ephyra-reference.md),
  [integration-patterns.md](../everystate-ephyra/references/integration-patterns.md),
  [e2e-and-security-testing.md](../everystate-ephyra/references/e2e-and-security-testing.md),
  [VERIFICATION.md template](../everystate-ephyra/templates/VERIFICATION.md)
- **macOS Worked Examples:**
  [MacDocumentSave.tla](../everystate-ephyra/examples/macos/MacDocumentSave.tla),
  [MacDocumentSave.cfg](../everystate-ephyra/examples/macos/MacDocumentSave.cfg),
  [MacDocumentSaveBroken.cfg](../everystate-ephyra/examples/macos/MacDocumentSaveBroken.cfg),
  [MacScriptRunnerTests.swift](../everystate-ephyra/examples/macos/MacScriptRunnerTests.swift),
  [ConformObserver.swift](../everystate-ephyra/examples/ios/ConformObserver.swift) *(shared Swift observer for iOS & macOS)*
- **Scripts (in the core skill's `scripts/`):**
  [check_env.py](../everystate-ephyra/scripts/check_env.py),
  [fault_proxy.py](../everystate-ephyra/scripts/fault_proxy.py),
  [trace_to_seed.py](../everystate-ephyra/scripts/trace_to_seed.py),
  [run_verification_gate.py](../everystate-ephyra/scripts/run_verification_gate.py)

---

## Step 0: macOS Preflight

```sh
python3 "${CLAUDE_SKILL_DIR}/../everystate-ephyra/scripts/check_env.py" --platform macos
```

If `xcode-select -p` points at CommandLineTools, prefix `xcodebuild` with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Use the project's real scheme and
bundle ID, not the placeholders below, and look at XCUITest screenshots with the Read tool after
`xcrun xcresulttool export attachments --path <run>.xcresult --output-path <dir>`.

---

## 1. High-Risk macOS Desktop Failure Taxonomy (Phase 1 Promise Inventory)

| Failure Class | Concrete macOS Bug Examples | Primary Catcher |
|---|---|---|
| **Menu Bar & Keyboard Shortcut Re-Entrancy** | Pressing `Cmd+S`, `Cmd+W`, `Cmd+Z`, `Cmd+Q`, or clicking menu bar items while a window-modal sheet or async save is active (`NSMenuItemValidation` missed!) -> duplicate save or closing mid-write | `everystate` TLA+ (`MacDocumentSave.tla`) + Tier 2 `app.typeKey` / menu bar click |
| **Multi-Window & `NSDocument` Races** | Two windows viewing/editing the same document; closing last window (`window-all-closed` keeps app alive in Dock!) then reopening via Dock `activate` or Spotlight; `Settings` window mutating live doc state | TLA+ `Windows = {"w1", "w2"}` + `ReopenWindow` + Tier 2 multi-window `XCUITest` |
| **`NSFilePresenter` / iCloud / External Edit Conflicts** | Another process, Git checkout, or iCloud Drive modifies an open file on disk -> app blindly overwrites external changes instead of prompting or merging | TLA+ `ExternalFileModified` + `NoBlindOverwriteOnConflict` + Tier 2 real disk write |
| **`NSUndoManager` & Async Mutation Races** | Async operation completes mid-undo-group, or `Cmd+Z` / `Cmd+Shift+Z` fires during async save -> corrupted undo stack or stale dirty flag | TLA+ undo stack model + Ephyra round-trip & shadow-model fuzzing |
| **Window Sheets vs. App-Modal Alerts & `MenuBarExtra`** | Opening a sheet on a window that already has a sheet (AppKit queues or drops it); `MenuBarExtra` popover dismissing mid-edit and losing uncommitted text; `NSOpenPanel`/`NSSavePanel` cancel paths | TLA+ `winState \in {"open", "sheetOpen", "closed"}` + liveness `SaveAlwaysCompletes` |
| **App Sandbox, Bookmarks & Sleep/Wake** | Security-scoped bookmark expires or file moves across relaunch; App Nap / system sleep pauses timers -> expired auth/lease triggers storm on wake; malformed `NSPasteboard` / drag-drop payload | Ephyra payload/path fuzzing + crash/relaunch round-trip oracle |

---

## 2. Two-Tier macOS Desktop Architecture

```text
                    ┌──────────────────────────────────────────┐
                    │ formal/MacDoc.tla + .cfg + Broken.cfg    │
                    │ everystate -workers auto (safety+live)   │
                    └────────────────────┬─────────────────────┘
                                         │
          ┌──────────────────────────────┴──────────────────────────────┐
          ▼                                                             ▼
┌───────────────────────────────────────┐    ┌─────────────────────────────────────────┐
│ TIER 1: Fast Headless Core Worker     │    │ TIER 2: Real macOS App (`XCUITest`)     │
│ (1,000–50,000 traces/min, zero flake) │    │ (10–200 traces + shrunk repro replays)  │
│                                       │    │                                         │
│ Ephyra (Rust) ──stdin/stdout JSONL──► │    │ Canonical JSON (`trace_to_seed.py`)     │
│ Persistent SwiftPM Worker (or direct  │    │   ──► macOS `XCUITest` runner           │
│ Rust core for Tauri) driving real     │    │       (`XCUIApplication`, menu bar,     │
│ DocumentController, UndoManager,      │    │        `typeKey` Cmd shortcuts, sheets, │
│ @MainActor stores, FilePresenter mock │    │        real temp-file external edits,   │
│   ──► `everystate conform`            │    │        `fault_proxy.py` + MTC/ASan/TSan)│
│   ──► `xcrun llvm-cov` coverage loop  │    │   ──► `ConformObserver.swift` JSONL     │
└───────────────────────────────────────┘    └─────────────────────────────────────────┘
```

### Tier 1 — Fast Headless Core + `llvm-cov`
- Drive real Swift document/window/undo ViewModels via a persistent SwiftPM worker over stdin/stdout JSONL (or in-process Rust for Tauri backends!).
- Inject deterministic temp-directory filesystem faults: external file modification (`ExternalFileModified`), read-only permissions (`EACCES`), broken symlinks, and mid-write failure.
- Collect Swift coverage via `swift build --enable-code-coverage` + `xcrun llvm-cov show` and feed uncovered error/conflict/undo branches back into `<Spec>.tla` and Ephyra.

### Tier 2 — Real macOS `XCUITest` (`NSAccessibility`) + Sanitizers
1. **Instrument with [`ConformObserver.swift`](../everystate-ephyra/examples/ios/ConformObserver.swift)** (`#if DEBUG`, thread-safe `NSLock`, float/null guard) and assign stable `.accessibilityIdentifier(...)` to windows, editors, sheets, and toolbar controls.
2. **Build once with Main Thread Checker + ASan (and a separate TSan pass):**
   ```sh
   xcodebuild build-for-testing \
     -scheme YourMacApp \
     -destination 'platform=macOS' \
     -derivedDataPath .build/macos-derived \
     -enableAddressSanitizer YES \
     -enableMainThreadChecker YES
   ```
3. **Replay canonical scripts with [`MacScriptRunnerTests.swift`](../everystate-ephyra/examples/macos/MacScriptRunnerTests.swift):**
   - Exercise real **Cmd shortcuts** (`app.typeKey("s", modifierFlags: .command)`) AND **Menu Bar clicks** (`app.menuBars.menuBarItems["File"].click()`) — these catch `NSMenuItemValidation` bugs that clicking in-window buttons never exposes!
   - Mutate the open document file on disk directly from the test process to trigger real `NSFilePresenter` / `DispatchSource` conflict callbacks.
   - Start [`fault_proxy.py`](../everystate-ephyra/scripts/fault_proxy.py) for any network-backed sync/iCloud/API calls.
   - **Fail loudly (`XCTFail`)** on any unmapped action.
4. **macOS Environment Matrix (Run top shrunk scripts across):**
   - Multi-window + close-all-windows + reopen via `Cmd+N` / Dock activation.
   - Full-screen Space / Split View + macOS Reduce Motion / VoiceOver accessibility tree check.
   - Force-kill (`app.terminate()`) mid-edit -> relaunch -> verify autosave/crash restoration round-trip!
5. **Run all 4 mandatory gates** via `run_verification_gate.py` (valid spec + broken `.cfg`, `ephyra check`, negative trace `--expect-mismatch`, `--min-observations`, `--fail-on-notes`, and `--require-actions-from-spec`).

---

## 3. Full-Stack E2E, Security, Convergence & macOS Pitfalls

- **Risk Tiers & `VERIFICATION.md`:** Select **`Quick` / `Standard` / `Deep`** from repo-local `VERIFICATION.md` (auto-updater, App Sandbox, iCloud sync, and document save paths -> `Deep`).
- **Tier 2.5 Visual & Release-Bundle E2E:** Inspect `MacScriptRunnerTests.swift` `XCTAttachment` window screenshots, use `fault_proxy.py --upstream` for real sync backends, and run one uninstrumented Release `.app` launch smoke check (see [e2e-and-security-testing.md](../everystate-ephyra/references/e2e-and-security-testing.md)).
- **Security Layer (`Deep` mode):** Fuzz symlink swaps, `../` path traversal, malformed `NSPasteboard`/URL-scheme payloads, and App Sandbox / security-scoped bookmark boundaries.
- **Fresh-Context Audit & Convergence:** Dispatch the auditor in `Deep` mode with the Agent tool (`subagent_type` `everystate-ephyra:verification-auditor` as a plugin, `verification-auditor` as personal skills; fallback in the core skill's Phase 5), cap fix cycles at 3 (fix whole menu-validation/undo bug classes), archive confirmed bugs under `traces/incidents/`, and emit `--pr-summary`.
- **macOS `XCUITest` Accessibility Permission:** Ensure the terminal / Xcode runner has Accessibility permission in *System Settings > Privacy & Security > Accessibility*; report as an **Environment** issue if missing (never weaken tests).
- **App Sandbox temp paths:** In sandboxed macOS apps, write `CONFORM_TRACE_PATH` inside the app container (`CONFORM_TRACE_AUTO=1`) rather than `/tmp`.
- **Tier 1 PASS + Tier 2 `conform` exit `20`:** Usually indicates missing `validateMenuItem` / `.disabled()` on a macOS menu command, AppKit responder-chain routing to the wrong window, or SwiftUI macOS `FocusedValues` returning stale window state!
