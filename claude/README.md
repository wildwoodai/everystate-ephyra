# everystate + Ephyra for Claude Code

The Claude Code version of this repo's verification plugin. It carries the same workflow as the Antigravity version at the repo root (risk tiers, the 4 gates, the 4 bridges, the fresh-context auditor, incident evals, full-stack and visual E2E, PR proof), rewritten for Claude Code's tools. Credits for everystate, Ephyra and the workflow design are in the [main README](../README.md).

## What's here

| Path | What it is |
|---|---|
| `skills/everystate-ephyra/` | Core skill: backend services, libraries, parsers, protocols, CLIs; routes UI apps. Holds everything the other skills share: `references/`, `scripts/`, `examples/`, `templates/` |
| `skills/everystate-ephyra-web/` | Web apps, SPAs, PWAs: Node/Bun worker + WASM `conform`, Playwright multi-tab replay |
| `skills/everystate-ephyra-ios/` | Touch iOS/iPadOS apps, including `WKWebView` hybrids: SwiftPM or Node worker, XCUITest + `simctl` |
| `skills/everystate-ephyra-macos/` | macOS desktop apps: menus and `Cmd` shortcuts, `NSDocument`, macOS XCUITest |
| `skills/everystate-ephyra-windows/` | Windows desktop apps: file locks, `DispatcherQueue`, FlaUI UIA3 |
| `agents/verification-auditor.md` | Read-only auditor subagent (`Read`, `Grep`, `Glob`, `Bash`) for the Phase 5 fresh-context audit |
| `install.sh` | Installs the skills and agent as personal skills (unprefixed slash commands) |

## How it differs from the Antigravity version

| Antigravity | Claude Code |
|---|---|
| `<PLUGIN_ROOT>/scripts/...` | `${CLAUDE_SKILL_DIR}/scripts/...`, which Claude Code fills in when a skill loads, so commands get real paths in both install modes |
| Shared `references/`, `scripts/`, `examples/` at the repo root | Inside the core skill folder, because Claude Code copies only the plugin folder on install and personal skills have no plugin root |
| `invoke_subagent` with `TypeName: "verification-auditor"` | Agent tool with `subagent_type` `everystate-ephyra:verification-auditor` (plugin) or `verification-auditor` (personal); falls back to `general-purpose` with the auditor's brief |
| Auditor tools `read_file`, `run_command`, `send_message`, sandbox policy | `tools: Read, Grep, Glob, Bash`, with read-only rules in the brief |
| `research` subagent, background `run_command` | Explore agents sent in parallel, Bash `run_in_background` |
| `read_file` on screenshots, `generative_ui` explainers, Chrome DevTools skills | Read tool on PNGs, Mermaid `stateDiagram-v2`, whatever browser tool the session has (else Playwright) |
| Descriptions say what the skill is | Descriptions say when to use it (`Use when...`), which is what Claude Code matches on |

Added for Claude: unchanged upstream copies of the Ephyra API and guides and the everystate skill under `skills/everystate-ephyra/references/upstream/` (the authority for API names), a touch-app guide for native and `WKWebView` hybrid iOS apps with a worked drag-versus-import example run with both tools, a triage table, and Simulator notes (pick a destination from `simctl list`, `DEVELOPER_DIR` when `xcode-select` points at CommandLineTools, export XCUITest screenshots with `xcresulttool`).

## Install

**As a plugin** (skills are namespaced, e.g. `/everystate-ephyra:everystate-ephyra-ios`; updates come through `/plugin`):

```
/plugin marketplace add wildwoodai/everystate-ephyra
/plugin install everystate-ephyra@everystate-ephyra
```

From a shell: `claude plugin marketplace add wildwoodai/everystate-ephyra`, then `claude plugin install everystate-ephyra@everystate-ephyra`.

**As personal skills** (unprefixed: `/everystate-ephyra`, `/everystate-ephyra-ios`, ...):

```bash
git clone https://github.com/wildwoodai/everystate-ephyra
bash everystate-ephyra/claude/install.sh
```

Existing copies in `~/.claude/skills/` and `~/.claude/agents/` are moved to `~/.claude/backups/everystate-ephyra-<date>/` first. Start a new session afterwards.

Pick one mode; with both, Claude sees every skill twice.

## Prerequisites

`python3 skills/everystate-ephyra/scripts/check_env.py --platform all` reports what is installed. Core: everystate 0.4.6 (`brew install mattzcarey/tap/everystate`, `npm i -g everystate`, or `npx everystate@0.4.6`), Rust 1.88+ and `cargo install ephyra-cli`, Python 3 (stdlib only). Platform extras are listed in the [main README](../README.md#prerequisites).

## Smoke test

```bash
cd claude/skills/everystate-ephyra
python3 scripts/run_verification_gate.py \
  --spec examples/core/SpecOracle.tla \
  --broken-cfg examples/core/SpecOracle.tla=examples/core/SpecOracleBroken.cfg \
  --trace examples/core/SpecOracle.tla=examples/core/valid_trace.jsonl \
  --expect-mismatch examples/core/SpecOracle.tla=examples/core/negative_trace.jsonl \
  --incidents-dir examples/core/SpecOracle.tla=examples/core/incidents \
  --require-actions-from-spec examples/core/SpecOracle.tla --fail-on-notes \
  --risk-tier deep --pr-summary -
```

## Keeping the two versions in step

`scripts/` and the platform examples in `skills/everystate-ephyra/` are byte-identical copies of the repo-root ones, and CI fails if they drift: change both, or copy root to `claude/` after editing. The references and skills are reworded for Claude Code, so port wording changes by hand.
