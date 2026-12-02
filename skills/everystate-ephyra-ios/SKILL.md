---
name: everystate-ephyra-ios
description: >-
  Formal TLA+ (everystate) + Ephyra PBT testing for touch-based iOS and iPadOS
  apps (SwiftUI, UIKit). Catches rapid multi-touch races, @MainActor async
  re-entrancy, gesture conflicts, modal deadlocks, and Jetsam kill restoration
  via Tier 1 SwiftPM + llvm-cov and Tier 2 XCUITest Simulator + simctl.
---

# Touch-Based iOS App Testing (everystate + Ephyra)

Verify touch-first iOS/iPadOS apps (SwiftUI & UIKit) using the **Two-Tier iOS Architecture**
backed by the core closed-loop workflow in [everystate-ephyra](../everystate-ephyra/SKILL.md).

## Shared References & iOS Examples (Load On Demand)

- **Core engine, E2E, security & repo contract:**
  [everystate-reference.md](../../references/everystate-reference.md),
  [ephyra-reference.md](../../references/ephyra-reference.md),
  [integration-patterns.md](../../references/integration-patterns.md),
  [e2e-and-security-testing.md](../../references/e2e-and-security-testing.md),
  [VERIFICATION.md template](../../templates/VERIFICATION.md),
  [verification-auditor agent](../../agents/verification-auditor.md)
- **iOS Worked Examples:**
  [IosTouchCheckout.tla](../../examples/ios/IosTouchCheckout.tla),
  [IosTouchCheckout.cfg](../../examples/ios/IosTouchCheckout.cfg),
  [IosTouchCheckoutBrokenTap.cfg](../../examples/ios/IosTouchCheckoutBrokenTap.cfg),
  [IosTouchCheckoutBrokenGesture.cfg](../../examples/ios/IosTouchCheckoutBrokenGesture.cfg),
  [IosTouchCheckoutBrokenKill.cfg](../../examples/ios/IosTouchCheckoutBrokenKill.cfg),
  [ConformObserver.swift](../../examples/ios/ConformObserver.swift),
  [TouchScriptRunnerTests.swift](../../examples/ios/TouchScriptRunnerTests.swift)
- **Scripts (`../../scripts/`):**
  [check_env.py](../../scripts/check_env.py),
  [fault_proxy.py](../../scripts/fault_proxy.py),
  [trace_to_seed.py](../../scripts/trace_to_seed.py),
  [run_verification_gate.py](../../scripts/run_verification_gate.py)

---

## Step 0: iOS Preflight (macOS Required for Tier 2)

```sh
python3 <PLUGIN_ROOT>/scripts/check_env.py --platform ios
```

---

## 1. High-Risk iOS Touch Failure Taxonomy (Phase 1 Promise Inventory)

| Failure Class | Concrete iOS Bug Examples | Primary Catcher |
|---|---|---|
| **Rapid / Simultaneous Touch Races** | Double-tapping "Pay"/"Save" before UI disables; tapping two nav rows simultaneously (duplicate push / broken `NavigationPath`); tapping Submit + Cancel/Back in the same frame | `everystate` TLA+ + Tier 1 & Tier 2 `conform` |
| **`@MainActor` / `actor` Re-Entrancy** | `Task` suspends at `await`, second touch re-enters `@MainActor` method before guard commits; stale response clobbers newer input; uncancelled `Task` mutates dismissed view | Split every `await` in TLA+ / PlusCal (`everystate pcal`) + Tier 1 controllable async scheduler |
| **Gesture Conflicts & Mid-Gesture Interrupt** | Edge swipe-back (`interactivePopGestureRecognizer`) fighting horizontal scroll/swipe-delete; pan/pinch/long-press cancelled by alert, incoming call, Dynamic Island, Home swipe, or rotation -> wedged overlay | TLA+ `BeginGesture`/`CancelGesture` + `NoWedgedGesture` invariant + Tier 2 `XCUITest` |
| **Modal / Sheet / Navigation Deadlocks** | Presenting a sheet/alert while another sheet or push animation is in flight (SwiftUI/UIKit silently drops presentation or wedges `isPresented = true`); deep link arriving over open modal | `everystate` deadlock + liveness (`SpinnerResolves`, `<>dismissable`) + Tier 2 UI check |
| **Lifecycle, Background & Jetsam Kill** | `active -> inactive -> background -> jetsam kill -> relaunch`: unsaved draft lost, partial SwiftData/CoreData write, Keychain unavailable while locked, **backend finishes in-flight payment after app dies -> user double-charges on relaunch** | TLA+ decoupled `serverInFlight` vs `clientInFlight` + `OSKillAndRelaunch` (`IosTouchCheckout.tla`) |
| **Touch Geometry, Payloads & A11y** | Pinch scale `0.0`/extreme zoom, NaN drag velocity, Dynamic Island/safe-area edge taps, **Dynamic Type `AX5`** pushing primary CTA off-screen, RTL layout, emoji/surrogates, malformed Universal Links | Ephyra boundary generators + Tier 2 `AX5` / orientation / `simctl openurl` matrix |

---

## 2. Two-Tier iOS Testing Architecture

```text
                    ┌──────────────────────────────────────────┐
                    │ formal/AppFlow.tla + .cfg + Broken*.cfg  │
                    │ everystate -workers auto (safety+live)   │
                    └────────────────────┬─────────────────────┘
                                         │
          ┌──────────────────────────────┴──────────────────────────────┐
          ▼                                                             ▼
┌───────────────────────────────────────┐    ┌─────────────────────────────────────────┐
│ TIER 1: Fast Headless Swift Core      │    │ TIER 2: Real Touch iOS Simulator        │
│ (1,000–50,000 traces/min, zero flake) │    │ (10–200 traces + shrunk repro replays)  │
│                                       │    │                                         │
│ Ephyra (Rust) ──stdin/stdout JSONL──► │    │ Canonical JSON (`trace_to_seed.py`)     │
│ Persistent SwiftPM Worker driving     │    │   ──► `XCUITest` TouchScriptRunnerTests │
│ real ViewModel / TCA Reducer /        │    │       + `fault_proxy.py` (network ctrl) │
│ @Observable Store / Actor / GestureFSM│    │       + `simctl` openurl / terminate    │
│ with virtual clock & async queue      │    │       + MTC + ASan (pass 1) / TSan (2)  │
│   ──► `everystate conform`            │    │   ──► `ConformObserver.swift` JSONL     │
│   ──► `xcrun llvm-cov` coverage loop  │    │   ──► `everystate conform -json`        │
└───────────────────────────────────────┘    └─────────────────────────────────────────┘
```

### Golden iOS TLA+ / PlusCal Rules
1. **Split every `await` into at least two actions** (or write a PlusCal process with a label at every `await` and check with `everystate pcal --check`).
2. **Decouple backend in-flight work from client volatile state** (`serverInFlight` survives `OSKillAndRelaunch` while `clientInFlight` resets to `0`).
3. **Model non-instantaneous animations & gestures** (`gesture \in {"idle", "dragging", "swipingBack"}`) and assert `NoWedgedGesture` + liveness (`submitting ~> ~submitting`).
4. **Test every safety guard with its own broken `.cfg`** (tap guard, gesture reset, idempotent backend).

### Tier 1 — Headless SwiftPM Worker + `llvm-cov` Feedback
- Keep ViewModels/Reducers/NavigationStores/Actors in a platform-neutral Swift Package (or thin macOS Swift CLI worker).
- Ephyra spawns the Swift worker once over stdin/stdout JSONL (`{"reset": true, "ops": [...]}` -> `{"ok": true, "trace": [...]}`). If the Swift worker hits `fatalError` / `preconditionFailure` / force-unwrap crash, Ephyra restarts it, sets `ephyra::signature("swift-crash")`, and shrinks the `Vec<TouchOp>` to the minimal crashing sequence!
- **Never use floats in `TouchOp` TLA+ logs:** represent pinch/drag coordinates as scaled ints (`scalePct: 10..=400`, `xPct: 0..=100`).
- **Bridge 3 (Swift Coverage Feedback):**
  ```sh
  swift build --enable-code-coverage
  xcrun llvm-cov report .build/debug/IosStateWorker -instr-profile=default.profdata
  xcrun llvm-cov show .build/debug/IosStateWorker -instr-profile=default.profdata --show-line-counts-or-regions
  ```

### Tier 2 — Real Simulator Touch Verification (`XCUITest` + `fault_proxy.py` + `simctl`)
1. **Instrument with [`ConformObserver.swift`](../../examples/ios/ConformObserver.swift)** (`#if DEBUG`, thread-safe `NSLock` for both `@MainActor` and background actors, runtime `assertionFailure` if `Float`/`Double`/`NSNull` is passed). Tag all interactive controls with stable `.accessibilityIdentifier("...")`.
2. **Build once for fast iterative replay:**
   ```sh
   xcodebuild build-for-testing \
     -scheme YourAppScheme \
     -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
     -derivedDataPath .build/ios-derived \
     -enableAddressSanitizer YES \
     -enableMainThreadChecker YES
   ```
   *(Run a second pass with `-enableThreadSanitizer YES` — ASan and TSan are mutually exclusive in Xcode.)*
3. **Export canonical scripts & replay with [`TouchScriptRunnerTests.swift`](../../examples/ios/TouchScriptRunnerTests.swift):**
   ```sh
   python3 <PLUGIN_ROOT>/scripts/trace_to_seed.py ce.json \
     --spec-name IosTouchCheckout --swift-enum TouchAction --out-json /tmp/ios_script.json
   ```
   - Drive network steps (`PaySucceed`/`PayFail`/`BackendFinishAfterKill`) deterministically via [`fault_proxy.py`](../../scripts/fault_proxy.py).
   - **Fail loudly (`XCTFail`)** on any unmapped action — never silently skip.
4. **Extract Simulator trace & validate with all 4 gates (`run_verification_gate.py`):**
   ```sh
   CONTAINER=$(xcrun simctl get_app_container booted com.example.YourApp data)
   cp "$CONTAINER/tmp/conform_trace.jsonl" ./traces/ios_sim_run.jsonl
   ```
5. **Mandatory iOS Environment Matrix** (replay top shrunk scripts across):
   - Animations **ON** vs **OFF** (catches mid-transition sheet/push collisions).
   - **Dynamic Type `AX5`:** `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge` (assert primary CTAs remain `isHittable`).
   - **Orientation & iPad Split View** mid-gesture/mid-request.
   - **Deep Links:** `xcrun simctl openurl booted "myapp://..."` while a modal/sheet is open.
   - **Cold Kill Restoration:** `app.terminate()` + relaunch without `-UITEST_RESET_STATE`.

---

## 3. Full-Stack E2E, Visual Proof, Flake Prevention & Convergence

- **Risk Tiers & `VERIFICATION.md`:** Select **`Quick` / `Standard` / `Deep`** from repo-local `VERIFICATION.md` before building new TLA+ specs (see [everystate-ephyra](../everystate-ephyra/SKILL.md)).
- **Tier 2.5 Full-Stack & Visual E2E:** Pass `--upstream` to `fault_proxy.py` to test against a real local backend/DB while still holding payment/sync endpoints deterministically; inspect `XCTAttachment` Simulator screenshots (including `AX5` Dynamic Type and landscape layouts) against design guidelines (see [e2e-and-security-testing.md](../../references/e2e-and-security-testing.md)).
- **Security Layer (`Deep` mode):** Verify Keychain access-while-locked, Universal Link parameter validation, and logout/re-login account isolation.
- **Fresh-Context Audit & Convergence:** Invoke `verification-auditor` in `Deep` mode, cap fix cycles at 3 (fix whole `@MainActor`/gesture bug classes), archive confirmed bugs under `traces/incidents/`, and run `run_verification_gate.py --incidents-dir ... --pr-summary ...`.
- **Zero `sleep()` in Tier 1:** Use virtual clock + explicit async delivery ops so `EPHYRA_REPLAY` is 100% deterministic.
- **Tier 2 deliberate races vs. settled steps:** Emit double-taps back-to-back without waiting, then wait on an accessibility predicate or deterministic `fault_proxy.py` release before asserting post-transition invariants.
- **Tier 1 PASS + Tier 2 `conform` exit `20`:** Confirmed SwiftUI/UIKit view-layer bug (missing `.disabled()`, swipe-back bypassing guard, or duplicate `onAppear` trigger).
