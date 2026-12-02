# everystate + Ephyra Verification Plugin for Antigravity

A closed-loop formal verification + agentic property-based testing plugin for **Google Antigravity** combining:
- **[everystate](https://github.com/mattzcarey/everystate)** — fast, Java-free TLA+ model checker in Rust with PlusCal (`pcal`), simulation, JSONL trace conformance (`conform`), and an isolated WebAssembly API.
- **[Ephyra](https://github.com/datadog-labs/ephyra)** — agentic Rust property-based testing with valid-by-construction generators, final-type shrinkers/mutators, in-process LLVM coverage hill-climbing, multi-bug collection, and causality analysis.

Together they close each other's blind spots: `everystate` exhaustively proves concurrency, state-machine, and liveness designs, while `Ephyra` drives real code across rich payloads and deep schedules, checking real execution traces against the verified TLA+ model via `everystate conform`.

---

## Included Skills (5)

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
Copy or submodule this plugin into `<your-project>/.agents/plugins/everystate-ephyra/` so every teammate gets all 5 skills automatically when opening the repository.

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

## Credits & Acknowledgments

This plugin is built on top of two remarkable open-source verification projects — all credit for the underlying engines belongs to their creators and contributors:

- **[everystate](https://github.com/mattzcarey/everystate)** by [@mattzcarey](https://github.com/mattzcarey) (MIT License) — lightning-fast, Java-free TLA+ model checker in Rust with PlusCal translation, simulation, JSONL trace conformance (`everystate conform`), and WebAssembly support.
- **[Ephyra](https://github.com/datadog-labs/ephyra)** by [Datadog Labs](https://github.com/datadog-labs) (MIT License) — property-based testing library and CLI for the LLM era, featuring verifiable generators, final-type shrinkers/mutators, in-process LLVM coverage hill-climbing, multi-bug collection, and causality analysis.

*Note: `wildwoodai/everystate-ephyra` is an independent community Antigravity plugin that packages workflows, scripts, references, and platform templates around these tools; it is not officially affiliated with or endorsed by Datadog or the `everystate` maintainers.*

---

## License

MIT — see [LICENSE](./LICENSE).
