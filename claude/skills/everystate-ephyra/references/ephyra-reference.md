# Ephyra Reference (`datadog-labs/ephyra`)

Agentic property-based testing library and CLI for Rust (MSRV 1.88), designed for
explicit valid-by-construction generators, final-type shrinkers/mutators,
multi-oracle properties, in-process LLVM coverage hill-climbing, and causality analysis.

---

## 1. Setup & CLI (`ephyra-cli`)

```toml
[dev-dependencies]
ephyra = "0.0.1"
# For in-process LLVM coverage + fault localization:
# ephyra = { version = "0.0.1", features = ["coverage"] }

[profile.release]
debug-assertions = true
overflow-checks = true
```

```sh
cargo install ephyra-cli
```

| Command | Purpose |
|---|---|
| `ephyra guide` | Print the built-in generator/hook/metric guide |
| `ephyra check [NAME...] [--list] [--tests N] [--no-instrument] [--target-dir DIR] [-- CARGO_ARGS...]` | Verify every `#[ephyra::generator]` and `#[ephyra::test]` strategy over `N` inputs (default 10,000): validity, first 64 shrink candidates, shrink descent termination (<1000 steps, no cycles), 4 mutants, finite metrics. Exit `0` = all pass & nothing left, `1` = failed/build error, `2` = predicates still need generators |
| `ephyra test [--dir DIR] [--no-instrument] [--target-dir DIR] [--] [CARGO_TEST_ARGS...]` | Run suite with coverage instrumentation on by default; writes reports, traces, HTML coverage grids, targets, and regressions into `.ephyra/` |
| `ephyra visualize [--dir DIR] [--port PORT] [--cargo-args ARGS]` | Serve interactive coverage grid UI (`127.0.0.1:7878`) with one-click reruns and "Add to targets.jsonl" |

---

## 2. Generators: `Source`, `gens`, `GenExt`, `Arbitrary`

```rust
use ephyra::prelude::*;
use ephyra::{gens, check_generator, check_shrinker, check_mutator, Run, Trace};
```

### `Source` (Seeded — NEVER use external RNG inside generators)

```rust
g.int(0u32..=9)   g.int(..)        g.index(len)      g.bool()          g.bool_with(0.2)
g.pick(&[a, b])   g.weighted(&[(3, a), (1, b)])      g.f64()           g.f64_bits()
g.size()          g.draw(&other_gen)                 g.discard("why")
```

### Built-in Constructors (`ephyra::gens`)

| Constructor | Notes |
|---|---|
| `gens::int(range)` | `i8`..`i64`, `isize`, `u8`..`u64`, `usize` (no `i128`/`u128` — widen from `i64`/`u64`) |
| `gens::edges(range)` | Boundary values (`lo, hi, lo+1, hi-1, 0, 1, -1`); mix via `frequency` |
| `gens::bool()`, `gens::bool_with(p)` | Uniform or Bernoulli(`p`) |
| `gens::f64()`, `f32()`, `f64_bits()`, `f32_bits()`, `f64_range(a..=b)` | `f64()` is `[0, 1)` only; mix `constant(f64::NAN)` / `INFINITY` / `-0.0` explicitly |
| `gens::char()`, `ascii_char()`, `alphanumeric()` | `char()` = Unicode scalars biased toward ASCII |
| `gens::string()`, `string_len(chars, range)` | Explicit length overrides size scaling |
| `gens::vec(elem).len(range)` | Takes ONE element generator; explicit `.len(0..=N)` replaces default size scaling! |
| `gens::option(g)`, `gens::result(ok, err)` | Standard wrappers |
| `gens::constant(v)`, `gens::pick_from(vec![..])` | Constant or uniform pick |
| `gens::one_of(vec![g.boxed(), ..])`, `gens::frequency(vec![(w, g.boxed()), ..])` | **Drops shrinker & mutator** — prefer `#[derive(Arbitrary)]` enums or custom `Gen` |
| `gens::recursive(depth, leaf, \|inner\| ..)` | Bounded recursive generator |
| `gens::sized(\|size\| gen)` | Size-dependent (attach final-type `.with_shrink`/`.with_mutate` if needed) |
| `gens::dependent(outer, \|a\| inner)` | Returns `(A, B)`, preserves relational shrink/mutate (`A: Clone`) |

**Size Scaling Rule:** At iteration `i`, `size = floor(log2(i + 1))` capped at `max_size` (default `100`). Over 10,000 tests, `size <= 13`.
- Do **not** silently pin every vector to a tiny fixed `.len(1..=20)` unless the domain truly forbids longer sequences — use `gens::sized(|size| ...)` (e.g. `1..=(size * 2 + 4).min(64)`) so `len` responds cleanly to `size` while still reaching deep sequences!

### Combinators (`GenExt`) — Watch Hook Preservation!

| Combinator | Keeps Shrink & Mutate? | Guidance |
|---|---|---|
| `.map(f)` / `.and_then(f)` | **NO (drops hooks!)** | Attach `.with_shrink(...)` / `.with_mutate(...)` **after** the last `.map` |
| `.iso(forward, back)` | **Yes** | Only for true bijections (never fake inverses for sorting/deduping) |
| `.dependent(\|a\| gen_b)` | **Yes** (returns `(A, B)`) | Best for coupled inputs (schema + query, initial state + ops) |
| `.filter("why", pred)` | **Yes** | Discards after finite retries; prefer direct valid-by-construction |
| `.with_shrink(f)` | Adds candidates first | Visitor: `fn(&T, &mut dyn FnMut(T) -> ControlFlow<()>) -> ControlFlow<()>` (or `#[ephyra::shrinker]` on `fn(&T) -> Vec<T>`) |
| `.with_mutate(f)` | **Replaces** inner mutator | Always returns `T` (may return unchanged input or fresh draw) |
| `.collect::<C>()`, `.boxed()` | **Yes** | Collection conversion / type erasure into `BoxGen<T>` |

---

## 3. Shadow-Model (Precondition-Guided) Stateful Generators

Blind random `Vec<Op>` generators waste 50–70% of steps on disabled actions (silent no-ops), giving weak depth and noisy traces. Use a **Shadow-Model Generator**:

- Track a minimal abstract shadow state inside `Gen::generate(&self, g: &mut Source)` (e.g. `screen`, `in_flight`, `modal_open`, `dirty`).
- At each step:
  - **~80% of the time**, pick from currently **enabled** operations according to the shadow state (drives deep multi-step flows: checkout -> submit -> interrupt -> retry -> relaunch).
  - **~20% of the time**, inject **adversarial / out-of-state** operations (double-tap while submitting, deliver stale response, click disabled control, reload mid-save) to catch missing guards!
- Implement **final-type `shrink` and `mutate`** directly on `Vec<Op>` (drop suffixes, delete single ops, simplify op payloads, replace/insert/swap single ops) AND `impl Trace for ShadowOpGen` so `loops::causality` works seamlessly!

See [`../examples/core/ephyra_conform_harness.rs`](../examples/core/ephyra_conform_harness.rs) for a complete runnable Shadow-Model + `Trace` + `#[ephyra::generator]` implementation.

---

## 4. Properties, Signatures, Metrics & Loops

Return types: `()`, `bool`, `TestResult`, or `Result<_, E: Debug>`.
- Prefer `()` with distinct `assert!` / `assert_eq!` lines (each panic site anchors shrinking to the same bug).
- Return `TestResult` only when using `ephyra::assume!(cond)`.
- Only attach a predicate to `#[ephyra::generator(pred)]` when some values of `T` are invalid; otherwise use bare `#[ephyra::generator(metrics = ...)]` (a `-> true` predicate triggers an `ephyra check` warning).
- Keep `metrics` pure, panic-free, and strictly finite for empty/singleton values and `size == 0` (guard divisions and logs!).

Inside properties:
- `ephyra::signature("category:detail")` — bucket distinct bugs with `EPHYRA_FAILURES=N` or `failures = N`.
- `ephyra::target(score: f64)` — steer mutation toward higher scores (e.g., trace depth, queue length, concurrent tasks).
- `ephyra::cover(cond, "label")` — warns if hit rate < 5%.
- `ephyra::classify(cond, "label")` — record distribution label in report.
- `ephyra::observe("name", || val)` / `ephyra::measure("name", || expr)` — OpenPBTStats metrics (active when `EPHYRA_OBSERVATIONS` is set).

Shipped loops (`ephyra::loops`):
- `loops::fuzz(&mut run, &mut pool, fuel)` — coverage-guided search.
- `loops::target(&mut run, &mut pool, fuel)` — mutates highest `ephyra::target(score)` seeds.
- `loops::perf_fuzz(&mut run, &mut pool, fuel)` — climbs property execution time.
- `loops::localize(&mut run, fuel, patience)` — fault localization (`coverage` feature).
- `loops::causality(&mut run, branches, points)` — Antithesis-style causality over `ephyra::Trace`; pinpoints the exact step where failure probability jumps.

---

## 5. In-Process Coverage & Escalation Ladder

### Coverage Setup
1. Enable `features = ["coverage"]` on `ephyra`.
2. Add `.cargo/config.toml` (verify `echo "$RUSTFLAGS"` is unset — exported `RUSTFLAGS` silently overrides `[build] rustflags`!):
   ```toml
   [build]
   rustflags = ["-C", "instrument-coverage"]
   [env]
   LLVM_PROFILE_FILE = { value = "target/profraw/%m_%p.profraw", relative = true }
   ```
3. Run single-threaded: `RUST_TEST_THREADS=1`.
4. Filter to target crate: `EPHYRA_COVERAGE_FILTER=target_crate`.
5. Steer toward uncovered lines via `.ephyra/targets.jsonl` or `config.coverage.targets.push(CoverageTarget::new("src/foo.rs", 120..=140))`.

### Staged Escalation Ladder (Never Stop at a Trivial Green Run)
- **Round 1 (Baseline):** Core safety invariants + valid-by-construction shadow generator + `everystate conform`.
- **Round 2 (Coverage & Faults):** Inspect uncovered branches (`.ephyra/coverage/*.html`, `llvm-cov`, V8 `c8`, or `coverlet`); add `.ephyra/targets.jsonl` and fault ops (crash/kill/reload/offline/stale responses/permission denied).
- **Round 3 (Platform Matrix):** Multi-tab / multi-window / `AX5` / DPI / RTL / ASan+TSan / a11y / sanitizer sweeps.
- **Round 4 (Causality & New Oracles):** Run `loops::causality` on late failures; add differential or metamorphic oracles. **Pivot after 2 flat coverage rounds** rather than burning budget on the same generator.

---

## 6. Key Environment Variables & Health Warnings

| Variable | Effect |
|---|---|
| `EPHYRA_TESTS=N` | Passing tests required |
| `EPHYRA_SEED=N` | Deterministic seed |
| `EPHYRA_BUDGET_MS=N` | Time budget for random phase (ms) |
| `EPHYRA_MAX_SIZE=N` | Max size cap (default `100`) |
| `EPHYRA_REPLAY=seed:iteration` | Replay exact failing case first |
| `EPHYRA_FAILURES=N` | Collect up to `N` distinct failures |
| `EPHYRA_SHRINK=0` / `EPHYRA_REGRESSIONS=0` | Disable shrinking / regression file R/W |
| `EPHYRA_COVERAGE_FILTER=crate` | Crate/module filter for coverage & fault localization |
| `EPHYRA_COVERAGE_HTML=dir` / `EPHYRA_REPORT_JSON=path` | HTML coverage grids / JSONL reports |
| `EPHYRA_OBSERVATIONS=dir` | OpenPBTStats traces (viewable in Tyche) |
| `EPHYRA_CONFIG=path.json` | Load `Config` subset from JSON |

Act on `report.health`: `flaky` (hidden state/clock/threading), `shrink_budget` (raise `config.shrink.max_steps`), `shrinker_panicked`/`mutator_panicked` (run `ephyra check`), `coverage_plateau` (evolve generator), `cover` (<5% label hit).

---

## 7. Things That Do NOT Exist (Never Hallucinate!)

- **NO** `gens::vec_of`, `gens::vec_of_len`, `gens::tuple_vec`, `gens::bool_`.
- **NO** `i128` or `u128` in `gens::int` (draw `i64`/`u64` and widen).
- **NO** per-test timeout or crash isolation (`Config::timeout_ms` bounds the *whole* run; segfaults, `abort`, stack overflow, infinite loops, and OOM kill the runner — isolate unsafe/FFI/external SUTs in a child process with timeout!).
- **NO** public `Report::new` or built-in subprocess/file-seeder driver.
