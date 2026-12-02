# Project Verification Contract (`VERIFICATION.md`)

> Copy this file to your repository root (or `formal/VERIFICATION.md`) and customize it.
> Every `/everystate-ephyra*` run reads this file first (like `REVIEW.md` / `CLAUDE.md`)
> and updates it whenever a new failure class or incident is discovered.

---

## 1. What Counts as Catastrophic Failure (Never Ship)

List the 3–6 non-negotiable promises for this codebase (cite docs/specs where applicable):

1. **No double-charge / duplicate side effects:** Payment or billing mutations execute at most once per idempotency key across retries, double-taps, and app kills.
2. **No silent data loss or file corruption:** Unsaved edits, sync state, or open documents are never overwritten or truncated across crashes, reloads, or external file locks.
3. **No wedged UI or infinite spinners:** Active requests, gestures, and modal sheets always reach a clean terminal or dismissable state.
4. **No authz/tenant boundary violation:** Users never read or mutate another account's state across stale sessions, redirects, or multi-tab switches.

---

## 2. Risk-Tier Path Rules (`Quick` / `Standard` / `Deep`)

| Risk Tier | Paths / Change Types | Required Verification Depth |
|---|---|---|
| **Quick (Low)** | Docs, copy, CSS/layout tweaks, isolated pure helpers | Existing `run_verification_gate.py` regressions + `EPHYRA_REPLAY` + Tier 2 visual screenshot smoke check |
| **Standard (Medium)** | Ordinary UI flows, new API endpoints, reducer/ViewModel edits | Update touched `.tla` actions & Ephyra generators + 4 gates + Tier 1 & Tier 2 replay + `verification-auditor` review |
| **Deep (High)** | `**/billing/**`, `**/auth/**`, `**/sync/**`, `**/storage/**`, `**/updater/**`, `.github/workflows/**` | Full 6-phase loop + broken `.cfg` per guard + shadow-model Ephyra + coverage hill-climbing + security invariants + full Tier 2 matrix + mandatory `verification-auditor` + human approval |

---

## 3. Runnable Commands (Single Source of Truth)

```sh
# Unified 4-gate + incident-corpus check.
# <skill-dir>: the everystate-ephyra skill folder, e.g. ~/.claude/skills/everystate-ephyra
# (personal install) or the plugin's skills/everystate-ephyra folder.
python3 <skill-dir>/scripts/run_verification_gate.py \
  --spec formal/Spec.tla \
  --broken-cfg formal/Spec.tla=formal/SpecBroken.cfg \
  --traces-dir formal/Spec.tla=traces/valid \
  --incidents-dir formal/Spec.tla=traces/incidents \
  --fail-on-notes \
  --require-actions-from-spec formal/Spec.tla \
  --ephyra-dir tests/ephyra-harness \
  --run-ephyra-tests

# Tier 2 Real UI / Full-Stack E2E command:
# e.g. npx playwright test  |  xcodebuild test-without-building ...  |  dotnet test
```

---

## 4. Ignored Paths & Review Guardrails

- **Ignored paths:** `vendor/`, `generated/`, `dist/`, lockfiles, test fixture snapshots.
- **No nitpicking:** Focus exclusively on correctness, concurrency, persistence, accessibility blockers, and security invariants.
- **Convergence rule:** Max **3** fix-verify cycles before stopping to re-evaluate architecture; report whole bug classes with exact `file:line` references; tag unrelated legacy defects as `Pre-existing`.

---

## 5. Incident Log & Recurring Pitfalls (Permanent Eval Memory)

Every confirmed incident or revert gets a permanent failing trace under `traces/incidents/` (verified by `--incidents-dir`) and a one-line entry here:

- `inc_001_example.jsonl` — *(Example)* Retry after dropped response caused double execution when idempotency key wasn't persisted before replying.
- *(Add recurring pitfalls here, e.g., "Never pass `-hidden 1` on `Checkout.tla` — log `scenePhase` explicitly instead.")*
