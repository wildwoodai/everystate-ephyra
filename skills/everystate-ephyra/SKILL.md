---
name: everystate-ephyra
description: >-
  Formal TLA+ model checking (everystate) combined with agentic Rust property-based
  testing (Ephyra) for backend services, libraries, parsers, protocols, CLIs, and
  state machines. Use for comprehensive verification, concurrency/protocol testing,
  or checking code traces with `everystate conform` (routes UI apps to platform skills).
---

# Comprehensive Testing with everystate + Ephyra (Core)

Combine **everystate** (`mattzcarey/everystate`) and **Ephyra** (`datadog-labs/ephyra`)
into a single closed-loop verification workflow so neither design bugs nor
implementation bugs slip through.

> **UI App Router:** If you are testing a UI application, load the specialized
> platform skill instead of improvising UI harnesses here:
> - **Web apps / SPAs / PWAs:** [everystate-ephyra-web](../everystate-ephyra-web/SKILL.md)
> - **iOS / iPadOS touch apps:** [everystate-ephyra-ios](../everystate-ephyra-ios/SKILL.md)
> - **macOS desktop apps:** [everystate-ephyra-macos](../everystate-ephyra-macos/SKILL.md)
> - **Windows desktop apps:** [everystate-ephyra-windows](../everystate-ephyra-windows/SKILL.md)

## Shared Companion Files (Load On Demand)

- **everystate CLI, PlusCal, state-space hygiene, `conform` & exit codes:**
  [everystate-reference.md](../../references/everystate-reference.md)
- **Ephyra API, shadow-model generators, shrinking, coverage & escalation:**
  [ephyra-reference.md](../../references/ephyra-reference.md)
- **4 Mandatory Gates, 4 Closed-Loop Bridges, Canonical Replay & Polyglot Harnesses:**
  [integration-patterns.md](../../references/integration-patterns.md)
- **Core Worked Examples:**
  [SpecOracle.tla](../../examples/core/SpecOracle.tla),
  [SpecOracle.cfg](../../examples/core/SpecOracle.cfg),
  [SpecOracleBroken.cfg](../../examples/core/SpecOracleBroken.cfg),
  [ephyra_conform_harness.rs](../../examples/core/ephyra_conform_harness.rs),
  [conform_observer.rs](../../examples/core/conform_observer.rs)
- **Shared Scripts (`../../scripts/`):**
  [check_env.py](../../scripts/check_env.py),
  [run_verification_gate.py](../../scripts/run_verification_gate.py),
  [trace_to_seed.py](../../scripts/trace_to_seed.py),
  [conform_worker.mjs](../../scripts/conform_worker.mjs)

---

## Step 0: Cross-Platform Preflight

Run the preflight script (relative to this plugin's `scripts/` directory):

```sh
python3 <PLUGIN_ROOT>/scripts/check_env.py --platform core
```

- **everystate** requires no Java (`brew install mattzcarey/tap/everystate`, `npm i -g everystate`, `cargo install everystate`, or `npx everystate`).
- **Ephyra** requires Rust >= 1.88 (`ephyra = "0.0.1"`) and `cargo install ephyra-cli`.
- For **non-Rust targets** (Python, TS, Go, C/C++, C#, CLI, HTTP/DB services), create a standalone Rust test crate (`tests/ephyra-harness/`) driving the SUT via persistent stdin/stdout worker, subprocess with timeout, or localhost connection without touching target manifests unless asked.

---

## The 6-Phase Closed-Loop Workflow

### Phase 1 — Promise Inventory (Before Writing Specs or Tests)

Read docs, types, existing tests, and fixtures first (dispatch a `research` subagent in parallel on large repos). Never invent expectations; cite a doc sentence, type, standard, or universal rule (no crash, hang, data loss, or silent corruption).

Classify the 3–5 highest-risk subsystems:
1. **Protocol / Concurrency / State-Machine Promises** -> `everystate` TLA+/PlusCal + Ephyra `conform` loop.
2. **Data / Algorithmic / Boundary Promises** -> Ephyra multi-oracle PBT (crash/ASan, round-trip, differential, metamorphic).
3. **Hybrid Stateful Systems** -> Both (TLA+ for protocol transitions + Ephyra shadow-model generator + `conform`).

### Phase 2 — Model-Check the Design (`everystate`)

Consult [everystate-reference.md](../../references/everystate-reference.md).
1. **Raw TLA+ vs. PlusCal:** Use raw TLA+ for reactive event-driven state machines; use **PlusCal** (`everystate pcal` + `--check`) for procedural multi-`await` workflows so `pc` labels are generated automatically.
2. **Model interleavable steps, not code:** Split non-atomic read-modify-write and every `await` into separate actions. Include failure modes (drops, duplicates, timeouts, retries, stale epochs, crashes). Map every action to its exact source file/function in header comments.
3. **Stay inside the state-space budget:** Target `< 100k` distinct states / `< 5s`. Abstract timestamps/UUIDs into bounded epochs (`1..2`). Separate `SpecSafety.cfg` (with `SYMMETRY` / `CONSTRAINT`) from `SpecLiveness.cfg` (with `WF`/`SF`, no `SYMMETRY`). Pass `-noconstraints` to `conform` when real traces exceed small checking bounds.
4. **Gate 1 — Valid Spec + "See It Fail" Mutation:** Run `everystate -workers auto -json Spec.tla` (exit `0`) AND verify `<Spec>Broken.cfg` fails with exit `10/11/12/13`.
5. **Convert any real counterexample immediately** via `trace_to_seed.py` into both a code-level regression test and an Ephyra `SeedPool` seed.

### Phase 3 — Verified Shadow-Model Generators & Multi-Oracle Properties (`Ephyra`)

Consult [ephyra-reference.md](../../references/ephyra-reference.md).
1. Enable `debug-assertions = true` and `overflow-checks = true` under `[profile.release]`.
2. **Prefer Shadow-Model Generators over blind `Vec<Op>`:** Track minimal shadow state to bias ~80% valid enabled transitions and ~20% adversarial out-of-state actions, scaling length with `g.size()` (never silently pin all sequences to a tiny fixed cap).
3. **Provide real final-type shrinkers and mutators** (after the last `.map`/`.and_then`), pure finite `metrics`, and `impl Trace` for `loops::causality`.
4. **Gate 2 — Mandatory `ephyra check`:** Run `ephyra check --list` and `ephyra check`; do not trust campaigns until exit `0`.
5. **Layer multiple oracles:** crash/sanitizer (isolate unsafe/FFI/C++ in a child process with timeout), round-trip, invariant/differential, metamorphic, and formal `everystate conform`.

### Phase 4 — Close the Loop (4 Bridges + Escalation Ladder)

Consult [integration-patterns.md](../../references/integration-patterns.md).
1. **Bridge 1 (`Ephyra` -> JSONL -> `everystate conform`):** Log all safety-critical variables at exact commit points (never `null` or floats!). Use native CLI subprocesses, the bundled persistent WASM worker (`conform_worker.mjs`, ~2–10 ms/call), or the Two-Tier Oracle for 100k+ runs. **Never call the Rust `everystate` crate repeatedly inside one process.** Map exit `20` -> `ephyra::signature("conform-mismatch:<action>")`, exit `12/13` -> model bug (fix TLA+ first), exit `21/22` -> harness error.
2. **Bridge 2 (`everystate` -> `Ephyra`):** Invest counterexamples from `trace_to_seed.py` into `SeedPool` (`pool.invest(...)`) so `loops::fuzz` mutates around the bug's neighborhood.
3. **Bridge 3 (Coverage & Causality -> `everystate`):** Run `ephyra test -- --features coverage` (`RUST_TEST_THREADS=1`, `EPHYRA_COVERAGE_FILTER=<sut_crate>`). Feed uncovered branches into `.ephyra/targets.jsonl`, the generator, and `<Spec>.tla`. Use `loops::causality` on late failures to discover missing intermediate TLA+ invariants.
4. **Bridge 4 (Escalation Ladder):** Never stop at a trivial green run. Progress through Round 1 (core safety + `conform`) -> Round 2 (coverage targets + faults) -> Round 3 (concurrency/boundary stress) -> Round 4 (`loops::causality` + differential/metamorphic oracles). Pivot after 2 flat coverage rounds; run `EPHYRA_FAILURES=10` to collect all distinct bugs.

### Phase 5 — Triage & Run the Unified 4-Gate Check

Classify every failure honestly: **Real implementation bug** | **Real design bug** | **Model/harness bug** (hint: a new oracle failing >1% of inputs is usually wrong) | **Intended/documented** | **Environment**. Reproduce deterministically via `EPHYRA_REPLAY=<seed>:<iter>` and land a standalone regression test before fixing code.

Run all 4 mandatory gates before declaring done:
```sh
python3 <PLUGIN_ROOT>/scripts/run_verification_gate.py \
  --spec formal/Spec.tla \
  --broken-cfg formal/SpecBroken.cfg \
  --trace traces/valid/sample.jsonl \
  --expect-mismatch traces/negative/broken.jsonl \
  --min-observations 3 \
  --fail-on-notes \
  --require-actions-from-spec formal/Spec.tla \
  --ephyra-dir tests/ephyra-harness \
  --run-ephyra-tests
```

### Phase 6 — Honest Reporting

Report separately: (1) `everystate` bounds, distinct states/depth, mutation gate, and omissions; (2) `conform` traces, negative-trace gate, action coverage, and finite-trace disclaimer; (3) `Ephyra` `ephyra check`, budgets, coverage reached, distinct `EPHYRA_REPLAY` failures, and reproducer tests; (4) highest-value next areas.

---

## Non-Negotiable Rules

- **Never weaken a TLA+ invariant, Ephyra property, or generator predicate just to pass.**
- **Never edit product code to force a pass**; land a minimal failing reproducer test first.
- **Never trust an unverified spec, observer, or generator:** require all 4 gates (broken `.cfg`, `ephyra check`, negative trace `--expect-mismatch`, and non-vacuous action coverage).
- **Never call the Rust `everystate` crate multiple times in one process.**
- **Never file upstream issues automatically** unless explicitly asked.
