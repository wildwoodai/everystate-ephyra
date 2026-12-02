# Full-Stack E2E, Visual Proof, Security Invariants & Explainers

Bridges formal state-machine verification (`everystate` + `Ephyra`) with practical
**End-to-End (E2E) testing**, **visual design proof**, **dedicated security invariants**,
and **team-readable state-machine explainers**. `<skill-dir>` below is the core `everystate-ephyra`
skill folder (the "Base directory" shown when the skill loads).

---

## 1. Where Tier 2 Ends and Tier 2.5 Full-Stack & Visual E2E Begins

Our standard Two-Tier architecture catches logic/concurrency bugs at thousands of traces/min
(Tier 1) and real UI/OS binding bugs against deterministic stubs (Tier 2). For **`Standard`**
and **`Deep`** changes, close the remaining E2E gaps with **Tier 2.5**:

### A. Full-Stack E2E via `fault_proxy.py --upstream`
Instead of stubbing every API response, run your real local backend + real test database
and place `fault_proxy.py` transparently in front of it:

```sh
python3 <skill-dir>/scripts/fault_proxy.py \
  --port 18080 \
  --upstream http://127.0.0.1:3000
```

- Ordinary requests (auth, reads, setup, DB writes) flow straight through to your **real
  backend and real database**.
- Only the specific racy endpoints you register via `POST /__fault/hold` (e.g., `/api/pay`
  or `/api/cart`) are deterministically held/reordered/failed!
- After the canonical replay script completes, assert **all three layers agree**:
  1. Real UI state (DOM / `XCUITest` / `FlaUI`),
  2. `everystate conform` trace conformance, and
  3. Real backend database state (e.g., `SELECT COUNT(*) FROM charges WHERE order_id = ?` == `1`).

### B. Visual & Design-Diff E2E Proof
Automated DOM/accessibility assertions can pass while a layout is broken, clipped, or
visually overlapping. Every Tier 2 runner should capture screenshots at **key milestone states**
and **on any failure**:
- **Web (Playwright):** `await page.screenshot({ path: ... , fullPage: true })` (plus mobile viewport).
- **iOS / macOS (`XCUITest`):** `XCTAttachment(screenshot: XCUIScreen.main.screenshot())` (and window screenshot on macOS).
- **Windows (`FlaUI`):** `Capture.Element(win).ToFile(...)`.

Inspect captured screenshots directly (the Read tool displays PNGs) against design
guidelines, Dynamic Type `AX5`, or 150–200% Windows DPI scaling before declaring done.

### C. Release-Build / Packaging Smoke E2E
Because `ConformObserver` is gated behind `#if DEBUG` / dev flags, run one final
uninstrumented smoke check on the production build (prod web bundle, release `.app`/DMG,
release `.ipa`/Simulator build, or MSIX/release `.exe`) to verify clean startup, zero missing
assets, and core happy-path completion.

---

## 2. Dedicated Security Invariant Layer (Blocking in `Deep` Mode)

Treat security as a separate blocking layer alongside functional safety — especially on
changes touching **auth, billing, sync, IPC, file I/O, installers, or CI workflows**:

| Surface | TLA+ Security Invariant (`everystate`) | Ephyra Security Oracle |
|---|---|---|
| **Auth & Sessions** | `AuthenticatedAction => sessionValid /\ ~revoked`; no stale-session bypass across token refresh or redirect | Differential authz test (user A token vs user B resource); replay old/revoked tokens; Web cookie check (`SameSite`, `HttpOnly`, `Secure`) |
| **Multi-Tenant / Multi-Tab** | `tenantView[u] \subseteq ownedData[u]` (zero cross-account state leak across logout/login or `BroadcastChannel`) | Sequence generator interleaving `Login(A) -> Action -> Logout -> Login(B)` asserting zero leaked cache/storage |
| **Desktop / CLI File Paths & IPC** | `WriteTarget \in AllowedRoot` (no write outside sandbox/document root across external symlink swap) | Boundary generator emitting `../`, symlinks, null bytes, Windows `MAX_PATH`, `CON`/`NUL`/`PRN`, trailing dots, UNC `\\host\share`, malformed IPC/pasteboard payloads |
| **Idempotency & Billing** | `ChargedAtMostOnce` even across client kill, retry storm, or tampered client replay | Fuzz duplicate/reordered webhook & client retry payloads; verify server enforces authorization & amount invariants independently of client UI |

---

## 3. Incident-Driven Permanent Evals (`--incidents-dir`)

Every confirmed production bug, customer-facing incident, or PR revert must become a
permanent regression eval so your verification suite improves monotonically over time:

1. Capture the minimal violating execution sequence as a JSONL file under `traces/incidents/`
   (e.g., `traces/incidents/inc_042_double_charge_on_kill.jsonl`) and record a one-line note
   in `VERIFICATION.md`.
2. Add the matching shrunk input to `.ephyra/regressions/` (or a plain unit/UI regression test).
3. Pass `--incidents-dir formal/Spec.tla=traces/incidents` to `run_verification_gate.py` in CI.
   Every file in `traces/incidents/` **must fail `everystate conform`** (exit `20/12/13`). If a
   future spec or observer refactor accidentally makes an old incident trace pass, CI blocks immediately!

---

## 4. On-Demand Visual State-Machine Explainers (Team Context)

When agents write and verify complex state machines, human reviewers should not have to read
1,000 lines of diff to understand how the module works. After a `Standard` or `Deep` run on a
non-trivial state machine:

1. Export the verified state graph from `everystate`:
   ```sh
   everystate -dump dot,actionlabels .ephyra/state_graph.dot formal/Spec.tla
   ```
2. Distill the core states, guarded transitions, verified invariants, and any caught
   counterexample into a concise **Mermaid `stateDiagram-v2`** (or a shareable page, if the session can publish one) alongside the PR verification summary (`--pr-summary`), explicitly
   stating **what automated checks prove** and **what they could still miss**.
