# Integration Patterns: everystate <-> Ephyra Closed Loop

Concrete engineering patterns, the **4 Mandatory Gates**, the **Canonical Replay Schema**,
the **Deterministic Fault-Proxy**, and **Polyglot Harnesses** shared across all five
`everystate-ephyra` skills. `<skill-dir>` below is the core `everystate-ephyra` skill folder
(the "Base directory" shown when the skill loads).

---

## 1. The 4 Mandatory Verification Gates

Never declare a verification suite healthy until ALL FOUR gates pass in [`../scripts/run_verification_gate.py`](../scripts/run_verification_gate.py):

| Gate | Command / Flag | What It Proves |
|---|---|---|
| **1. Valid Spec + Broken Mutation ("See It Fail")** | `--spec Spec.tla --broken-cfg SpecBroken.cfg` (+ `--pcal-check` if PlusCal) | The TLA+ design satisfies invariants/liveness, and breaking a guard actually triggers exit `10/11/12/13` (invariants aren't vacuous). |
| **2. Ephyra Generator Verification** | `--ephyra-dir tests/ephyra-harness` (`ephyra check` -> exit `0`) | Generators, final-type shrinkers, mutators, and metrics satisfy validity, cycle-freedom, and finiteness across thousands of inputs. |
| **3. Negative Trace ("See `conform` Fail")** | `--expect-mismatch traces/negative.jsonl` | Your `ConformObserver` + `everystate conform` pipeline actually rejects diverging behavior (exit `20/12/13`) instead of silently passing via omitted variables! |
| **4. Non-Vacuous & Full Action Coverage** | `--min-observations N --fail-on-notes --require-actions-from-spec Spec.tla` | Recorded traces are non-trivial, emit zero partial-observability ambiguity notes, and exercise **every** action in `Next` (no dead actions!). |

---

## 2. The 4 Closed-Loop Bridges

### Bridge 1 — Spec-as-Oracle (`Ephyra` -> JSONL -> `everystate conform`)

```text
Ephyra Shadow Generator (Vec<Op>)
        │
        ▼
  Real SUT Harness ──► writes trace.jsonl (logged at state commit points)
        │
        ▼
everystate conform -json (native CLI OR persistent conform_worker.mjs)
        │
        ├── exit 0  ──► PASS (check matched >= min && no ambiguity notes!)
        ├── exit 20 ──► FAIL ("conform-mismatch:<action>") -> Ephyra shrinks Vec<Op>!
        ├── exit 12/13 ► FAIL ("spec-model-bug:<name>") -> Fix TLA+ model first!
        └── exit 21/22 ► FAIL ("conform-harness-error") -> Fix trace recorder!
```

**Three Throughput Tiers:**
- **Option 1A (Subprocess CLI):** ~5–20 ms/call, zero JS dependency. Great for 50–1,000 traces.
- **Option 1B (Persistent WASM Worker):** Spawn [`../scripts/conform_worker.mjs`](../scripts/conform_worker.mjs) once (`bun run` ~2 ms/call, `node` ~10 ms/call, isolated WASM per call, constant RSS). Default for **Web** and high-throughput campaigns.
- **Option 1C (Two-Tier Oracle for 100k+ fuzz runs):** Run fast in-process invariants on every iteration, and call `everystate conform` on every coverage-novel input (`tested.novelty() > 0`), every Nth input (`i % 20 == 0`), and **always** during shrinking & regression replay.

**Clean Trace Rules:**
- Log **at the exact commit point** (inside `@MainActor`, reducer commit, lock, or DB transaction).
- **Never emit `null` or floats** for TLA+ variables (use `"NONE"` sentinels and scaled ints like `scalePct`).
- Always log **all safety-critical variables** involved in `INVARIANT`s; use `{"k": v, "...": 0}` partial maps for per-worker/per-tab maps.
- Keep `-hidden 0` and `-stutter` off by default; fix missing instrumentation instead of weakening the checker.

### Bridge 2 — Counterexample-to-Seed (`everystate` -> Canonical Replay JSON -> `Ephyra` + Tier 2 UI)

Whenever `everystate -json Spec.tla` exits `11/12/13` (or `conform` exits `20`):

```sh
everystate -json Spec.tla > .ephyra/ce.json || true
python3 <skill-dir>/scripts/trace_to_seed.py .ephyra/ce.json \
  --spec-name Spec \
  --out-json .ephyra/replay_script.json \
  --rust-enum Op
```

**Canonical Replay Script Schema (`schemaVersion: 1`):**
Every Tier 2 runner (`Playwright`, `XCUITest` iOS/macOS, `FlaUI` Windows) consumes this exact JSON schema and **MUST fail loudly** (`throw`/`XCTFail`/`Assert.Fail`) on any unmapped `action`:

```json
{
  "schemaVersion": 1,
  "spec": "IosTouchCheckout",
  "status": "invariant",
  "violated": "ChargedAtMostOnce",
  "loopTo": null,
  "steps": [
    { "step": 1, "action": "TapCheckout", "params": [], "raw": "TapCheckout" },
    { "step": 2, "action": "TapPay", "params": [], "raw": "TapPay" },
    { "step": 3, "action": "PaySucceed", "params": [], "raw": "PaySucceed" }
  ]
}
```

1. Confirm in real code as a deterministic regression test (Tier 1 + Tier 2).
2. Invest the sequence into Ephyra's `SeedPool` (`pool.invest(seed_ops, Validity { valid: true, score: 1.0 })`) so `loops::fuzz`/`loops::target` mutates around the bug's neighborhood to uncover adjacent defects!

### Bridge 3 — Coverage & Causality Feedback (`Ephyra` -> `everystate`)

- **Uncovered branch -> missing model transition:** Inspect `.ephyra/coverage/*.html`, `llvm-cov` (Swift/C++), V8 `c8` (JS/TS), or `coverlet` (.NET). Unreached error/eviction/cancellation/recovery branches usually reveal failure modes missing from **both** the Ephyra generator and `<Spec>.tla`. Model them in TLA+ first, re-check, then extend the generator.
- **Late failure -> missing invariant:** Implement `ephyra::Trace` on your shadow generator and run `loops::causality(&mut run, 32, 8)`. When `causality.jump` identifies step `k` as the state-poisoning step, add an immediate TLA+ `INVARIANT` catching that corrupted intermediate state at step `k`.

### Bridge 4 — Multi-Bug Campaigns & Parallel Work in Claude Code

- Run `EPHYRA_FAILURES=10` with explicit `ephyra::signature(...)` so long campaigns shrink *every* distinct bug instead of stopping at the first.
- **Parallelize with Claude Code tools:**
  - While authoring `<Spec>.tla`, dispatch an **Explore** agent (Agent tool) to map the codebase's state transitions, async suspension points, and persistence boundaries into the Phase 1 **Promise Inventory**. Send independent agents in one message so they run together.
  - Run `everystate -workers auto` model checks while scaffolding `tests/ephyra-harness/` or building Tier 2 binaries (`xcodebuild build-for-testing` / `dotnet build`).
  - Start long fuzz campaigns and UI builds with the Bash tool's `run_in_background`; you are notified when they finish, so don't poll.

---

## 3. Deterministic Tier 2 Network Interleaving (`fault_proxy.py`)

Real UI races almost always involve async responses arriving out of order or after user navigation/reload/kill. Never use flaky `sleep()` calls in Tier 2!

Launch [`../scripts/fault_proxy.py`](../scripts/fault_proxy.py) in the Tier 2 test setup (`--port 18080`, optionally `--upstream http://127.0.0.1:3000`):
1. Point the Web app / iOS Simulator / macOS app / Windows app API base URL at `http://127.0.0.1:18080`.
2. Register hold rules before replaying a script:
   `POST /__fault/hold` with `{"method": "POST", "pathPrefix": "/api/pay"}`.
3. When the canonical replay script executes a UI step (`TapPay`, `ClickSave`), the app sends `POST /api/pay`, which the proxy **deterministically holds**.
4. When the canonical replay script executes a network/backend step (`PaySucceed`, `PayFail`, `DeliverStaleResponse`), the Tier 2 runner calls:
   - `POST /__fault/release-next` (`{"index": 0, "status": 200, "body": {...}}` — use `"index": 1` before `"index": 0` to force **exact out-of-order delivery**!), or
   - `POST /__fault/fail/<id>` (`{"status": 500}` or `{"abort": true}` for abrupt connection drop).

---

## 4. Polyglot Harness Layout (Zero Invasive Edits to Target Project)

```text
<project>/
├── formal/
│   ├── Protocol.tla
│   ├── Protocol.cfg                # Valid spec (safety + liveness, or Safety.cfg + Liveness.cfg)
│   └── ProtocolBroken.cfg          # Mandatory "See it fail" mutation check
├── traces/
│   ├── valid/                      # Recorded passing JSONL traces
│   └── negative/                   # Mandatory "See conform fail" broken traces
└── tests/ephyra-harness/           # Standalone Cargo crate
    ├── Cargo.toml                  # ephyra = "0.0.1", serde, serde_json
    ├── .cargo/config.toml          # Optional LLVM coverage config
    └── tests/
        ├── generators.rs           # #[ephyra::generator] shadow-model gens + shrinkers/mutators
        ├── spec_conformance.rs     # Drives SUT -> JSONL -> conform_worker.mjs / CLI
        └── oracles.rs              # Crash, round-trip, metamorphic & differential oracles
```

### Safe Non-Rust Worker Isolation

| Target | Driver Pattern | Safety / Isolation |
|---|---|---|
| **JS/TS / Python / .NET / Swift / Go** | Persistent worker subprocess over stdin/stdout JSONL | Restart worker on crash/broken pipe or watchdog timeout; record crash with `ephyra::signature("worker-crash")` so Ephyra shrinks the crashing op sequence! |
| **CLI / Compiler** | `std::process::Command` with temp dir + watchdog thread timeout | Catches segfaults, `SIGABRT`, OOM, and hangs |
| **C / C++ library** | Child worker compiled with `-fsanitize=address,undefined` | **Always** isolate FFI/ASan in a child process so crashes shrink cleanly instead of killing the Ephyra runner |
| **HTTP / DB server** | Localhost connection + deterministic reset (`TRUNCATE`/fresh DB/reset endpoint) | Record observations at server commit boundaries into one ordered JSONL stream |
