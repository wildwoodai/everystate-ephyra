#!/usr/bin/env python3
"""Convert an `everystate -json` counterexample (or `everystate conform -json` failure)
into:
  1. A concise state-delta timeline (showing only variables that changed per step).
  2. A canonical replay script JSON (`schemaVersion: 1`, with structured `action`, `params`, `raw`)
     consumed identically by Playwright (Web), XCUITest (iOS/macOS), FlaUI (Windows), and Rust Ephyra SeedPools.
  3. Optional seed snippets in Rust (`--rust-enum`), Swift (`--swift-enum`),
     TypeScript (`--ts-ops`), or C# (`--csharp-enum`).

Usage:
  everystate -json Spec.tla > /tmp/ce.json || true
  python3 trace_to_seed.py /tmp/ce.json --out-json /tmp/replay_script.json
  python3 trace_to_seed.py /tmp/ce.json --rust-enum Op --swift-enum TouchAction --ts-ops --csharp-enum DesktopOp
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any


def parse_everystate_json(raw: str) -> dict[str, Any]:
    raw = raw.strip()
    if not raw:
        raise ValueError("Empty input")
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        for line in reversed(raw.splitlines()):
            line = line.strip()
            if line.startswith("{") and line.endswith("}"):
                return json.loads(line)
        raise


def extract_steps(data: dict[str, Any]) -> list[dict[str, Any]]:
    if isinstance(data.get("trace"), list):
        return data["trace"]
    if isinstance(data.get("behavior"), list):
        return data["behavior"]
    return []


def format_delta_timeline(steps: list[dict[str, Any]]) -> str:
    lines: list[str] = []
    prev_state: dict[str, Any] = {}
    for idx, step in enumerate(steps, start=1):
        action = step.get("action")
        label = "<Initial>" if action is None else str(action)
        state = step.get("state") or {}
        if idx == 1:
            changes = [f"{k}={state[k]}" for k in sorted(state)]
        else:
            changes = [
                f"{k}: {prev_state.get(k, '<unset>')} -> {state[k]}"
                for k in sorted(state)
                if prev_state.get(k) != state[k]
            ]
        delta_str = ", ".join(changes) if changes else "(no variable change / stuttering)"
        lines.append(f"  Step {idx:>2} [{label}]: {delta_str}")
        prev_state = dict(state)
    return "\n".join(lines)


def sanitize_ident(name: str) -> str:
    cleaned = "".join(ch if ch.isalnum() or ch == "_" else "_" for ch in name.strip())
    return cleaned or "UnknownAction"


def parse_action_and_params(raw_action: str, explicit_params: Any = None) -> tuple[str, list[str]]:
    """Parse `Action(p1, "p2")` -> (`Action`, [`p1`, `p2`]) cleanly without losing params."""
    text = raw_action.strip()
    if explicit_params is not None:
        base = sanitize_ident(text.split("(", 1)[0])
        if isinstance(explicit_params, list):
            return base, [str(p) for p in explicit_params]
        if isinstance(explicit_params, dict):
            return base, [f"{k}={v}" for k, v in explicit_params.items()]
        return base, [str(explicit_params)]

    if "(" not in text or not text.endswith(")"):
        return sanitize_ident(text), []

    head, rest = text.split("(", 1)
    inner = rest[:-1].strip()
    if not inner:
        return sanitize_ident(head), []

    # Split top-level comma-separated arguments respecting quotes and brackets
    params: list[str] = []
    buf: list[str] = []
    depth = 0
    in_quote: str | None = None
    for ch in inner:
        if in_quote:
            buf.append(ch)
            if ch == in_quote:
                in_quote = None
            continue
        if ch in ('"', "'"):
            in_quote = ch
            buf.append(ch)
        elif ch in "([{<":
            depth += 1
            buf.append(ch)
        elif ch in ")]}>":
            depth = max(0, depth - 1)
            buf.append(ch)
        elif ch == "," and depth == 0:
            token = "".join(buf).strip()
            if len(token) >= 2 and token[0] == '"' and token[-1] == '"':
                token = token[1:-1]
            params.append(token)
            buf = []
        else:
            buf.append(ch)
    if buf:
        token = "".join(buf).strip()
        if len(token) >= 2 and token[0] == '"' and token[-1] == '"':
            token = token[1:-1]
        params.append(token)

    return sanitize_ident(head), params


def to_camel_case(ident: str) -> str:
    if not ident:
        return "unknown"
    # Handle leading acronyms cleanly: OSKillAndRelaunch -> osKillAndRelaunch, HTTPGet -> httpGet
    i = 0
    while i < len(ident) and ident[i].isupper():
        i += 1
    if i <= 1:
        return ident[0].lower() + ident[1:]
    if i == len(ident):
        return ident.lower()
    return ident[: i - 1].lower() + ident[i - 1 :]


def main() -> int:
    ap = argparse.ArgumentParser(description="Convert everystate -json trace to canonical replay script and language seeds")
    ap.add_argument("input", help="Path to everystate -json output file, or '-' for stdin")
    ap.add_argument("--spec-name", default=None, help="Optional TLA+ spec module name for metadata")
    ap.add_argument("--rust-enum", default=None, help="Emit Rust Vec<Enum> seed snippet (e.g. Op)")
    ap.add_argument("--swift-enum", default=None, help="Emit Swift [Enum] seed snippet (e.g. TouchAction)")
    ap.add_argument("--ts-ops", action="store_true", help="Emit TypeScript replay array snippet")
    ap.add_argument("--csharp-enum", default=None, help="Emit C# DesktopOp[] seed snippet (e.g. DesktopOp)")
    ap.add_argument("--out-json", default=None, help="Write canonical replay JSON (schemaVersion=1) to this path")
    args = ap.parse_args()

    raw = sys.stdin.read() if args.input == "-" else Path(args.input).read_text(encoding="utf-8")
    data = parse_everystate_json(raw)

    status = data.get("status", "unknown")
    name = data.get("name")
    steps = extract_steps(data)

    print(f"Status : {status}" + (f" ({name})" if name else ""))
    if "distinct" in data or "depth" in data:
        print(
            f"Stats  : generated={data.get('generated', '?')}, "
            f"distinct={data.get('distinct', '?')}, depth={data.get('depth', '?')}"
        )
    if data.get("loopTo") is not None:
        print(f"LoopTo : state index {data['loopTo']} (liveness lasso)")

    if status == "mismatch" and data.get("failed"):
        failed = data["failed"]
        print(f"Failed : line {failed.get('line')} (obs #{failed.get('index')}): {json.dumps(failed.get('observation'))}")
        if data.get("message"):
            print(f"Reason : {data['message']}")
        for near in data.get("nearest") or []:
            print(f"Nearest: {near.get('action')} differs={json.dumps(near.get('differs'))}")

    if steps:
        print("\nState-Delta Timeline:")
        print(format_delta_timeline(steps))

    canonical_steps: list[dict[str, Any]] = []
    for step in steps:
        raw_act = step.get("action")
        if raw_act is None:
            continue
        act_name, params = parse_action_and_params(str(raw_act), step.get("params"))
        canonical_steps.append(
            {
                "step": len(canonical_steps) + 1,
                "action": act_name,
                "params": params,
                "raw": str(raw_act),
            }
        )

    if not canonical_steps and status == "mismatch" and data.get("failed"):
        obs = data["failed"].get("observation") or {}
        if obs.get("action"):
            act_name, params = parse_action_and_params(str(obs["action"]), obs.get("params"))
            canonical_steps.append(
                {
                    "step": 1,
                    "action": act_name,
                    "params": params,
                    "raw": str(obs["action"]),
                }
            )

    script_doc = {
        "schemaVersion": 1,
        "spec": args.spec_name or "",
        "status": status,
        "violated": name,
        "loopTo": data.get("loopTo"),
        "steps": canonical_steps,
    }

    if args.out_json:
        out_path = Path(args.out_json)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(script_doc, indent=2) + "\n", encoding="utf-8")
        print(f"\nWrote canonical replay script ({len(canonical_steps)} steps, schemaVersion=1) -> {out_path}")

    if args.rust_enum and canonical_steps:
        enum_name = args.rust_enum
        print(f"\nRust Ephyra SeedPool / Regression Snippet (Vec<{enum_name}>):")
        print(f"let seed_ops: Vec<{enum_name}> = vec![")
        for s in canonical_steps:
            comment = f" // {s['raw']}" if s["params"] else ""
            print(f"    {enum_name}::{s['action']},{comment}")
        print("];")
        print("// pool.invest(seed_ops, ephyra::loops::Validity { valid: true, score: 1.0 });")

    if args.swift_enum and canonical_steps:
        enum_name = args.swift_enum
        print(f"\nSwift / XCUITest Seed Snippet ([{enum_name}]):")
        print(f"let seedActions: [{enum_name}] = [")
        for s in canonical_steps:
            comment = f" // {s['raw']}" if s["params"] else ""
            print(f"    .{to_camel_case(s['action'])},{comment}")
        print("]")

    if args.ts_ops and canonical_steps:
        print("\nTypeScript / Playwright Seed Snippet:")
        print("const seedSteps = " + json.dumps([{"action": s["action"], "params": s["params"]} for s in canonical_steps], indent=2) + ";")

    if args.csharp_enum and canonical_steps:
        enum_name = args.csharp_enum
        print(f"\nC# / FlaUI Seed Snippet ({enum_name}[]):")
        print(f"var seedOps = new[] {{")
        for s in canonical_steps:
            comment = f" // {s['raw']}" if s["params"] else ""
            print(f"    {enum_name}.{s['action']},{comment}")
        print("};")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
