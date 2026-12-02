---
name: everystate-ephyra
argument-hint: "[what to check, e.g. retries in the payment service]"
description: Use when asked to find real bugs, model-check a design, prove an invariant, property-test, fuzz, or verify a change before shipping; when steps could interleave badly (races, lost updates, double charges, retries, timeouts, locks, leases, queues, crash recovery, state machines, distributed protocols); when a parser, encoder, data structure, query engine, CLI or API needs generated inputs, round-trip checks, a reference model or metamorphic oracles; or when recorded runs must be checked against a TLA+ spec with `everystate conform`. Covers everystate (TLA+ model checker, no Java) and Ephyra (Datadog's Rust property-based testing library). Routes web, iOS, macOS and Windows apps to their own skills.
---

# everystate + Ephyra: risk-scaled verification (core)

Two tools, two different questions. Pick by the question, not by habit.

| Question | Tool | What it checks |
|---|---|---|
| Can these steps happen in an order that breaks a promise? | **everystate** (TLA+ model checker, TLC-compatible) | Every reachable state of a small model of the *design* |
| Does the real code do the wrong thing on some input or op sequence? | **Ephyra** (Rust property-based testing, coverage-guided) | The *code itself*, on generated inputs, with shrinking and exact replay |
| Does the running code follow the verified design? | **`everystate conform`** | A JSONL trace logged by the real code, step by step against the spec |

**Started with `/everystate-ephyra`: use both tools on the target** (`$ARGUMENTS`). Leave one out only when it truly can't apply (no ordering in a pure parser, no code yet for a design) and say why in the report.

**UI apps: load the platform skill instead of (or as well as) this one.**

| App | Skill |
|---|---|
| Web app, SPA, PWA (React, Next.js, Vue, Svelte) | `everystate-ephyra-web` |
| iOS / iPadOS touch app (SwiftUI, UIKit, `WKWebView` hybrid) | `everystate-ephyra-ios` |
| macOS desktop app (AppKit, SwiftUI, Catalyst, Electron/Tauri on Mac) | `everystate-ephyra-macos` |
| Windows desktop app (WinUI 3, WPF, WinForms, Win32, Electron/Tauri on Windows) | `everystate-ephyra-windows` |

## Where things are

Everything shared lives in this skill's folder, `${CLAUDE_SKILL_DIR}` (the platform skills use it too). Read the reference for a phase before doing that phase; this file is the summary.

| Need | File |
|---|---|
| everystate CLI, exit codes, `.cfg`, `conform`, state-space hygiene | [references/everystate-reference.md](references/everystate-reference.md) |
| Ephyra generators, shrinkers, loops, coverage, env vars | [references/ephyra-reference.md](references/ephyra-reference.md) |
| **Ephyra API names (authoritative: names not listed there don't exist)** | [references/upstream/ephyra-API.md](references/upstream/ephyra-API.md), plus `ephyra-STARTUP.md`, `ephyra-GUIDE.md`, `ephyra-LIBRARY.md` and `everystate-REFERENCE.md` beside it (unchanged upstream copies, see [references/upstream/SOURCE.md](references/upstream/SOURCE.md)) |
| The 4 gates, 4 bridges, replay schema, fault proxy, harness layout | [references/integration-patterns.md](references/integration-patterns.md) |
| Full-stack and visual E2E, security layer, incident evals, explainers | [references/e2e-and-security-testing.md](references/e2e-and-security-testing.md) |
| Repo contract to copy into a project | [templates/VERIFICATION.md](templates/VERIFICATION.md) |
| Worked example: retry that double-charges, conform harness | [examples/core/](examples/core/) (`SpecOracle.tla`, `SpecOracleBroken.cfg`, `ephyra_conform_harness.rs`, `conform_observer.rs`, traces, incident corpus) |
| Scripts (Python 3 stdlib, Node) | [scripts/](scripts/): `check_env.py`, `run_verification_gate.py`, `trace_to_seed.py`, `conform_worker.mjs`, `fault_proxy.py` |

Run scripts by absolute path, e.g. `python3 "${CLAUDE_SKILL_DIR}/scripts/check_env.py"`. Write project files (specs, traces, harness crates) into the project, never into this skill folder.

## Step 0: preflight, contract, risk tier

1. `python3 "${CLAUDE_SKILL_DIR}/scripts/check_env.py" --platform core`. Rust often lives in `~/.cargo/bin` without being on `PATH`: check there before calling it missing. If Rust is absent, tell the user and ask before installing it; carry on with the everystate side meanwhile, and say in the report which Ephyra tests were written but not run.
2. Read the project's `VERIFICATION.md` if it has one. On a long-lived project without one, offer to create it from [templates/VERIFICATION.md](templates/VERIFICATION.md).
3. Pick the tier from the **change**, not the author, and tell the user which one and why:

| Tier | When | Scope |
|---|---|---|
| **Quick** | Docs, copy, isolated pure helpers | Existing gate regressions, `EPHYRA_REPLAY`, `--incidents-dir`. No new specs |
| **Standard** | Ordinary features, APIs, state/reducer changes | Update touched `.tla` actions and Ephyra generators, all 4 gates, `--incidents-dir`, auditor pass recommended |
| **Deep** | Billing, auth, sync, storage/locks, concurrency, updaters, CI/security | All 6 phases, a broken `.cfg` per guard, shadow-model Ephyra, coverage climbing, security layer, **mandatory auditor pass**, `--pr-summary` |

Versions this was tested with: everystate 0.4.6 (`brew install mattzcarey/tap/everystate`, `npm i -g everystate`, or `npx everystate@0.4.6`), ephyra / ephyra-cli 0.0.1 (`ephyra = "0.0.1"` in `[dev-dependencies]`, `cargo install ephyra-cli`), Rust 1.88+. Before moving to a newer version, check the package's repository field still points at `mattzcarey/everystate` or `datadog-labs/ephyra`.

Ephyra is Rust only. For any other language, write a separate Rust crate (`tests/ephyra-harness/`) that drives the code over a persistent stdio JSONL worker, a subprocess with a timeout, or a localhost connection. Ask before changing the project's own manifests or lock files. In that crate:

```toml
[workspace]          # Cargo reads [profile.*] only from the workspace root
[profile.release]
debug-assertions = true
overflow-checks = true
```

## The six phases

### 1. Promise inventory

Read docs, types, existing tests, `VERIFICATION.md` and fixtures. On a large repo, dispatch an **Explore** agent (Agent tool) to map state transitions, `await`/callback split points and persistence boundaries while you start the spec. Write down the 3 to 6 promises that matter, each with its source (a doc sentence, a type, a standard, or a universal rule: no crash, no hang, no lost or duplicated data), and show the user before building. Sort them:

- protocol, concurrency, state machine: everystate + `conform`;
- data, algorithm, boundary: Ephyra oracles (crash, round trip, differential, metamorphic);
- security (Deep): a separate blocking pass, see [references/e2e-and-security-testing.md](references/e2e-and-security-testing.md).

### 2. Model-check the design (everystate)

- Raw TLA+ for event machines; PlusCal (`everystate pcal`, then `everystate pcal --check`) for procedural multi-`await` flows.
- Model interleavable steps, not code: split every non-atomic read-modify-write and every `await` into separate actions, and put each action's `file:line` in a header comment. Use one `\E a \in A, b \in B :` per action so counterexamples keep action names.
- Stay small: under ~100k distinct states and ~5 s. Bound with constants (2 to 3 workers, 3 retries), abstract IDs and timestamps to tiny sets. Keep `SYMMETRY` out of any `.cfg` that checks liveness.
- **Gate 1:** `everystate -workers auto -json Spec.tla` exits 0 **and** `SpecBroken.cfg` (a guard dropped, an atomic step split) fails with 10/11/12/13. If the model of the current code already fails, that is the finding.
- Turn each counterexample into a replay script and seed: `python3 "${CLAUDE_SKILL_DIR}/scripts/trace_to_seed.py" ce.json --spec-name Spec --out-json replay.json --rust-enum Op`.

### 3. Generators and oracles (Ephyra)

- Shadow-model generators: about 80% currently enabled operations, 20% adversarial out-of-state ones, length scaling with `g.size()`.
- Real final-type shrinkers and mutators, pure finite `metrics`, `impl Trace` for causality. Check every name against [references/upstream/ephyra-API.md](references/upstream/ephyra-API.md).
- **Gate 2:** `ephyra check --list` and `ephyra check` exit 0 (needed when the suite has `#[ephyra::generator]` functions or `assume!`).
- Confirm each property fails on an injected bug before trusting a pass.

### 4. Close the loop

Details in [references/integration-patterns.md](references/integration-patterns.md).

1. **Ephyra -> JSONL -> `everystate conform`.** Log every invariant variable at commit points; never `null` or floats. Use the CLI or the persistent [scripts/conform_worker.mjs](scripts/conform_worker.mjs). Never call the Rust `everystate` crate repeatedly in one process. Exit 20 -> `ephyra::signature("conform-mismatch:<action>")`; 12/13 -> model bug; 21/22 -> harness bug.
2. **everystate -> Ephyra.** Invest `trace_to_seed.py` sequences into a `SeedPool` so `loops::fuzz` searches around the bug.
3. **Coverage and causality -> everystate.** Uncovered error/cancel/recovery branches are usually missing from both the generator and the spec. Late failures -> `loops::causality` -> a new invariant at the poisoning step.
4. **Escalate:** core safety -> coverage + faults -> platform matrix -> causality + new oracles. Pivot after two flat coverage rounds. Use `EPHYRA_FAILURES=10` for multi-bug runs, and run long campaigns with Bash `run_in_background` rather than polling.

### 5. Independent audit, convergence, unified gate

1. **Fresh-context audit** (mandatory in Deep, recommended in Standard). Dispatch the bundled auditor with the Agent tool: `subagent_type` is `everystate-ephyra:verification-auditor` when this is installed as a plugin, `verification-auditor` when installed as personal skills. If neither appears among the available agent types, use `general-purpose` and paste the auditor file's instructions (`agents/verification-auditor.md` in the plugin, or `~/.claude/agents/verification-auditor.md`) as its brief. Give it the files: specs, `.cfg`s, observers, harness, the diff range, `VERIFICATION.md`. Do not give it your conclusions. Triage what it returns against the code before acting.
2. **Convergence:** at most **3** fix-and-reverify cycles, then stop and rethink the design with the user. Fix whole bug classes per cycle. Keep `PR-introduced` and `Pre-existing` findings apart, and diff-scope re-checks after round 1.
3. **Incidents:** save every confirmed bug's minimal violating trace under `traces/incidents/` (it must keep failing `conform`) and add one line to `VERIFICATION.md`.
4. **Gate run:**

   ```sh
   python3 "${CLAUDE_SKILL_DIR}/scripts/run_verification_gate.py" \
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

### 6. Proof, blind spots, explainer

Never call it done without runnable evidence. The report contains:

1. The `--pr-summary` block: tier, gate counts, incident score, commands, `EPHYRA_REPLAY=seed:iteration` and `everystate -config X.cfg Spec.tla` repro lines.
2. **What automated checks could still miss** (model bounds, mocked integrations, liveness skipped on finite traces) and the rollback or feature-flag plan.
3. For a non-trivial state machine, a short Mermaid `stateDiagram-v2` built from `everystate -dump dot,actionlabels graph.dot Spec.tla`: states, guarded transitions, invariants, and any caught counterexample.

## Triage every failure against the code

| Verdict | Signs | Action |
|---|---|---|
| Real bug | Valid input, result contradicts something you can quote | Keep the reproducer, report it, archive it as an incident |
| Test or model bug | The model allows a step the code can't take, or the generator or oracle is wrong | Fix the test or model, rerun |
| Intended | Docs or an existing test say it is expected | Exclude narrowly, with a comment |
| Environment | Version, platform, locale, clock, missing tool | Note it, don't report it |

A new oracle failing on more than ~1% of inputs is usually the oracle's fault: reread the docs before blaming the code.

## Rules

- Never weaken an invariant, property, generator predicate or model to get a pass.
- Never edit or delete existing tests, and don't change product code unless asked. A counterexample against the current code is a finding: land a failing reproducer first.
- Never skip the 4 gates: broken `.cfg`, `ephyra check`, a negative or incident trace that `conform` rejects, non-vacuous action coverage.
- Never call the Rust `everystate` crate more than once per process.
- Never go past 3 fix cycles without stopping to rethink with the user.
- Never file issues upstream unless the user asks.

## Common mistakes

| Mistake | Fix |
|---|---|
| A read and a write modelled as one step when the code doesn't lock them | Two actions; that's where lost updates hide |
| No failures in the model | Model lost messages, timeouts, crashes, retries, kills explicitly |
| `conform` passes but proves nothing | Log every invariant variable; keep a negative trace; `--min-observations`, `--fail-on-notes` |
| Ephyra `.map()` / `.and_then()` after `.with_shrink()` | They drop the shrinker: attach `.with_shrink()` after the last `.map()` |
| Short inputs only | Sizes grow as log2 of the iteration; use `.len(0..=N)`, `string_len` or `gens::sized` |
| Filtering random input down to valid input | Build valid inputs from the grammar or types |
| Coverage in a separate test crate | `EPHYRA_COVERAGE_FILTER=<crate under test>`, `RUST_TEST_THREADS=1`, and check an exported `RUSTFLAGS` isn't replacing `-C instrument-coverage` |
| Stopping after a clean run | Evolve the generator toward unreached code or add an oracle |
