# Upstream copies

The files in this folder are copied unchanged from the two upstream projects, so the skill can check
names against the real API instead of a summary. Both projects are MIT licensed; see `licenses/`.
Relative links inside these files point at paths in the upstream repos, not in this one.

| File here | Upstream | Commit |
|---|---|---|
| `everystate-REFERENCE.md` | https://github.com/mattzcarey/everystate `skills/formal-verification/SKILL.md` (frontmatter removed) | `c4f6d607b4d45bc2e7deae64b5d0911162d201ee` (2026-12-01) |
| `ephyra-STARTUP.md` | https://github.com/datadog-labs/ephyra `STARTUP.md` | `d5f6fe81c0b73c40261d5a0eb0a152d56c758537` (2026-11-29) |
| `ephyra-LIBRARY.md` | same repo, `crates/ephyra/README.md` | same |
| `ephyra-API.md` | same repo, `API.md` | same |
| `ephyra-GUIDE.md` | same repo, `crates/ephyra-cli/GUIDE.md` (also printed by `ephyra guide`) | same |

Packages these describe, as checked on 2026-12-01: npm `everystate` 0.4.6, crates.io `ephyra` and
`ephyra-cli` 0.0.1.

The drag-and-import example in `../../examples/ios/drag-import/` and `../ios-touch-apps.md` were
written for this skill and run on 2026-12-01 with everystate 0.4.6, ephyra 0.0.1, Rust 1.100.1,
Node 24.22 and Xcode 27.2: the three TLA+ configs gave exit 0 / 12 / 12, and the Ephyra test passed
and found both injected bugs. Its two Swift files typechecked against the iOS Simulator SDK but were
not run in a real app.

To update: re-clone both repos, diff the files above against these copies, and copy the changes over.
