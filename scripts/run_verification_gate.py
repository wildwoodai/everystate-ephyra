#!/usr/bin/env python3
r"""Unified 4-Gate Verification Runner for everystate + Ephyra.

Gates enforced:
  1. everystate model checks (valid specs -> exit 0) + optional PlusCal checksum check (`--pcal-check`)
  2. everystate "See it fail" mutation checks (broken .cfg -> exit 10/11/12/13)
  3. everystate conform trace checks:
     - Valid traces -> exit 0, optional `--min-observations N`, optional `--fail-on-notes`
     - Negative traces (`--expect-mismatch`, "See conform fail" gate) -> exit 20/12/13
     - Action coverage gate (`--require-action ACTION` or `--require-actions-from-spec SPEC`)
  4. Ephyra generator verification (`ephyra check` -> exit 0) and optional test run (`--run-ephyra-tests`)

Cross-platform (macOS, Linux, Windows). Zero external dependencies (Python 3 stdlib only).
Uses `SPEC=PATH` (or `SPEC::PATH`) for explicit spec pairing so Windows `C:\...` drive paths never break!

Example:
  python3 run_verification_gate.py \
    --spec formal/SpecOracle.tla \
    --broken-cfg formal/SpecOracleBroken.cfg \
    --trace traces/valid.jsonl \
    --expect-mismatch traces/broken.jsonl \
    --min-observations 3 \
    --fail-on-notes \
    --ephyra-dir tests/ephyra-harness \
    --run-ephyra-tests \
    --json-out .ephyra/gate-summary.json
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any


def ensure_common_tool_paths() -> None:
    """Include common Rust/Homebrew/Bun tool paths for non-interactive shells."""
    home = Path.home()
    extra = [str(home / ".cargo" / "bin"), str(home / ".bun" / "bin")]
    if platform.system() == "Darwin":
        extra.extend(["/opt/homebrew/bin", "/usr/local/bin"])
    elif platform.system() == "Linux":
        extra.extend(["/usr/local/bin", str(home / ".local" / "bin")])
    current = os.environ.get("PATH", "").split(os.pathsep) if os.environ.get("PATH") else []
    merged = [p for p in extra if p and os.path.isdir(p) and p not in current] + current
    os.environ["PATH"] = os.pathsep.join(merged)


def resolve_everystate_cmd(override: str | None) -> list[str]:
    if override:
        return shlex.split(override, posix=(platform.system() != "Windows"))
    if shutil.which("everystate"):
        return ["everystate"]
    if shutil.which("npx"):
        return ["npx", "--yes", "everystate"]
    raise RuntimeError(
        "Neither `everystate` nor `npx` found on PATH. "
        "Install everystate: brew install mattzcarey/tap/everystate | npm i -g everystate | cargo install everystate"
    )


def run_cmd(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> tuple[int, str, str, float]:
    t0 = time.monotonic()
    proc = subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        env=env,
        capture_output=True,
        text=True,
    )
    elapsed = time.monotonic() - t0
    return proc.returncode, proc.stdout, proc.stderr, elapsed


def parse_last_json(stdout: str) -> dict[str, Any] | None:
    for line in reversed(stdout.strip().splitlines()):
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                return json.loads(line)
            except json.JSONDecodeError:
                return None
    return None


def tail_output(stdout: str, stderr: str, max_lines: int = 25) -> str:
    combined = "\n".join(part.strip() for part in (stdout, stderr) if part and part.strip())
    if not combined:
        return ""
    lines = combined.splitlines()
    if len(lines) <= max_lines:
        return combined
    return "... (truncated) ...\n" + "\n".join(lines[-max_lines:])


def split_spec_pair(raw: str, default_spec: str | None) -> tuple[str, str]:
    """Split SPEC=TARGET or SPEC::TARGET safely (never splits Windows drive letters like C:\\foo)."""
    for sep in ("::", "="):
        if sep in raw:
            spec, target = raw.split(sep, 1)
            return spec.strip(), target.strip()
    # Backwards-compatible fallback for POSIX `SPEC.tla:TARGET` (ignore drive letter index 1 like `C:\...`)
    if ":" in raw and not Path(raw).exists():
        colon_idx = raw.find(":")
        if colon_idx > 1:
            return raw[:colon_idx].strip(), raw[colon_idx + 1 :].strip()
    if default_spec is None:
        raise ValueError(
            f"Ambiguous spec for `{raw}` because {('multiple' if default_spec is None else 'no')} --spec flags were passed. "
            f"Use `SPEC.tla={raw}` or `SPEC.tla::{raw}`."
        )
    return default_spec, raw


def collect_trace_actions(trace_path: Path) -> set[str]:
    """Read a JSONL or JSON-array trace file and return all non-null observed `action` names."""
    actions: set[str] = set()
    try:
        raw = trace_path.read_text(encoding="utf-8").strip()
    except OSError:
        return actions
    if not raw:
        return actions
    if raw.startswith("["):
        try:
            items = json.loads(raw)
            if isinstance(items, list):
                for item in items:
                    if isinstance(item, dict) and isinstance(item.get("action"), str):
                        actions.add(item["action"])
            return actions
        except json.JSONDecodeError:
            return actions
    for line in raw.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
            if isinstance(obj, dict) and isinstance(obj.get("action"), str):
                actions.add(obj["action"])
        except json.JSONDecodeError:
            continue
    return actions


def extract_next_actions_from_tla(spec_path: Path) -> list[str]:
    """Best-effort extraction of top-level disjunct action names in `Next == A \\/ B \\/ ...`."""
    text = spec_path.read_text(encoding="utf-8")
    # Remove single-line \* comments and block (* ... *) comments
    text = re.sub(r"\(\*.*?\*\)", "", text, flags=re.DOTALL)
    text = re.sub(r"\\\*[^\n]*", "", text)
    m = re.search(r"^\s*Next\s*==\s*(.+?)(?=\n\s*[A-Za-z_][A-Za-z0-9_]*\s*(?:\([^)]*\))?\s*==|\n====|\Z)", text, flags=re.MULTILINE | re.DOTALL)
    if not m:
        return []
    body = m.group(1)
    actions: list[str] = []
    for part in body.split("\\/"):
        cleaned = part.strip()
        if not cleaned:
            continue
        # Handle `\E x \in S : Action(x)` or plain `Action` / `Action(x)`
        if ":" in cleaned:
            cleaned = cleaned.split(":", 1)[1].strip()
        name_match = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)", cleaned)
        if name_match:
            name = name_match.group(1)
            if name not in actions:
                actions.append(name)
    return actions


def main() -> int:
    ensure_common_tool_paths()
    ap = argparse.ArgumentParser(description="Unified 4-gate everystate + Ephyra verification runner")
    ap.add_argument("--everystate-cmd", default=None, help="Override everystate command (default: auto-detect)")
    ap.add_argument("--workers", default="auto", help="everystate -workers value (default: auto)")
    ap.add_argument("--spec", action="append", default=[], help="Valid TLA+ spec path (repeatable; expects exit 0)")
    ap.add_argument("--pcal-check", action="append", default=[], help="PlusCal .tla spec to verify via `everystate pcal --check`")
    ap.add_argument(
        "--broken-cfg",
        action="append",
        default=[],
        help="Broken mutation .cfg (CFG_PATH if 1 --spec, or SPEC.tla=BROKEN.cfg; expects exit 10/11/12/13)",
    )
    ap.add_argument(
        "--trace",
        action="append",
        default=[],
        help="Valid JSONL trace (TRACE.jsonl or SPEC.tla=TRACE.jsonl; expects exit 0)",
    )
    ap.add_argument(
        "--traces-dir",
        action="append",
        default=[],
        help="Directory of valid *.jsonl traces (DIR if 1 --spec, or SPEC.tla=DIR; repeatable)",
    )
    ap.add_argument(
        "--expect-mismatch",
        action="append",
        default=[],
        help="Negative JSONL trace expected NOT to conform ('See conform fail' gate; expects exit 20/12/13)",
    )
    ap.add_argument("--hidden", type=int, default=0, help="everystate conform -hidden N (default: 0)")
    ap.add_argument("--stutter", action="store_true", help="Pass -stutter to everystate conform")
    ap.add_argument("--noconstraints", action="store_true", help="Pass -noconstraints to everystate conform")
    ap.add_argument("--limit", type=int, default=100000, help="everystate conform -limit N (default: 100000)")
    ap.add_argument("--min-observations", type=int, default=2, help="Min matched observations per valid trace (default: 2; 0 to disable)")
    ap.add_argument("--fail-on-notes", action="store_true", help="Fail conform if everystate emits partial-observability `notes` warnings")
    ap.add_argument("--require-action", action="append", default=[], help="Action name that MUST appear across valid traces (repeatable)")
    ap.add_argument("--require-actions-from-spec", action="append", default=[], help="Parse Next == disjuncts from SPEC.tla and require all in valid traces")
    ap.add_argument("--ephyra-dir", default=None, help="Rust crate/workspace directory for `ephyra check` / tests")
    ap.add_argument("--ephyra-tests", type=int, default=None, help="Override `--tests N` for `ephyra check`")
    ap.add_argument("--coverage-filter", default=None, help="Set EPHYRA_COVERAGE_FILTER for Ephyra runs")
    ap.add_argument("--run-ephyra-tests", action="store_true", help="Also run `ephyra test` (or `cargo test`)")
    ap.add_argument("--ephyra-no-instrument", action="store_true", help="Pass --no-instrument to ephyra CLI")
    ap.add_argument("--json-out", default=None, help="Write full JSON gate report to this path")
    args = ap.parse_args()

    default_spec = args.spec[0] if len(args.spec) == 1 else None
    needs_everystate = bool(
        args.spec or args.pcal_check or args.broken_cfg or args.trace or args.traces_dir or args.expect_mismatch
    )
    ev_cmd: list[str] = []
    if needs_everystate:
        ev_cmd = resolve_everystate_cmd(args.everystate_cmd)

    checks: list[dict[str, Any]] = []
    all_passed = True

    def record(
        kind: str,
        target: str,
        passed: bool,
        exit_code: int,
        elapsed: float,
        detail: str,
        parsed: Any = None,
        output_tail: str = "",
    ) -> None:
        nonlocal all_passed
        if not passed:
            all_passed = False
        badge = "PASS" if passed else "FAIL"
        print(f"[{badge}] {kind:<23} {target} (exit={exit_code}, {elapsed:.2f}s) — {detail}")
        if not passed and output_tail:
            for line in output_tail.splitlines():
                print(f"       | {line}")
        entry: dict[str, Any] = {
            "kind": kind,
            "target": target,
            "passed": passed,
            "exit_code": exit_code,
            "elapsed_sec": round(elapsed, 4),
            "detail": detail,
            "data": parsed,
        }
        if output_tail:
            entry["output_tail"] = output_tail
        checks.append(entry)

    # 1a. Optional PlusCal checksum gate
    for pcal_spec in args.pcal_check:
        cmd = [*ev_cmd, "pcal", "--check", pcal_spec]
        code, out, err, elapsed = run_cmd(cmd)
        passed = code == 0
        detail = "PlusCal translation in sync" if passed else "PlusCal drift detected (re-run `everystate pcal`)"
        record("everystate-pcal-check", pcal_spec, passed, code, elapsed, detail, None, "" if passed else tail_output(out, err))

    # 1b. Valid everystate specs (Gate 1)
    for spec in args.spec:
        cmd = [*ev_cmd, "-workers", str(args.workers), "-json", spec]
        code, out, err, elapsed = run_cmd(cmd)
        parsed = parse_last_json(out)
        passed = code == 0 and (parsed is None or parsed.get("status") == "ok")
        if parsed:
            detail = f"status={parsed.get('status')} distinct={parsed.get('distinct', '?')} depth={parsed.get('depth', '?')}"
        else:
            detail = (err or out).strip().splitlines()[-1] if (err or out).strip() else "no output"
        record("everystate-model", spec, passed, code, elapsed, detail, parsed, "" if passed else tail_output(out, err))

    # 2. Broken mutation .cfg ("See it fail" Gate 2)
    for item in args.broken_cfg:
        spec, cfg = split_spec_pair(item, default_spec)
        cmd = [*ev_cmd, "-workers", str(args.workers), "-config", cfg, "-json", spec]
        code, out, err, elapsed = run_cmd(cmd)
        parsed = parse_last_json(out)
        passed = code in (10, 11, 12, 13)
        if parsed:
            detail = (
                f"caught {parsed.get('status')}:{parsed.get('name', '')}"
                if passed
                else f"EXPECTED FAILURE but got status={parsed.get('status')}"
            )
        else:
            detail = f"exit {code} (expected 10/11/12/13)"
        record("everystate-mutation", f"{spec} ({cfg})", passed, code, elapsed, detail, parsed, "" if passed else tail_output(out, err))

    # 3a. Valid traces via `everystate conform`
    conform_targets: list[tuple[str, str]] = []
    for item in args.trace:
        conform_targets.append(split_spec_pair(item, default_spec))
    for dir_item in args.traces_dir:
        spec, dir_path = split_spec_pair(dir_item, default_spec)
        trace_files = sorted(Path(dir_path).glob("*.jsonl"))
        if not trace_files:
            record("everystate-traces-dir", dir_path, False, 2, 0.0, f"no *.jsonl files found in {dir_path}")
        for trace_file in trace_files:
            conform_targets.append((spec, str(trace_file)))

    observed_actions_by_spec: dict[str, set[str]] = {}
    all_observed_actions: set[str] = set()

    for spec, trace_path in conform_targets:
        cmd = [*ev_cmd, "conform", "-json", "-limit", str(args.limit), "-trace", trace_path]
        if args.hidden > 0:
            cmd.extend(["-hidden", str(args.hidden)])
        if args.stutter:
            cmd.append("-stutter")
        if args.noconstraints:
            cmd.append("-noconstraints")
        cmd.append(spec)
        code, out, err, elapsed = run_cmd(cmd)
        parsed = parse_last_json(out)

        notes = (parsed or {}).get("notes") or []
        matched = (parsed or {}).get("matched", 0)
        observations = (parsed or {}).get("observations", 0)
        base_ok = code == 0 and (parsed is None or parsed.get("status") == "conforms")
        fail_reasons: list[str] = []

        if base_ok and args.min_observations > 0 and matched < args.min_observations:
            fail_reasons.append(f"matched {matched} < --min-observations {args.min_observations} (vacuous trace?)")
        if base_ok and args.fail_on_notes and notes:
            # Ignore informational notes solely about skipped temporal liveness formulas
            non_liveness_notes = [n for n in notes if "temporal" not in str(n).lower() and "liveness" not in str(n).lower()]
            if non_liveness_notes:
                fail_reasons.append(f"conform emitted ambiguity notes: {non_liveness_notes}")

        passed = base_ok and not fail_reasons
        if parsed:
            detail = f"status={parsed.get('status')} matched={matched}/{observations}"
            if fail_reasons:
                detail += " — " + "; ".join(fail_reasons)
            elif not passed and parsed.get("message"):
                detail += f" ({parsed['message']})"
            elif notes:
                detail += f" (notes={len(notes)})"
        else:
            detail = (err or out).strip().splitlines()[-1] if (err or out).strip() else "no output"
        record("everystate-conform", trace_path, passed, code, elapsed, detail, parsed, "" if passed else tail_output(out, err))

        if passed:
            acts = collect_trace_actions(Path(trace_path))
            observed_actions_by_spec.setdefault(spec, set()).update(acts)
            all_observed_actions.update(acts)

    # 3b. Negative traces ("See conform fail" Gate 3)
    for item in args.expect_mismatch:
        spec, trace_path = split_spec_pair(item, default_spec)
        cmd = [*ev_cmd, "conform", "-json", "-limit", str(args.limit), "-trace", trace_path]
        if args.hidden > 0:
            cmd.extend(["-hidden", str(args.hidden)])
        if args.stutter:
            cmd.append("-stutter")
        if args.noconstraints:
            cmd.append("-noconstraints")
        cmd.append(spec)
        code, out, err, elapsed = run_cmd(cmd)
        parsed = parse_last_json(out)
        passed = code in (12, 13, 20)
        detail = (
            f"caught {parsed.get('status')}"
            if (passed and parsed)
            else f"EXPECTED MISMATCH (20/12/13) but got exit {code}"
        )
        record("everystate-neg-trace", trace_path, passed, code, elapsed, detail, parsed, "" if passed else tail_output(out, err))

    # 3c. Action-coverage gate (Gate 4a: prevent dead actions)
    if args.require_action:
        missing = sorted(set(args.require_action) - all_observed_actions)
        passed = not missing
        detail = (
            f"all {len(args.require_action)} required actions observed"
            if passed
            else f"missing actions in valid traces: {', '.join(missing)}"
        )
        record("action-coverage", "explicit", passed, 0 if passed else 1, 0.0, detail)

    for spec in args.require_actions_from_spec:
        expected = extract_next_actions_from_tla(Path(spec))
        if not expected:
            record("action-coverage", spec, False, 1, 0.0, "could not parse `Next ==` actions from spec")
        else:
            seen = observed_actions_by_spec.get(spec, all_observed_actions)
            missing = [a for a in expected if a not in seen]
            passed = not missing
            detail = (
                f"all {len(expected)} Next actions observed ({', '.join(expected)})"
                if passed
                else f"unobserved Next actions: {', '.join(missing)}"
            )
            record("action-coverage", spec, passed, 0 if passed else 1, 0.0, detail)

    # 4. Ephyra generator verification & test suite (Gate 4b)
    if args.ephyra_dir:
        ephyra_dir = Path(args.ephyra_dir)
        env = dict(os.environ)
        env.setdefault("RUST_TEST_THREADS", "1")
        if args.coverage_filter:
            env["EPHYRA_COVERAGE_FILTER"] = args.coverage_filter
        has_ephyra_cli = shutil.which("ephyra") is not None

        if has_ephyra_cli:
            chk_cmd = ["ephyra", "check"]
            if args.ephyra_no_instrument:
                chk_cmd.append("--no-instrument")
            if args.ephyra_tests is not None:
                chk_cmd.extend(["--tests", str(args.ephyra_tests)])
            code, out, err, elapsed = run_cmd(chk_cmd, cwd=ephyra_dir, env=env)
            passed = code == 0
            detail = "all generators/shrinkers/mutators valid" if passed else f"ephyra check failed (exit {code}; 2=missing generator)"
            record("ephyra-check", str(ephyra_dir), passed, code, elapsed, detail, None, "" if passed else tail_output(out, err))
        else:
            record("ephyra-check", str(ephyra_dir), False, 127, 0.0, "`ephyra` CLI not installed (`cargo install ephyra-cli`)")

        if args.run_ephyra_tests:
            if has_ephyra_cli:
                tst_cmd = ["ephyra", "test"]
                if args.ephyra_no_instrument:
                    tst_cmd.append("--no-instrument")
            else:
                tst_cmd = ["cargo", "test"]
            code, out, err, elapsed = run_cmd(tst_cmd, cwd=ephyra_dir, env=env)
            passed = code == 0
            detail = "property suite passed" if passed else f"property suite failed (exit {code})"
            record("ephyra-test", str(ephyra_dir), passed, code, elapsed, detail, None, "" if passed else tail_output(out, err))

    if not checks:
        print("No checks specified. Pass --spec, --broken-cfg, --trace, --traces-dir, --expect-mismatch, or --ephyra-dir.", file=sys.stderr)
        return 2

    summary = {
        "passed": all_passed,
        "total": len(checks),
        "failed": sum(1 for c in checks if not c["passed"]),
        "checks": checks,
    }

    if args.json_out:
        out_path = Path(args.json_out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(f"Summary JSON written -> {out_path}")

    print(f"\nGate verdict: {'PASSED' if all_passed else 'FAILED'} ({summary['total'] - summary['failed']}/{summary['total']} checks passed)")
    return 0 if all_passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
