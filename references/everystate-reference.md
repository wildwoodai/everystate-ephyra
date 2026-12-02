# everystate Reference (`mattzcarey/everystate`)

Fast, Java-free TLA+ model checker written in Rust with TLC-compatible CLI, exit codes,
PlusCal translator (`pcal`), random simulation, JSONL trace conformance (`conform`),
and isolated WebAssembly API.

---

## 1. Installation

```sh
brew install mattzcarey/tap/everystate   # macOS Homebrew
npm install -g everystate                # Prebuilt binary (macOS, Linux, Windows) + WASM API
cargo install everystate                 # Build from source (Rust)
npx everystate Spec.tla                  # Zero-install via npx
```

Optional SQLite disk state store (for very large states with low sharing):
```sh
cargo build --release --features sqlite
everystate -store sqlite:states.db Spec.tla
```
*(Prebuilt npm/Homebrew binaries omit `--features sqlite`; fingerprint set stays in RAM at ~40–65 bytes/distinct state.)*

---

## 2. Model Checking CLI & PlusCal

```sh
everystate [options] SPEC[.tla]
```

| Flag | Purpose |
|---|---|
| `-config FILE` | Configuration file (default: `<SPEC>.cfg`) |
| `-deadlock` | Disable deadlock checking (or set `CHECK_DEADLOCK FALSE` in `.cfg`) |
| `-workers N\|auto` | Multi-threaded BFS (`auto` = one per core); identical counts & shortest counterexample as 1 worker |
| `-json` | Print one structured JSON object to stdout (ideal for scripts/agents) |
| `-tool` | TLC `@!@!@STARTMSG...@!@!@` machine-readable framing |
| `-dump [dot[,actionlabels]] FILE` | Export reachable state graph |
| `-lncheck default\|final\|off` | When temporal/liveness properties are checked (`final` checks once on complete graph) |
| `-simulate [num=N][,file=PREFIX]` | Random simulation when exhaustive check is infeasible (default `num=1000` with `-json`) |
| `-depth N` | Max behavior length in `-simulate` (default `100`) |
| `-seed N`, `-aril N` | Reproducible seed for `-simulate` |
| `-cdot` | Enable action composition (`\cdot`) |
| `-store sqlite:FILE` | Store states in SQLite (1 worker; requires `--features sqlite`) |

### When to Use PlusCal (`everystate pcal`) vs. Raw TLA+

- **Use Raw TLA+** for event-driven reactive state machines (UI gesture states, multi-tab events, protocol actors where any enabled event can fire at any moment).
- **Use PlusCal** (`everystate pcal`) for **procedural multi-`await` flows** (Swift `async/await` methods, JS `fetch`/`AbortController` pipelines, C# `DispatcherQueue` workflows, token-refresh locks). Place a PlusCal label at every `await`, lock release, or yield point — `everystate pcal` generates the `pc` program counter automatically!

```sh
everystate pcal Spec.tla           # Translate PlusCal algorithm in-place (byte-identical to pcal.trans 1.12)
everystate pcal --check Spec.tla   # Verify algorithm & translation checksums match (enforce in CI / gate!)
```
Supports `-wf`, `-sf`, `-wfNext`, `-nof`, `-termination`, `-label`, `-labelRoot`, `-lineWidth`, and `PlusCal options (...)`. (`-spec` / `-myspec` not supported.)

---

## 3. State-Space Hygiene & Anti-Explosion Playbook

The #1 agent TLA+ failure mode is state-space explosion. Follow these rules from line 1:

1. **Target `< 100k` distinct states / `< 5s`** during iterative modeling. If distinct states exceed `500k`, stop and abstract rather than waiting!
2. **Never model unbounded data:**
   - Replace wall-clock timestamps and UUIDs with bounded monotonic epochs (`epoch \in 0..2`) or small model-value sets (`{r1, r2}`).
   - Replace arbitrary strings/payloads with tiny domains (`{"v1", "v2"}`, `"empty" | "dirty" | "saved"`).
   - Bound retry/tap/edit counters (`MaxOps = 3`); almost all concurrency/re-entrancy design bugs appear at `2–3` actors/operations.
3. **Separate Safety `.cfg` from Liveness `.cfg` when using `SYMMETRY`:**
   - `SYMMETRY Perms` (where `Perms == Permutations(Workers)`) cuts state spaces factorially, **but is only sound for safety invariants, NOT liveness properties**.
   - Keep `SpecSafety.cfg` (with `SYMMETRY` + `CONSTRAINT`) and `SpecLiveness.cfg` (smaller bounds, `WF`/`SF` fairness, no `SYMMETRY`).
4. **Use `CONSTRAINT` for model checking, `-noconstraints` for `conform`:**
   - When real execution traces from Ephyra exceed small model-checking bounds (e.g. `MaxOps = 3` in `.cfg` vs 15-step Ephyra trace), pass `-noconstraints` to `everystate conform` (or provide a separate `SpecConform.cfg` with larger `CONSTANTS`).
5. **Always write at least one broken mutation `.cfg`** (`SpecBroken.cfg`) that flips a guard or assumption and verify `everystate` catches it (`exit 10/11/12/13`).

---

## 4. Exit Codes (Model Checking & Conformance)

| Exit | Mode | Meaning |
|---:|---|---|
| `0` | Both | Success: all reachable states checked (no errors) / trace conforms |
| `10` | Both | `ASSUME` (or postcondition) violated |
| `11` | Check | Deadlock found (state with no enabled `Next` step) |
| `12` | Both | `INVARIANT` violated (in `conform`: recorded run is allowed by spec but violates `.cfg` invariant -> **model bug**) |
| `13` | Both | Liveness / action `PROPERTY` (`[][A]_v` or initial predicate) violated |
| `20` | `conform` | Trace **does not conform** to the spec (first unmatched line reported) -> **code/spec divergence** |
| `21` | `conform` | Trace file unreadable, empty, no observations, unknown variable, or malformed JSON |
| `22` | `conform` | Too many consistent candidate states (`-limit N` exceeded; no verdict) |
| `75` | Check | Incomplete / runtime evaluation error with call stack |
| `150` | Both | TLA+ parse or semantic error |
| `151` | Both | `.cfg` configuration error |
| `255` | Both | Evaluation error |

---

## 5. Trace Conformance (`everystate conform`) & Silent-Pass Hazards

```sh
everystate conform [options] -trace TRACE.jsonl SPEC[.tla]
```

| Flag | Default | Purpose |
|---|---|---|
| `-trace FILE` | required | JSON Lines file (one observation object per line) or one JSON array |
| `-config FILE` | `<SPEC>.cfg` | Configuration file |
| `-hidden N` | `0` | Allow up to `N` unlogged spec steps before each observation |
| `-stutter` | off | Allow an observation without `action` to match an unchanged state |
| `-behavior` | off | Print one full-state spec behavior matching the trace |
| `-limit N` | `100000` | Stop with exit `22` if > `N` spec states remain consistent simultaneously |
| `-noconstraints` | off | Ignore `CONSTRAINT` and `ACTION_CONSTRAINT` bounds from `.cfg` |
| `-json` | off | Single structured JSON result object |

### JSONL Observation Format & Value Matching

Extra metadata keys (`ts`, `msg`, `reqId`, `tabId`) are ignored. Lines with neither `action` nor `state` are ignored.

```jsonl
{"state": {"sent": 0, "charges": 0, "confirmed": false}}
{"ts": 1700000001, "action": "Send", "state": {"sent": 1}}
{"ts": 1700000002, "action": "Lease", "params": ["w1"], "state": {"holder": "w1"}}
{"ts": 1700000003, "action": "Lease", "params": {"w": "w2"}, "state": {"owners": {"w2": true, "...": 0}}}
```

| JSON Value | Matches TLA+ Value |
|---|---|
| `true`, `false` | `BOOLEAN` |
| `3`, `-1` (64-bit int) | `Int` |
| `"abc"` | String `"abc"` **or** model value `abc` |
| `[1, 2]` | Sequence `<<1, 2>>` (ordered) **or** Set `{1, 2}` (unordered, unique) |
| `[]` | Empty sequence `<<>>` **or** empty set `{}` |
| `{"a": 1}` | Record `[a \|-> 1]` **or** Function (string, model-value, or stringified integer keys `{"1": "x"}`) |
| `{"a": 1, "...": 0}` | **Partial match**: Record/Function containing at least `a \|-> 1` |
| `{}` | Empty function (`<<>>` in TLA+) |
| `null`, `1.5` (float) | **Matches nothing — NEVER emit `null` or floats for TLA+ variables!** Use sentinel strings (`"NONE"`) and scaled integers (`scalePct: 150`). |

### Critical Silent-Pass Hazards (Enforced by `run_verification_gate.py`)

`everystate conform` catches empty traces and misspelled variables (`exit 21`), **but still exits `0`** in three subtle failure modes:
1. **Vacuous 1-line trace:** Only `Init` was logged because UI/action callbacks didn't fire (`matched == 1`). **Fix:** Enforce `--min-observations N`.
2. **Omitted safety variables:** If you omit `"charges"` from `"state"`, a real double-charge bug goes unchecked. **Fix:** Always pass a **negative trace (`--expect-mismatch`)** proving `conform` rejects a broken trace, AND always log all safety-critical variables at commit points!
3. **Partial-observability ambiguity (`notes`):** If omitted variables or `-hidden` allow *some* valid behaviors and *some* invariant-violating behaviors, `conform` exits `0` and appends a `notes` entry. **Fix:** Pass `--fail-on-notes` to `run_verification_gate.py`.
4. **Finite-trace limitation:** Temporal liveness formulas (`<>`, `~>`, `WF`, `SF`) are skipped by `conform` (only checked during model checking).

---

## 6. One-Check-Per-Process Rule & WASM Worker

**CRITICAL:** The native Rust `everystate` crate retains parsed ASTs and a global string interner (which affects `CHOOSE` ordering). **Never** call the Rust `everystate` crate repeatedly inside one Ephyra process.

Instead, use:
- Native `everystate conform -json` subprocesses (simple, ~5–20 ms/call), **OR**
- The bundled persistent Bun/Node WASM worker [`../scripts/conform_worker.mjs`](../scripts/conform_worker.mjs) (~2 ms/call in Bun, ~10 ms/call in Node, fresh isolated WASM instance per call, constant ~71–85 MB RSS).

---

## 7. Quick `.cfg` Template & Gotchas

```tla
SPECIFICATION Spec          \* or INIT Init + NEXT Next
CONSTANTS
  MaxRetries = 3
  Workers = {w1, w2}        \* model values
INVARIANTS
  TypeOK
  SafetyInvariant
PROPERTY
  LivenessProperty          \* requires WF/SF in Spec (do NOT combine with SYMMETRY!)
CHECK_DEADLOCK FALSE        \* only when halting is expected
```

- **Operator Precedence (TLC 2026 spec):** Always parenthesize `(UNION S) \cup T`, `(SUBSET S)`, and `(DOMAIN f)` in compound expressions.
- **Avoid nested `\E` in `Next`:** Write `\E a \in A, b \in B : Action(a, b)` (single `\E`) rather than `\E a \in A : \E b \in B : Action(a, b)` so counterexample traces preserve `"action": "Action"` instead of falling back to `"Next"`.
- **Parallel Search (`-workers`):** Operators with order-dependent side effects (`Print`, `TLCSet`/`TLCGet`, `RandomElement`, `IOUtils`) fall back to sequential search. Liveness, `-simulate`, and `conform` always run single-threaded.
- **Not Supported:** TLAPS proofs (parsed and skipped), Java module overrides, disk-based fingerprint sets, `-continue`/`-difftrace`/`-recover`.
