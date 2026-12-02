---
name: everystate-ephyra
description: >-
  Formal TLA+ model checking (everystate) combined with agentic Rust property-based
  testing (Ephyra) for backend services, libraries, parsers, protocols, CLIs, and
  state machines. Use for risk-scaled comprehensive verification, security/concurrency
  testing, incident evals, or `everystate conform` trace checking (routes UI apps).
---

# Comprehensive Testing with everystate + Ephyra (Core)

Combine **everystate** (`mattzcarey/everystate`) and **Ephyra** (`datadog-labs/ephyra`)
into a risk-scaled, closed-loop verification workflow with independent adversarial
auditing and convergence guardrails.

> **UI App Router:** For UI applications, load the specialized platform skill instead:
> - **Web apps / SPAs / PWAs:** [everystate-ephyra-web](../everystate-ephyra-web/SKILL.md)
> - **iOS / iPadOS touch apps:** [everystate-ephyra-ios](../everystate-ephyra-ios/SKILL.md)
> - **macOS desktop apps:** [everystate-ephyra-macos](../everystate-ephyra-macos/SKILL.md)
> - **Windows desktop apps:** [everystate-ephyra-windows](../everystate-ephyra-windows/SKILL.md)

## Shared Companion Files (Load On Demand)

- **Core engines & integration:**
  [everystate-reference.md](../../references/everystate-reference.md),
  [ephyra-reference.md](../../references/ephyra-reference.md),
  [integration-patterns.md](../../references/integration-patterns.md)
- **Full-Stack E2E, Visual Proof, Security Invariants, Incidents & Explainers:**
  [e2e-and-security-testing.md](../../references/e2e-and-security-testing.md)
- **Repo Verification Contract & Fresh-Context Auditor:**
  [VERIFICATION.md template](../../templates/VERIFICATION.md),
  [verification-auditor agent](../../agents/verification-auditor.md)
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

## Step 0: Preflight & Risk-Scaled Mode Selection

1. Run cross-platform preflight:
   ```sh
   python3 <PLUGIN_ROOT>/scripts/check_env.py --platform core
   ```
2. **Read repo-local `VERIFICATION.md`** (if present; create from [templates/VERIFICATION.md](../../templates/VERIFICATION.md) on long-lived projects) to load catastrophic failure definitions, risk-tier path rules, ignored paths, and past incidents.
3. **Classify change risk (`Quick` / `Standard` / `Deep`)** based on the *change*, not the author:

| Mode | When to Use | Required Scope |
|---|---|---|
| **Quick (Low)** | Docs, copy, isolated pure helpers, low-risk tweaks | Run existing `run_verification_gate.py` regressions + `EPHYRA_REPLAY` + `--incidents-dir`. Skip authoring new TLA+ specs. |
| **Standard (Medium)** | Ordinary features, APIs, state/reducer updates | Update touched `.tla` actions & Ephyra generators + 4 gates + `--incidents-dir` + recommended `verification-auditor` pass. |
| **Deep (High)** | Billing, auth, sync, storage/locks, concurrency, auto-updater, CI/security | Full 6-phase loop + multiple broken `.cfg`s + shadow-model Ephyra + coverage hill-climbing + **Security Invariant Layer** + mandatory `verification-auditor` fresh-context pass + `--pr-summary`. |

*(For non-Rust targets, create a standalone Rust crate `tests/ephyra-harness/` driving the SUT over persistent stdio JSONL, subprocess with timeout, or localhost connection.)*

---

## The 6-Phase Closed-Loop Workflow

### Phase 1 — Promise Inventory & Security Boundaries

Read docs, types, existing tests, `VERIFICATION.md`, and fixtures first (dispatch a `research` subagent in parallel on large repos). Cite a doc sentence, type, standard, or universal rule for every promise:
1. **Protocol / Concurrency / State-Machine Promises** -> `everystate` TLA+/PlusCal + Ephyra `conform`.
2. **Data / Algorithmic / Boundary Promises** -> Ephyra multi-oracle PBT (crash/ASan, round-trip, differential, metamorphic).
3. **Security Promises (mandatory in `Deep` mode)** -> Separate blocking pass: authz bypass, tenant isolation, token replay, path traversal/sandbox escapes (see [e2e-and-security-testing.md](../../references/e2e-and-security-testing.md)).

### Phase 2 — Model-Check the Design (`everystate`)

Consult [everystate-reference.md](../../references/everystate-reference.md).
1. **Raw TLA+ vs. PlusCal:** Raw TLA+ for reactive event machines; **PlusCal** (`everystate pcal` + `--check`) for procedural multi-`await` workflows.
2. **Model interleavable steps, not code:** Split every non-atomic read-modify-write and `await` into separate actions; map each action to its exact `file:line` in header comments; avoid nested `\E` in `Next` so counterexamples preserve action names.
3. **Stay inside state-space budget:** Target `< 100k` distinct states / `< 5s`. Abstract timestamps/UUIDs into bounded epochs (`1..2`). Separate `SpecSafety.cfg` (`SYMMETRY`/`CONSTRAINT`) from `SpecLiveness.cfg` (`WF`/`SF`, no `SYMMETRY`). Pass `-noconstraints` to `conform` when real traces exceed small checking bounds.
4. **Gate 1 — Valid Spec + "See It Fail" Mutation:** `everystate -workers auto -json Spec.tla` exits `0` AND `<Spec>Broken.cfg` fails with exit `10/11/12/13`.
5. **Convert any counterexample immediately** via `trace_to_seed.py` into a regression test and `SeedPool` seed.

### Phase 3 — Verified Shadow-Model Generators & Oracles (`Ephyra`)

Consult [ephyra-reference.md](../../references/ephyra-reference.md).
1. Enable `debug-assertions = true` and `overflow-checks = true` under `[profile.release]`.
2. **Use Shadow-Model Generators:** Bias ~80% valid enabled transitions + ~20% adversarial out-of-state actions, scaling length with `g.size()`.
3. **Provide real final-type shrinkers/mutators**, pure finite `metrics`, and `impl Trace`.
4. **Gate 2 — Mandatory `ephyra check`:** Run `ephyra check --list` and `ephyra check` (exit `0`).
5. **Layer multiple oracles:** crash/ASan (isolate unsafe/C++/FFI in a child process with timeout), round-trip, differential, metamorphic, security, and `everystate conform`.

### Phase 4 — Close the Loop (4 Bridges + Escalation Ladder)

Consult [integration-patterns.md](../../references/integration-patterns.md).
1. **Bridge 1 (`Ephyra` -> JSONL -> `everystate conform`):** Log all safety-critical variables at exact commit points (never `null` or floats). Use CLI, persistent WASM `conform_worker.mjs` (~2–10 ms/call), or the Two-Tier Oracle. **Never call the Rust `everystate` crate repeatedly in one process.** Map exit `20` -> `ephyra::signature("conform-mismatch:<action>")`, exit `12/13` -> model bug, exit `21/22` -> harness bug.
2. **Bridge 2 (`everystate` -> `Ephyra`):** Seed `SeedPool` from `trace_to_seed.py` so `loops::fuzz` explores adjacent bug neighborhoods.
3. **Bridge 3 (Coverage & Causality -> `everystate`):** Run `ephyra test -- --features coverage` (`RUST_TEST_THREADS=1`, `EPHYRA_COVERAGE_FILTER=<sut_crate>`). Feed uncovered branches into `.ephyra/targets.jsonl`, the generator, and `<Spec>.tla`. Use `loops::causality` on late failures to uncover missing TLA+ invariants.
4. **Bridge 4 (Escalation Ladder):** Progress Round 1 (core safety) -> Round 2 (coverage + faults) -> Round 3 (security/matrix stress) -> Round 4 (`loops::causality` + new oracles). Pivot after 2 flat coverage rounds; run `EPHYRA_FAILURES=10`.

### Phase 5 — Fresh-Context Audit, Convergence Guardrails & Unified Gate

1. **Fresh-Context Adversarial Audit:** In `Deep` mode (and recommended in `Standard`), invoke the bundled `verification-auditor` subagent (`invoke_subagent` with `TypeName: "verification-auditor"`) to independently audit model-to-code fidelity, `ConformObserver` completeness, and security invariants.
2. **Convergence Guardrails (Prevent Infinite Loops):**
   - **Cap fix/re-verify loops at 3 cycles.** After 3 cycles without converging, stop patching line-by-line and escalate/rethink the design.
   - **Fix whole bug *classes* in one pass** rather than one line per cycle.
   - **Separate `PR-introduced` vs. `Pre-existing` findings** and diff-scope re-checks after round 1 so unrelated legacy issues never stall convergence.
3. **Archive Every Confirmed Bug as a Permanent Incident Eval:** Save the minimal violating trace under `traces/incidents/` (verified via `--incidents-dir`) and record a one-line entry in `VERIFICATION.md`.
4. **Run the unified gate + PR Verification Proof:**
   ```sh
   python3 <PLUGIN_ROOT>/scripts/run_verification_gate.py \
     --spec formal/Spec.tla \
     --broken-cfg formal/Spec.tla=formal/SpecBroken.cfg \
     --traces-dir formal/Spec.tla=traces/valid \
     --expect-mismatch formal/Spec.tla=traces/negative/broken.jsonl \
     --incidents-dir formal/Spec.tla=traces/incidents \
     --min-observations 3 --fail-on-notes \
     --require-actions-from-spec formal/Spec.tla \
     --ephyra-dir tests/ephyra-harness --run-ephyra-tests \
     --risk-tier deep --pr-summary .ephyra/pr-proof.md
   ```

### Phase 6 — Runnable Proof, Honest Blind Spots & Visual Explainer

Never claim "done" without showing runnable evidence:
1. Include the `--pr-summary` Markdown block (Risk tier, exact gate counts, incident-corpus score, commands run, `EPHYRA_REPLAY` reproducers).
2. **Explicitly state "What Automated Checks Could Still Miss"** (model bounds, mocked integrations, skipped liveness in finite traces) and the **Rollback / Feature-Flag Plan**.
3. **Optional Team Context Explainer:** For complex state machines, export `everystate -dump dot,actionlabels` and present a concise Mermaid `stateDiagram-v2` (or interactive artifact) explaining states, invariants, and caught bugs so reviewers grasp the design in 2 minutes.

---

## Non-Negotiable Rules

- **Never weaken a TLA+ invariant, Ephyra property, or generator predicate just to pass.**
- **Never edit product code to force a pass**; land a minimal failing reproducer test first.
- **Never skip the 4 gates** (broken `.cfg`, `ephyra check`, negative/incident trace mismatch, non-vacuous action coverage).
- **Never call the Rust `everystate` crate multiple times in one process.**
- **Never let fix-verify loops spiral past 3 cycles** — escalate and rethink the architecture.
- **Never file upstream issues automatically** unless explicitly asked.
