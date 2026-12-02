# everystate + Ephyra Verification Plugin for Antigravity

> **Built on the shoulders of two awesome open-source MIT projects:**
> - **[everystate](https://github.com/mattzcarey/everystate)** by [@mattzcarey](https://github.com/mattzcarey) — lightning-fast, Java-free TLA+ model checker & trace conformance engine in Rust.
> - **[Ephyra](https://github.com/datadog-labs/ephyra)** by [Datadog Labs](https://github.com/datadog-labs) — agentic Rust property-based testing framework with verifiable generators, shrinkers, coverage hill-climbing, and causality analysis.
>
> *All credit for the underlying formal verification and property-based testing engines belongs to their creators and contributors. This repository (`wildwoodai/everystate-ephyra`) is an independent community Antigravity plugin packaging workflows, scripts, references, and platform templates around both tools.*

---

## What Is This Skill For? (In Simple Terms)

Ordinary unit tests only check the handful of scenarios you explicitly remember to write. The bugs that actually wake teams up at 2 AM hide in the unexpected combinations:

- A user **double-taps "Pay"** before the button disables, or iOS kills the app mid-payment and they get charged twice on relaunch.
- **Two browser tabs** edit the same cart or an older slow network response arrives *after* a newer one and silently overwrites newer user data.
- Pressing **`Cmd+S` or `Cmd+W`** on macOS while a save sheet is open closes a window mid-write, or an iCloud/external edit gets blindly clobbered.
- **Windows Defender or Search Indexer** locks a file during autosave (`ERROR_SHARING_VIOLATION`) and corrupts a user's document.

This plugin teaches your Antigravity AI agent a disciplined, end-to-end workflow to **find, reproduce, shrink, and prove out those exact bugs automatically** — across backend services, web apps, iOS apps, macOS desktop apps, and Windows desktop apps.

---

## Why Is It So Helpful?

Most testing setups suffer from one of two blind spots:
- **Formal models (TLA+)** find subtle concurrency and design bugs exhaustively, *but they only test a model — not your real code.*
- **Property-based testing / fuzzing** hammers your real code with thousands of inputs, *but without a precise stateful oracle it often misses subtle protocol/state-machine bugs or doesn't know what "correct" looks like across async steps.*

Combining **everystate** and **Ephyra** closes both blind spots at once:

| What You Need | How This Plugin Helps |
|---|---|
| **Catch design bugs before shipping** | **everystate** exhaustively checks *every reachable interleaving* of your state machine in milliseconds (no Java required) — catching race conditions, deadlocks, and stuck spinners that random tests miss. |
| **Catch real-code & edge-case bugs** | **Ephyra** throws thousands of valid-by-construction interaction sequences and edge-case payloads at your *real code*, uses code coverage to hunt down untested error branches, and automatically **shrinks** every failure down to the smallest 3–5 step reproducer. |
| **Prevent model-vs-code drift** | **`everystate conform`** reads the trace emitted by your real running app and checks every single step against your verified TLA+ design — catching the exact moment real code diverges from the spec. |
| **No fake-green tests** | Enforces **4 built-in verification gates** (broken-mutation "see it fail" check, `ephyra check` generator verification, negative-trace "see `conform` fail" check, and full action coverage) so you never get fooled by a vacuous spec or a broken test harness. |
| **Zero-flake real UI replay** | Includes a deterministic localhost **fault-injection proxy** (`scripts/fault_proxy.py`) so Playwright, `XCUITest`, and `FlaUI` can replay exact out-of-order network responses and crashes on the real UI without flaky `sleep()` hacks. |

---

## How It Works (4 Simple Steps)

```text
 1. List Promises      2. Model-Check Design       3. Fuzz Real Code (Tier 1)      4. Replay Real UI (Tier 2)
 (never double-charge, ──► everystate checks all ──► Ephyra runs 1,000s of ops   ──► Playwright / XCUITest /
  never lose edits,        possible interleavings    against real code + checks      FlaUI replays shrunk bugs
  never wedge UI)          + broken-guard check      traces via everystate conform   with deterministic faults
```

1. **Define what "correct" means first:** The agent reads your code and docs to build a concise **Promise Inventory** of the highest-risk flows (payments, sync, navigation, saving, auth, crash recovery).
2. **Verify the design (`everystate`):** Writes a small, fast TLA+ (or PlusCal) blueprint of the interleavable steps, checks safety & liveness exhaustively, and proves the checks actually work by flipping a guard in a broken `.cfg` and watching it fail.
3. **Hammer the real implementation (`Ephyra` + `everystate conform`):** Drives your real code at high speed in a deterministic headless harness (Tier 1), verifies every trace against the TLA+ model, uses coverage feedback to reach deep error paths, and shrinks any bug down to a minimal replayable sequence.
4. **Verify the real UI & OS behavior (Tier 2):** Replays counterexamples and shrunk bug sequences on the real browser, iOS Simulator, macOS window, or Windows desktop app — checking real gestures, menus, shortcuts, multi-tab sync, file locks, accessibility, and crash recovery.

---

## Included Skills (5)

Instead of one bloated prompt, the plugin splits cleanly into a lean core plus four platform-tailored skills so the agent loads only the exact tooling and bug playbooks your app needs:

| Skill | Target Platform | Tier 1 (Fast Headless Core) | Tier 2 (Real UI Replay) |
|---|---|---|---|
| `everystate-ephyra` | Backend services, libraries, parsers, protocols, CLIs, polyglot systems (+ UI router) | Rust direct or polyglot stdio worker (`llvm-cov`) | Subprocess / localhost service harness |
| `everystate-ephyra-web` | Web apps, SPAs, PWAs (React, Next.js, Vue, Svelte) | Persistent Bun/Node worker + V8 coverage + WASM `conform` (~2–10 ms/call) | Multi-tab Playwright + `fault_proxy.py` + Chrome DevTools MCP |
| `everystate-ephyra-ios` | Touch-first iOS & iPadOS apps (SwiftUI, UIKit) | Persistent SwiftPM worker + `llvm-cov` | `XCUITest` Simulator + `simctl` + `AX5` + MTC/ASan/TSan |
| `everystate-ephyra-macos` | macOS desktop apps (AppKit, SwiftUI macOS, Catalyst, macOS Electron/Tauri) | Persistent SwiftPM / Rust worker + `llvm-cov` | macOS `XCUITest` + `NSAccessibility` + menu/`Cmd` shortcuts + `NSDocument` |
| `everystate-ephyra-windows` | Windows desktop apps (WinUI 3, WPF, WinForms, Win32/C++, Windows Electron/Tauri) | Persistent `.NET` / C++ ASan / Rust worker + `coverlet` | Windows UI Automation (`FlaUI` UIA3) + Win32 file-lock injection + AppVerifier |

---

## Installation

### Option 1: Antigravity CLI (Recommended)
```bash
agy plugin install https://github.com/wildwoodai/everystate-ephyra
```

### Option 2: Direct Global Clone (Antigravity App / IDE)
```bash
git clone https://github.com/wildwoodai/everystate-ephyra ~/.gemini/config/plugins/everystate-ephyra
```

### Option 3: Team Project Auto-Load
Copy or add this repo as a git submodule at `<your-project>/.agents/plugins/everystate-ephyra/` so every teammate gets all 5 skills automatically when opening the project in Antigravity.

Once installed, invoke any skill naturally in chat or explicitly via slash commands (`/everystate-ephyra`, `/everystate-ephyra-web`, `/everystate-ephyra-ios`, `/everystate-ephyra-macos`, `/everystate-ephyra-windows`).

---

## Prerequisites

Run the cross-platform preflight checker to see what is installed for your platform:
```bash
python3 scripts/check_env.py --platform all
```

- **Core (required):**
  - `everystate` (no Java required): `brew install mattzcarey/tap/everystate`, `npm i -g everystate`, or `cargo install everystate`
  - Rust >= 1.88 (`rustc` / `cargo`) + optional `cargo install ephyra-cli`
  - Python 3 (stdlib only — zero pip dependencies)
- **Web (optional):** `bun` or `node`, `npm i -D everystate` (for `scripts/conform_worker.mjs`), Playwright
- **iOS / macOS (optional):** macOS + Xcode (`swift`, `xcodebuild`, `xcrun simctl`, `xcrun llvm-cov`)
- **Windows (optional):** `.NET` SDK (`dotnet`), `FlaUI.UIA3` for Tier 2 Windows UI Automation

---

## Bundled Scripts (`scripts/`)

| Script | Purpose |
|---|---|
| `scripts/check_env.py` | Cross-platform preflight check (`--platform core\|web\|ios\|macos\|windows\|all`). |
| `scripts/run_verification_gate.py` | Enforces all **4 mandatory gates**: (1) valid spec + broken `.cfg` mutation + PlusCal checksum (`--pcal-check`), (2) `ephyra check`, (3) negative trace (`--expect-mismatch`), (4) non-vacuous `--min-observations`, `--fail-on-notes`, and full `--require-actions-from-spec` coverage. Uses Windows-safe `SPEC=PATH` pairing. |
| `scripts/trace_to_seed.py` | Converts `everystate -json` counterexamples into a canonical `schemaVersion: 1` replay script JSON consumed by Playwright, XCUITest, and FlaUI, plus Rust/Swift/TypeScript/C# seed snippets. |
| `scripts/conform_worker.mjs` | Persistent Bun/Node WASM `everystate conform` worker (~2 ms/call in Bun, ~10 ms/call in Node, fresh isolated WASM instance per call). |
| `scripts/fault_proxy.py` | Zero-dependency deterministic localhost HTTP fault-injection proxy (`/__fault/hold`, `release`, `release-next`, `fail`, `reset`) for zero-flake Tier 2 out-of-order network replay. |

---

## Quick Verification Smoke Test

Run the unified gate against all 5 bundled platform TLA+ specs, 7 broken mutation configs, and valid/negative conformance traces:

```bash
python3 scripts/run_verification_gate.py \
  --spec examples/core/SpecOracle.tla \
  --broken-cfg examples/core/SpecOracle.tla=examples/core/SpecOracleBroken.cfg \
  --trace examples/core/SpecOracle.tla=examples/core/valid_trace.jsonl \
  --expect-mismatch examples/core/SpecOracle.tla=examples/core/negative_trace.jsonl \
  --require-actions-from-spec examples/core/SpecOracle.tla \
  --fail-on-notes \
  --spec examples/web/WebCartSync.tla \
  --broken-cfg examples/web/WebCartSync.tla=examples/web/WebCartSyncBroken.cfg \
  --spec examples/ios/IosTouchCheckout.tla \
  --broken-cfg examples/ios/IosTouchCheckout.tla=examples/ios/IosTouchCheckoutBrokenTap.cfg \
  --broken-cfg examples/ios/IosTouchCheckout.tla=examples/ios/IosTouchCheckoutBrokenGesture.cfg \
  --broken-cfg examples/ios/IosTouchCheckout.tla=examples/ios/IosTouchCheckoutBrokenKill.cfg \
  --spec examples/macos/MacDocumentSave.tla \
  --broken-cfg examples/macos/MacDocumentSave.tla=examples/macos/MacDocumentSaveBroken.cfg \
  --spec examples/windows/WinDocumentSave.tla \
  --broken-cfg examples/windows/WinDocumentSave.tla=examples/windows/WinDocumentSaveBroken.cfg
```

---

## License

MIT — see [LICENSE](./LICENSE). Upstream tools **[everystate](https://github.com/mattzcarey/everystate)** and **[Ephyra](https://github.com/datadog-labs/ephyra)** are also MIT-licensed by their respective authors.
