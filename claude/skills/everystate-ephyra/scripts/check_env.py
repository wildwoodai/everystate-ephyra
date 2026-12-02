#!/usr/bin/env python3
"""Cross-platform preflight environment check for the everystate-ephyra plugin.

Works on macOS, Linux, and Windows (Python 3 stdlib only).

Usage:
  python3 check_env.py [--platform core|web|ios|macos|windows|all] [--strict] [--json]
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Any


def augment_path() -> None:
    """Include common Rust/Homebrew/Node tool paths for non-interactive shells."""
    home = Path.home()
    candidates = [
        str(home / ".cargo" / "bin"),
        str(home / ".bun" / "bin"),
    ]
    if platform.system() == "Darwin":
        candidates.extend(["/opt/homebrew/bin", "/usr/local/bin"])
    elif platform.system() == "Linux":
        candidates.extend(["/usr/local/bin", str(home / ".local" / "bin")])

    current = os.environ.get("PATH", "").split(os.pathsep) if os.environ.get("PATH") else []
    merged = [p for p in candidates if p and os.path.isdir(p) and p not in current] + current
    os.environ["PATH"] = os.pathsep.join(merged)


def run_first_line(cmd: list[str], timeout: float = 5.0) -> tuple[int, str]:
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        text = (proc.stdout or proc.stderr or "").strip()
        first = text.splitlines()[0].strip() if text else ""
        return proc.returncode, first
    except Exception as exc:
        return 127, str(exc)


def parse_rustc_version(ver_line: str) -> tuple[int, int] | None:
    m = re.search(r"rustc\s+(\d+)\.(\d+)", ver_line)
    if not m:
        return None
    return int(m.group(1)), int(m.group(2))


def check_core(results: list[dict[str, Any]]) -> bool:
    missing_core = False

    def add(section: str, level: str, label: str, detail: str) -> None:
        results.append({"section": section, "level": level, "label": label, "detail": detail})

    # everystate
    ev = shutil.which("everystate")
    if ev:
        _, ver = run_first_line([ev, "--version"])
        add("core", "OK", "everystate", f"{ev} ({ver or 'installed'})")
    elif shutil.which("npx"):
        add("core", "WARN", "everystate", "binary not on PATH; fallback available via `npx everystate`")
    else:
        add(
            "core",
            "MISSING",
            "everystate",
            "Install: brew install mattzcarey/tap/everystate | npm i -g everystate | cargo install everystate",
        )
        missing_core = True

    # rustc / cargo (Ephyra MSRV >= 1.88)
    rustc = shutil.which("rustc")
    cargo = shutil.which("cargo")
    if rustc and cargo:
        _, ver = run_first_line([rustc, "--version"])
        parsed = parse_rustc_version(ver)
        if parsed and (parsed[0] > 1 or (parsed[0] == 1 and parsed[1] >= 88)):
            add("core", "OK", "rustc / cargo", f"{ver} (meets Ephyra MSRV >= 1.88)")
        else:
            add("core", "WARN", "rustc / cargo", f"{ver} (Ephyra requires Rust >= 1.88; run `rustup update stable`)")
            missing_core = True
    else:
        add("core", "MISSING", "rustc / cargo", "Install Rust >= 1.88: https://rustup.rs")
        missing_core = True

    # ephyra-cli
    ephyra = shutil.which("ephyra")
    if ephyra:
        add("core", "OK", "ephyra-cli", ephyra)
    else:
        add("core", "WARN", "ephyra-cli", "optional CLI not installed (`cargo install ephyra-cli`)")

    # python3
    add("core", "OK", "python3", f"Python {platform.python_version()} ({sys.executable})")

    # bun / node (WASM conform worker)
    bun = shutil.which("bun")
    node = shutil.which("node")
    if bun:
        _, ver = run_first_line([bun, "--version"])
        add("core", "OK", "bun", f"{ver} (~2ms/call everystate WASM conform worker)")
    if node:
        _, ver = run_first_line([node, "--version"])
        add("core", "OK", "node", f"{ver} (~10ms/call everystate WASM conform worker)")
    if not bun and not node:
        add("core", "INFO", "bun / node", "not found (optional for fast WASM worker; native everystate CLI works)")

    return missing_core


def check_web(results: list[dict[str, Any]]) -> None:
    def add(level: str, label: str, detail: str) -> None:
        results.append({"section": "web", "level": level, "label": label, "detail": detail})

    for tool, purpose in [
        ("bun", "fast Tier 1 JS/TS worker + WASM conform"),
        ("node", "Tier 1 JS/TS worker + WASM conform + Playwright"),
        ("npx", "Playwright / Vitest / c8 runner"),
        ("pnpm", "package manager (optional)"),
    ]:
        path = shutil.which(tool)
        if path:
            _, ver = run_first_line([path, "--version"])
            add("OK", tool, f"{ver or path} ({purpose})")
        elif tool in ("node", "npx"):
            add("WARN", tool, f"not found ({purpose})")

    # Check if playwright is installed globally or resolvable via node
    pw = shutil.which("playwright")
    if pw:
        _, ver = run_first_line([pw, "--version"])
        add("OK", "playwright", f"{ver} (Tier 2 real browser replay)")
    else:
        add("INFO", "playwright", "not global (usually project-local via `npx playwright test`)")

    # Check if npm `everystate` package is globally resolvable for conform_worker.mjs
    node = shutil.which("node")
    if node:
        code, _ = run_first_line([node, "-e", "import('everystate').then(() => process.exit(0)).catch(() => process.exit(1))"])
        if code == 0:
            add("OK", "npm:everystate", "importable by Node for conform_worker.mjs")
        else:
            add("INFO", "npm:everystate", "install in harness (`npm i -D everystate` or `bun add -d everystate`) for WASM conform worker")


def check_apple_common(section: str, results: list[dict[str, Any]], include_simctl: bool) -> None:
    def add(level: str, label: str, detail: str) -> None:
        results.append({"section": section, "level": level, "label": label, "detail": detail})

    if platform.system() != "Darwin":
        add("WARN", "host OS", f"running on {platform.system()}; Xcode/XCUITest requires macOS")
        return

    swift = shutil.which("swift")
    if swift:
        _, ver = run_first_line([swift, "--version"])
        add("OK", "swift", f"{ver} (Tier 1 headless Swift worker)")
    else:
        add("WARN", "swift", "not found (install Xcode Command Line Tools)")

    xcodebuild = shutil.which("xcodebuild")
    if xcodebuild:
        code, ver = run_first_line([xcodebuild, "-version"])
        add("OK" if code == 0 else "WARN", "xcodebuild", f"{ver} (Tier 2 XCUITest)" if code == 0 else "Xcode not active (run xcode-select)")
    else:
        add("WARN", "xcodebuild", "not found (install Xcode for Tier 2 XCUITest)")

    xcrun = shutil.which("xcrun")
    if xcrun:
        code, _ = run_first_line([xcrun, "llvm-cov", "--version"])
        add("OK" if code == 0 else "INFO", "llvm-cov", "available for Swift/ObjC coverage feedback" if code == 0 else "not found")

    if include_simctl and xcrun:
        try:
            proc = subprocess.run([xcrun, "simctl", "list", "devices", "available"], capture_output=True, text=True, timeout=8)
            avail = sum(1 for line in proc.stdout.splitlines() if "iPhone" in line or "iPad" in line)
            booted = sum(1 for line in proc.stdout.splitlines() if "(Booted)" in line)
            add("OK", "simctl", f"{avail} available iOS/iPadOS Simulators ({booted} booted)")
        except Exception as exc:
            add("WARN", "simctl", f"failed to list simulators: {exc}")


def check_windows(results: list[dict[str, Any]]) -> None:
    def add(level: str, label: str, detail: str) -> None:
        results.append({"section": "windows", "level": level, "label": label, "detail": detail})

    sys_os = platform.system()
    if sys_os != "Windows":
        add(
            "INFO",
            "host OS",
            f"running on {sys_os}; Tier 1 .NET/TLA+ works cross-platform, Tier 2 Windows UIA (FlaUI/WinAppDriver) requires Windows",
        )

    dotnet = shutil.which("dotnet")
    if dotnet:
        _, ver = run_first_line([dotnet, "--version"])
        add("OK", "dotnet", f"{ver} (Tier 1 C#/.NET worker + Tier 2 FlaUI UIA3 tests)")
    else:
        add("WARN", "dotnet", "not found (install .NET SDK for WinUI/WPF/WinForms Tier 1 & FlaUI Tier 2)")

    for tool, purpose in [
        ("pwsh", "PowerShell 7 scripting (optional)"),
        ("msbuild", "WinUI/WPF/C++ desktop builds"),
        ("cl", "MSVC compiler / ASan for C++ Win32 workers"),
        ("WinAppDriver", "Windows Application Driver (optional alternative to FlaUI)"),
        ("appverif", "Windows Application Verifier for native handle/heap/lock checks"),
    ]:
        path = shutil.which(tool)
        if path:
            add("OK", tool, f"{path} ({purpose})")
        elif sys_os == "Windows" and tool in ("msbuild", "appverif"):
            add("INFO", tool, f"not on PATH ({purpose})")


def main() -> int:
    augment_path()
    ap = argparse.ArgumentParser(description="Cross-platform preflight check for everystate-ephyra")
    ap.add_argument(
        "--platform",
        choices=["core", "web", "ios", "macos", "windows", "all"],
        default="core",
        help="Target platform checks to run (default: core)",
    )
    ap.add_argument("--strict", action="store_true", help="Exit 1 if core tools (everystate or rustc>=1.88) are missing")
    ap.add_argument("--json", action="store_true", help="Print structured JSON output")
    args = ap.parse_args()

    results: list[dict[str, Any]] = []
    missing_core = check_core(results)

    platforms = ["web", "ios", "macos", "windows"] if args.platform == "all" else [args.platform]
    for p in platforms:
        if p == "web":
            check_web(results)
        elif p == "ios":
            check_apple_common("ios", results, include_simctl=True)
        elif p == "macos":
            check_apple_common("macos", results, include_simctl=False)
        elif p == "windows":
            check_windows(results)

    if args.json:
        print(
            json.dumps(
                {
                    "host": platform.system(),
                    "platform": args.platform,
                    "missing_core": missing_core,
                    "checks": results,
                },
                indent=2,
            )
        )
    else:
        print(f"=== everystate + Ephyra Preflight ({args.platform} on {platform.system()}) ===")
        seen_sections: list[str] = []
        for item in results:
            sec = item["section"]
            if sec not in seen_sections:
                seen_sections.append(sec)
                print(f"\n[{sec.upper()}]")
            print(f"  [{item['level']:<7}] {item['label']:<18} {item['detail']}")
        print("")
        if missing_core and args.strict:
            print("Result: MISSING CORE TOOLS (--strict enabled).")
        else:
            print("Result: Preflight complete.")

    return 1 if (missing_core and args.strict) else 0


if __name__ == "__main__":
    raise SystemExit(main())
