# everystate + Ephyra Verification Plugin for Antigravity and Claude Code

> **Two versions, one workflow.** The repo root is the **Antigravity** plugin. The **Claude Code** version lives in [`claude/`](./claude/README.md): the same five skills and auditor agent, rewritten for Claude Code's tools, with the shared scripts and examples packed inside the plugin. Install it with `/plugin marketplace add wildwoodai/everystate-ephyra` then `/plugin install everystate-ephyra@everystate-ephyra`, or as personal skills with `bash claude/install.sh`.

> **Credits & Inspirations — built on the work of:**
> - **[everystate](https://github.com/mattzcarey/everystate)** by [@mattzcarey](https://github.com/mattzcarey) (MIT License) — lightning-fast, Java-free TLA+ model checker & trace conformance engine in Rust.
> - **[Ephyra](https://github.com/datadog-labs/ephyra)** by [Datadog Labs](https://github.com/datadog-labs) (MIT License) — agentic Rust property-based testing framework with verifiable generators, shrinkers, coverage hill-climbing, and causality analysis.
> - **[Addy Osmani](https://x.com/addyosmani)** — workflow design (`Quick`/`Standard`/`Deep` risk-scaled verification, fresh-context adversarial auditing, 3-cycle convergence guardrails, incident-driven eval corpora, `VERIFICATION.md`, security layer, visual E2E proof, and state-machine explainers) directly inspired by his article **[How the Claude Code team does code review](https://x.com/addyosmani/status/2114604912520921136)** (adapted from Anthropic's *[Solving code review at Anthropic](https://claude.dev/blog/solving-code-review-at-anthropic/)*).
>
> *All credit for the underlying engines and verification methodology belongs to their respective creators and contributors. This repository (`wildwoodai/everystate-ephyra`) is an independent community Antigravity plugin packaging skills, a read-only auditor agent, scripts, templates, and platform examples around those ideas.*

---

## What Is This Skill For? (In Simple Terms)

Ordinary unit tests only check the handful of scenarios you explicitly remember to write. The bugs that actually wake teams up at 2 AM hide in the unexpected combinations:

- A user **double-taps "Pay"** before the button disables, or iOS kills the app mid-payment and they get charged twice on relaunch.
- **Two browser tabs** edit the same cart or an older slow network response arrives *after* a newer one and silently overwrites newer user data.
- Pressing **`Cmd+S` or `Cmd+W`** on macOS while a save sheet is open closes a window mid-write, or an iCloud/external edit gets blindly clobbered.
- **Windows Defender or Search Indexer** locks a file during autosave (`ERROR_SHARING_VIOLATION`) and corrupts a user's document.

This plugin teaches your Antigravity AI agent a risk-scaled, layered workflow to **find, reproduce, shrink, audit, and prove out those exact bugs automatically** — across backend services, web apps, iOS apps, macOS desktop apps, and Windows desktop apps.

---

## Why Is It So Helpful?

Most testing setups suffer from one of two blind spots:
- **Formal models (TLA+)** find subtle concurrency and design bugs exhaustively, *but they only test a model — not your real code.*
- **Property-based testing / fuzzing** hammers your real code with thousands of inputs, *but without a precise stateful oracle it often misses subtle protocol/state-machine bugs or doesn't know what "correct" looks like across async steps.*

Combining **everystate**, **Ephyra**, and **layered adversarial verification** closes those gaps:

| What You Need | How This Plugin Helps |
|---|---|
| **Right-sized rigor (`Quick` / `Standard` / `Deep`)** | Scales verification by **change risk** (via repo-local `VERIFICATION.md`): fast regression + screenshot smoke on low-risk copy tweaks; full TLA+ + Ephyra + security + fresh-context audit on billing, auth, sync, file locks, and concurrency. |
| **Catch design bugs before shipping** | **everystate** exhaustively checks *every reachable interleaving* of your state machine in milliseconds (no Java required) — catching race conditions, deadlocks, and stuck spinners before random tests ever run. |
| **Catch real-code & edge-case bugs** | **Ephyra** throws thousands of valid-by-construction interaction sequences and edge-case payloads at your *real code*, uses code coverage to hunt down untested branches, and **shrinks** every failure down to the smallest 3–5 step reproducer. |
| **Prevent model-vs-code drift** | **`everystate conform`** checks the trace emitted by your real running app step-by-step against your verified TLA+ blueprint — catching the exact step where implementation diverges from design. |
| **No fake-green tests & no endless loops** | Enforces **4 verification gates** + a permanent **incident eval corpus (`--incidents-dir`)**, delegates to a **fresh-context read-only `verification-auditor` subagent** to kill confirmation bias, and caps fix loops at **3 cycles** so agents converge instead of spiraling. |
| **Zero-flake real UI & Full-Stack E2E** | Replays shrunk sequences on real UIs (Playwright, `XCUITest`, `FlaUI`), supports proxying to real local backends (`fault_proxy.py --upstream`), captures **visual screenshots** for design checks, and outputs a paste-ready **PR Verification Proof (`--pr-summary`)**. |

---

## How It Works (5 Simple Steps)

```text
 1. Risk & Promises     2. Model-Check Design     3. Fuzz Real Code (Tier 1)     4. Real UI / E2E (Tier 2+)     5. Independent Audit
 Read VERIFICATION.md ─► everystate checks all  ─► Ephyra runs 1,000s of ops   ─► Playwright / XCUITest / FlaUI ─► verification-auditor
 & pick Quick/Std/Deep   interleavings + broken    + checks real traces with      + fault_proxy (--upstream)       (fresh context) +
                         guard mutation gate       everystate conform + coverage  + visual screenshots             --pr-summary proof
```

1. **Classify risk & load `VERIFICATION.md`:** Pick `Quick`, `Standard`, or `Deep` based on the change's blast radius and list the app's non-negotiable promises (including security boundaries in `Deep` mode).
2. **Verify the design (`everystate`):** Model interleavable steps in TLA+ or PlusCal, prove safety & liveness exhaustively, and prove invariants aren't vacuous with a broken `.cfg` mutation gate.
3. **Hammer the real implementation (`Ephyra` + `everystate conform`):** Drive real code at thousands of traces/min in a deterministic headless harness (Tier 1), check every trace against the model, climb code coverage, and shrink bugs to minimal sequences.
4. **Verify real UI, visual layout & full-stack E2E (Tier 2 & Tier 2.5):** Replay counterexamples on the real browser, iOS Simulator, macOS app, or Windows app with deterministic network fault injection (`fault_proxy.py`, optionally forwarding `--upstream` to a real local backend/DB) and automatic screenshot capture.
5. **Fresh-context audit, incident archive & runnable PR proof:** Have the read-only **`verification-auditor`** subagent audit model-to-code fidelity, observer coverage, and security invariants in a fresh context; archive every caught bug under `traces/incidents/`; output `--pr-summary` with explicit blind spots and rollback plan (plus an optional Mermaid state-machine explainer for teammates).

### Does This Do End-to-End (E2E) Testing?
- **Yes for targeted state-machine & UI E2E (Tier 2):** Every platform skill launches the real compiled app in Playwright, iOS `XCUITest`, macOS `XCUITest`, or Windows `FlaUI` UIA3 with real clicks, gestures, shortcuts, multi-tab sync, file locks, and process kills.
- **Yes for full-stack & visual E2E (Tier 2.5):** Point `fault_proxy.py --upstream` at your real local backend/DB to test full UI → API → DB flows while still deterministically holding racy endpoints, inspect key-state screenshots against design guidelines, and run a release-build startup smoke check (see [references/e2e-and-security-testing.md](./references/e2e-and-security-testing.md)).

---

## Included Skills (5) & Agent (1)

| Component | Target | Tier 1 (Fast Headless Core) | Tier 2 / 2.5 (Real UI, Visual & Full-Stack E2E) |
|---|---|---|---|
| `everystate-ephyra` *(skill)* | Backend services, libraries, parsers, protocols, CLIs (+ UI router) | Rust direct or polyglot stdio worker (`llvm-cov`) | Subprocess / localhost service harness |
| `everystate-ephyra-web` *(skill)* | Web apps, SPAs, PWAs (React, Next.js, Vue, Svelte) | Persistent Bun/Node worker + V8 coverage + WASM `conform` (~2–10 ms/call) | Multi-tab Playwright + `fault_proxy.py` + screenshots + Chrome DevTools MCP |
| `everystate-ephyra-ios` *(skill)* | Touch-first iOS & iPadOS apps (SwiftUI, UIKit) | Persistent SwiftPM worker + `llvm-cov` | `XCUITest` Simulator + `simctl` + `AX5` screenshots + MTC/ASan/TSan |
| `everystate-ephyra-macos` *(skill)* | macOS desktop apps (AppKit, SwiftUI macOS, Catalyst, macOS Electron/Tauri) | Persistent SwiftPM / Rust worker + `llvm-cov` | macOS `XCUITest` + `NSAccessibility` + menu/`Cmd` shortcuts + `NSDocument` + screenshots |
| `everystate-ephyra-windows` *(skill)* | Windows desktop apps (WinUI 3, WPF, WinForms, Win32/C++, Windows Electron/Tauri) | Persistent `.NET` / C++ ASan / Rust worker + `coverlet` | Windows UI Automation (`FlaUI` UIA3) + Win32 file locks + DPI screenshots + AppVerifier |
| `verification-auditor` *(agent)* | Independent fresh-context read-only auditor | Verifies TLA+ `file:line` fidelity, `ConformObserver` completeness, generator honesty, and security invariants (no nitpicking) | Outputs exact counts (`Blocking` / `Important` / `Pre-existing`) and residual blind spots |

---

## Installation

**Claude Code:** see [claude/README.md](./claude/README.md#install). The options below are for Antigravity.

### Option 1: Antigravity CLI (Recommended)
```bash
agy plugin install https://github.com/wildwoodai/everystate-ephyra
```

### Option 2: Direct Global Clone (Antigravity App / IDE)
```bash
git clone https://github.com/wildwoodai/everystate-ephyra ~/.gemini/config/plugins/everystate-ephyra
```

### Option 3: Team Project Auto-Load
Copy or add this repo as a git submodule at `<your-project>/.agents/plugins/everystate-ephyra/` (and optionally copy [templates/VERIFICATION.md](./templates/VERIFICATION.md) to your repo root) so every teammate gets all 5 skills and the `verification-auditor` agent automatically.

Invoke any skill naturally in chat or explicitly via slash commands (`/everystate-ephyra`, `/everystate-ephyra-web`, `/everystate-ephyra-ios`, `/everystate-ephyra-macos`, `/everystate-ephyra-windows`).

---

## Prerequisites

Run the cross-platform preflight checker to inspect what is installed for your platform:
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
| `scripts/run_verification_gate.py` | Enforces all **4 mandatory gates** + **permanent incident eval corpus (`--incidents-dir`)** + paste-ready **PR Verification Proof (`--pr-summary`)**. Supports PlusCal checksum (`--pcal-check`), `--min-observations`, `--fail-on-notes`, `--require-actions-from-spec`, and Windows-safe `SPEC=PATH` pairing. |
| `scripts/trace_to_seed.py` | Converts `everystate -json` counterexamples into a canonical `schemaVersion: 1` replay script JSON consumed by Playwright, XCUITest, and FlaUI, plus Rust/Swift/TypeScript/C# seed snippets. |
| `scripts/conform_worker.mjs` | Persistent Bun/Node WASM `everystate conform` worker (~2 ms/call in Bun, ~10 ms/call in Node, fresh isolated WASM instance per call). |
| `scripts/fault_proxy.py` | Zero-dependency deterministic localhost HTTP fault-injection proxy (`/__fault/hold`, `release`, `release-next`, `fail`, `reset`) with optional `--upstream` forwarding for full-stack Tier 2.5 E2E replay. |

---

## Quick Verification Smoke Test

Run the unified gate against all 5 bundled platform TLA+ specs, 7 broken mutation configs, valid/negative conformance traces, and the sample incident eval corpus:

```bash
python3 scripts/run_verification_gate.py \
  --spec examples/core/SpecOracle.tla \
  --broken-cfg examples/core/SpecOracle.tla=examples/core/SpecOracleBroken.cfg \
  --trace examples/core/SpecOracle.tla=examples/core/valid_trace.jsonl \
  --expect-mismatch examples/core/SpecOracle.tla=examples/core/negative_trace.jsonl \
  --incidents-dir examples/core/SpecOracle.tla=examples/core/incidents \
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
  --broken-cfg examples/windows/WinDocumentSave.tla=examples/windows/WinDocumentSaveBroken.cfg \
  --risk-tier deep \
  --pr-summary -
```

---

## License

MIT — see [LICENSE](./LICENSE). Upstream tools **[everystate](https://github.com/mattzcarey/everystate)** and **[Ephyra](https://github.com/datadog-labs/ephyra)** are also MIT-licensed by their respective authors.
