---
name: everystate-ephyra-web
description: >-
  Formal TLA+ (everystate) + Ephyra PBT testing for web apps, SPAs, and PWAs
  (React, Next.js, Vue, Svelte). Catches out-of-order fetch/AbortController races,
  multi-tab BroadcastChannel/IndexedDB bugs, offline/reload desync, and UI regressions
  via Tier 1 Node/Bun + WASM conform and Tier 2 Playwright & Chrome DevTools MCP.
---

# Web App Comprehensive Testing (everystate + Ephyra)

Verify modern web apps (SPAs, SSR/Next.js, PWAs) using the **Two-Tier Web Architecture**
backed by the core closed-loop workflow in [everystate-ephyra](../everystate-ephyra/SKILL.md).

## Shared References & Web Examples (Load On Demand)

- **Core engine, E2E, security & repo contract:**
  [everystate-reference.md](../../references/everystate-reference.md),
  [ephyra-reference.md](../../references/ephyra-reference.md),
  [integration-patterns.md](../../references/integration-patterns.md),
  [e2e-and-security-testing.md](../../references/e2e-and-security-testing.md),
  [VERIFICATION.md template](../../templates/VERIFICATION.md),
  [verification-auditor agent](../../agents/verification-auditor.md)
- **Web Worked Examples:**
  [WebCartSync.tla](../../examples/web/WebCartSync.tla),
  [WebCartSync.cfg](../../examples/web/WebCartSync.cfg),
  [WebCartSyncBroken.cfg](../../examples/web/WebCartSyncBroken.cfg),
  [ConformObserver.ts](../../examples/web/ConformObserver.ts),
  [playwright_script_runner.spec.ts](../../examples/web/playwright_script_runner.spec.ts)
- **Scripts (`../../scripts/`):**
  [check_env.py](../../scripts/check_env.py),
  [conform_worker.mjs](../../scripts/conform_worker.mjs),
  [fault_proxy.py](../../scripts/fault_proxy.py),
  [trace_to_seed.py](../../scripts/trace_to_seed.py),
  [run_verification_gate.py](../../scripts/run_verification_gate.py)

---

## Step 0: Web Preflight & Risk Tier

```sh
python3 <PLUGIN_ROOT>/scripts/check_env.py --platform web
```

1. Read repo-local `VERIFICATION.md` (if present) and pick **`Quick` / `Standard` / `Deep`** risk mode (see [everystate-ephyra](../everystate-ephyra/SKILL.md)).
2. Web repos already have Node/Bun, so **always default to the persistent WASM `conform_worker.mjs` (~2 ms/call in Bun, ~10 ms/call in Node)** for high-throughput Tier 1 conformance checking.

---

## 1. High-Risk Web App Failure Taxonomy (Phase 1 Promise Inventory)

Audit these seven web-specific bug classes first:

| Failure Class | Concrete Web App Bug Examples | Primary Catcher |
|---|---|---|
| **Async `fetch` & `AbortController` Races** | Fast filter/search typing or cart edits fire two requests; earlier slow response resolves *after* newer response and overwrites UI; uncancelled `useEffect` commits after unmount | TLA+ split `UserEdit`/`DeliverResponse` + Tier 1 fetch queue permutation + `fault_proxy.py` |
| **React StrictMode & Optimistic Rollback** | StrictMode double-invokes effect -> duplicate mutation/WebSocket subscribe; optimistic update fails after a second optimistic edit and rolls back the wrong state | TLA+ `OptimisticApply` / `Rollback` + Ephyra shadow-model sequence fuzzing |
| **Multi-Tab State Races** | Two open tabs mutate cart/auth/draft simultaneously via `localStorage`, `IndexedDB`, `BroadcastChannel`, or Web Locks -> silent lost update or stale tab regression | TLA+ `Tabs = {"t1", "t2"}` (`WebCartSync.tla`) + Tier 2 multi-page Playwright context |
| **Router, History & Hard Reload Desync** | Browser Back/Forward (`popstate`), `F5` reload mid-request, or URL query-param edit desyncs client store from server/storage; SSR hydration mismatch | TLA+ `ReloadTab` resetting RAM while keeping `localStorage` + Tier 2 `page.reload()` / `goBack()` |
| **Auth 401 Refresh Storms** | 3 parallel API calls get `401` simultaneously, triggering 3 parallel refresh-token exchanges that invalidate each other and log the user out | PlusCal (`everystate pcal`) modeling mutex/single-flight refresh + `fault_proxy.py` |
| **Offline Queue & Service Worker Staleness** | Offline edits queue up, reconnect replays out of order or duplicates; SW serves stale cached API/chunk across deploy | TLA+ `GoOffline`/`GoOnline` + Tier 2 `context.setOffline(true)` |
| **Form Double-Submit, Modals & A11y Focus Traps** | Double-clicking Submit before disabled; Escape/Backdrop closing outer modal while inner dialog is open -> stuck `aria-hidden`/`inert` or orphaned focus trap; DOM/listener leaks | TLA+ modal stack + Tier 2 Playwright keyboard-only (`Tab`/`Enter`/`Escape`) + Chrome DevTools MCP |

---

## 2. Two-Tier Web Testing Architecture

```text
                    ┌──────────────────────────────────────────┐
                    │ formal/WebFlow.tla + .cfg + Broken.cfg   │
                    │ everystate -workers auto (safety+live)   │
                    └────────────────────┬─────────────────────┘
                                         │
          ┌──────────────────────────────┴──────────────────────────────┐
          ▼                                                             ▼
┌───────────────────────────────────────┐    ┌─────────────────────────────────────────┐
│ TIER 1: Fast Headless JS/TS Store     │    │ TIER 2: Real Browser (Playwright)       │
│ (5,000–50,000 traces/min, zero flake) │    │ (10–200 traces + shrunk repro replays)  │
│                                       │    │                                         │
│ Ephyra (Rust) ──stdin/stdout JSONL──► │    │ Canonical JSON (`trace_to_seed.py`)     │
│ Persistent Bun/Node Worker driving    │    │   ──► Playwright multi-tab runner       │
│ real Redux/Zustand/XState/TanStack/   │    │       + `fault_proxy.py` (deterministic │
│ Service layer with fake timers &      │    │         hold/reorder/500/abort)         │
│ controllable fetch/BroadcastChannel   │    │   ──► `ConformObserver.ts` via          │
│   ──► `conform_worker.mjs` (WASM)     │    │       `context.exposeFunction`          │
│   ──► V8 coverage (`NODE_V8_COVERAGE`)│    │   ──► fail-fast console/pageerror       │
└───────────────────────────────────────┘    └─────────────────────────────────────────┘
```

### Tier 1 — Headless JS/TS Store Worker + V8 Coverage Feedback
- Spawn one persistent Bun or Node worker from Ephyra (`tests/ephyra-harness/`) that imports the real frontend store/reducer/query-cache/API client with an injected **controllable `fetch` queue** (explicit `DeliverResponse(reqId, status, body)` ops instead of real sockets) and **fake timers** (`AdvanceTimer(ms)`).
- Validate traces through [`conform_worker.mjs`](../../scripts/conform_worker.mjs) (Option 1B) for ~2–10 ms/call with zero cross-call WASM leakage.
- **Bridge 3 (JS/TS Coverage Feedback):** Run the worker under `NODE_V8_COVERAGE=./coverage/v8` (or `c8` / `bun test --coverage`) and inspect uncovered branches in reducers, abort handlers, and optimistic rollbacks — add missing transitions to both `<Spec>.tla` and the Ephyra shadow generator!

### Tier 2 — Real Browser Replay (`Playwright` + `fault_proxy.py` + Chrome DevTools MCP)
1. **Instrument with [`ConformObserver.ts`](../../examples/web/ConformObserver.ts):** Active only when `window.__CONFORM_ENABLED__` is set; automatically asserts no `null`/`NaN`/floats are emitted; streams ordered multi-tab observations via `context.exposeFunction('__conformPush', ...)`.
2. **Start [`fault_proxy.py`](../../scripts/fault_proxy.py)** and run [`playwright_script_runner.spec.ts`](../../examples/web/playwright_script_runner.spec.ts) consuming `schemaVersion: 1` scripts from `trace_to_seed.py --out-json`.
   - Every `UserEdit` / `Click` triggers real DOM interaction (`getByTestId`, `getByRole`).
   - Every `DeliverResponse` / `ApiFail` calls `fault_proxy.py` (`/__fault/release-next` or `/__fault/fail/<id>`) to control exact response order with zero `sleep()` race flake!
   - **Fail loudly** on any `pageerror`, `console.error`, unhandled rejection, or unmapped TLA+ action.
3. **Web Environment Matrix (Run top shrunk scripts across):**
   - **Multi-Tab:** Two pages in the same `BrowserContext` (`t1`, `t2`) sharing `localStorage`/`IndexedDB`/`BroadcastChannel`.
   - **Offline / Flaky Network:** `context.setOffline(true)` -> queue actions -> `setOffline(false)` -> reload.
   - **Viewport & Input:** Desktop + narrow mobile viewport (`375x667`), keyboard-only navigation (`Tab`/`Shift+Tab`/`Enter`/`Escape`), and React StrictMode enabled.
4. **Chrome DevTools MCP Handoff (Deep Browser Audits):**
   After conformance passes, pair with installed Chrome DevTools skills when relevant:
   - `a11y-debugging` for semantic HTML, ARIA modal focus traps, contrast, and keyboard navigation.
   - `cookie-debugging` for 401/403 refresh loops, `SameSite`/`Partitioned` cookie issues, and auth redirects.
   - `memory-leak-debugging` for heap-snapshot checks after repeating a modal/route navigation cycle 20x.

---

## 3. Full-Stack E2E, Visual Proof, Security & Convergence Rules

- **Tier 2.5 Full-Stack & Visual E2E:** Run `fault_proxy.py --upstream http://127.0.0.1:<api_port>` against your real local backend/DB to test full-stack user journeys while still deterministically holding racy endpoints; inspect `playwright_script_runner.spec.ts` screenshots against design guidelines (see [e2e-and-security-testing.md](../../references/e2e-and-security-testing.md)).
- **Use PlusCal (`everystate pcal`)** for multi-`await` async pipelines (auth refresh locks, optimistic mutation + retry queues) and raw TLA+ for multi-tab/router event machines.
- **Model `localStorage`/`IndexedDB` separately from in-memory React/store state** so `ReloadTab` wipes volatile RAM and exposes hydration/restoration bugs.
- **Security Layer (`Deep` mode):** Model auth/session revocation and cross-tab account switching (`Login(A) -> Logout -> Login(B)` zero-leak invariant), paired with `cookie-debugging`.
- **Fresh-Context Audit, Incidents & 4 Gates:** Invoke `verification-auditor` in `Deep` mode, cap fix cycles at 3 (fix whole bug classes, tag `Pre-existing` separately), archive real bugs under `traces/incidents/`, and run `run_verification_gate.py --incidents-dir ... --pr-summary ...`.
- If Tier 1 passes but Tier 2 Playwright trace fails `everystate conform` (exit `20`), you have confirmed a **real DOM/React/browser-binding bug** (e.g., missing `disabled` attribute, missing `AbortController` hookup, or hydration race).
