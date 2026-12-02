# Touch-based iOS and iPadOS apps

Applies to UIKit, SwiftUI and hybrid apps (a native shell hosting a web editor in a `WKWebView`). The
rules in the core `everystate-ephyra` skill still hold; this file says how to model touches, which properties to check, and how
to reach the code.

## Where touch bugs come from

Most touch bugs are ordering bugs: two things that are each fine, arriving in an order nobody tested.

| Source | What can arrive in between |
|---|---|
| A gesture in progress (pan, pinch, long press) | An async completion (photo import, decode, save, network), a timer, a second finger |
| A gesture ending | `.cancelled` or `pointercancel` instead of `.ended`: incoming call, Control Center, app backgrounded, a scroll view taking over |
| App lifecycle | `willResignActive` / `didEnterBackground` mid-gesture; termination while backgrounded; state restoration on return |
| Repeated taps | A second tap before the first one's async work finishes: two exports, two saves, two navigations |
| Web view bridge | `postMessage` to native and its reply are async; a reply after the web view reloaded; the web content process killed (`webViewWebContentProcessDidTerminate`) and JS state lost |
| Layout change | Rotation, Split View or Stage Manager resizing, or a size class change mid-gesture, so stored frames and indices go stale |
| Simultaneous recognizers | Two recognizers both acting on one touch (pinch and pan, tap and double tap) |

Check the project's code for each source that applies before modelling: which callbacks exist, which
run on the main thread, and what each one reads and writes.

## Model touches as events, not fingers

- **One action per callback.** A main-thread callback (a gesture handler, a completion dispatched to
  the main queue, a message handler, a JS event handler) runs to the end before the next one starts, so
  it is one atomic action. An `await`, a `DispatchQueue.async`, a `setTimeout` or a `postMessage` splits
  it into two actions with something allowed in between.
- **Every gesture can be cancelled.** Give `.cancelled` / `pointercancel` its own action, enabled
  whenever a gesture is in progress. This is the action most code forgets.
- **Positions as a few named places**, not points: "over cell 2", "over an empty cell", "outside".
  Model `.changed` steps only when their values matter.
- **Continuous values as a few buckets** that the code treats differently: zoom as `{min, 1, mid, max}`
  when it clamps, or `{saved, unsaved}` when only persistence matters. Keep the bucket at each boundary
  the code compares against.
- **Lifecycle as actions:** `ResignActive`, `EnterBackground`, `EnterForeground`, `Terminate` (only from
  background), and `WebProcessTerminated` for a hybrid app.
- **Async work as a start action and a finish action**, so the finish can land between any two touch
  events. A timer or debounce is an action enabled from when it is armed until it fires or is cancelled.
- **Bridge messages through a queue:** `Send` appends, `Handle` removes from the front, and the reply
  is a message the other way, whether the code answers through a reply handler or
  `evaluateJavaScript`. A reload empties the JS side's state, but not the native side's queue, so a
  reply can arrive for a page that no longer has the request.
- **Fairness only where the system guarantees progress.** Put `WF_vars` on actions the platform always
  delivers: a gesture's end or cancel, a completion handler, a queued message being handled. Never put
  it on user or system choices such as a tap, `EnterBackground` or `Terminate`. A fair `Terminate` would
  claim the app is always eventually killed.
- **Bounds that find touch bugs:** 3 cells or items, 2 or 3 photos, 1 or 2 gestures in flight (2 for
  multi-touch), 1 import, 1 trip to the background, 2 taps on any button.

## Properties for touch apps

| Property | Kind | Example |
|---|---|---|
| Nothing lost or duplicated | `INVARIANT` | every photo is in exactly one cell, or under the finger |
| One effect per intent | `INVARIANT` | at most one saved file per Export tap that the app accepted |
| Gestures always end | `PROPERTY` with fairness | `held /= "" ~> held = ""` |
| Committed state survives | `INVARIANT` after `EnterForeground` | the zoom shown equals the last zoom saved |
| Async work completes | `PROPERTY` | `import = "running" ~> import = "done"` |

Whether a second quick tap is a second intent (two exports wanted) or a duplicate is a product
decision. If the project doesn't say, ask the user before calling it a bug.

## Worked example: a drag racing a photo import

`examples/ios/drag-import/` (in this skill's folder) checks one editor with both tools. Both are verified on everystate 0.4.6, ephyra 0.0.1 and
Rust 1.100. The promise is that no photo is lost or duplicated while the user drags photos between
three cells and an import finishes in the background.

**everystate** ([example/DragImport.tla](../examples/ios/drag-import/DragImport.tla)):

```sh
cd example
npx everystate@0.4.6 -config DragImport.cfg DragImport.tla               # exit 0, 666 distinct states, liveness included
npx everystate@0.4.6 -config DragImportStaleLayout.cfg DragImport.tla    # exit 12
npx everystate@0.4.6 -config DragImportUnsafeReturn.cfg DragImport.tla   # exit 12
```

- Stale layout: an import starts, the user lifts photo `a`, and the import writes back the layout it
  read at the start. `a` is then both in its cell and under the finger.
- Unsafe return: the import puts the new photo into the cell `a` just left, then the drag is cancelled,
  and `a` is written back over the new photo. The new photo is lost.

**Ephyra** ([example/ephyra-touch/](../examples/ios/drag-import/ephyra-touch/)): Rust generates touch sequences and runs
each one against the editor's touch logic in one long-lived Node process
([driver/editor.mjs](../examples/ios/drag-import/ephyra-touch/driver/editor.mjs)). That is how Ephyra reaches TypeScript
or JavaScript. It checks the invariant after every step.

```sh
cd <skill-dir>/examples/ios/drag-import/ephyra-touch   # better: copy it to a scratch folder first
cargo test                                                     # passes 3,000 sequences
TOUCH_BUG=stale-layout  EPHYRA_REGRESSIONS=0 cargo test --test touch
#   e.g. counterexample: [StartImport, PointerDown(0), ImportDone]
TOUCH_BUG=unsafe-return EPHYRA_REGRESSIONS=0 cargo test --test touch
#   e.g. counterexample: [PointerDown(0), StartImport, ImportDone, PointerCancel]
TOUCH_BUG=hang TOUCH_DRIVER_TIMEOUT_MS=300 EPHYRA_REGRESSIONS=0 cargo test --test touch
#   the driver hung or crashed (no reply within 300ms); counterexample: [StartImport, PointerCancel]
```

The seed is random per run, so the shrunk sequence can differ: `[PointerDown(0), StartImport,
PointerCancel, ImportDone]` is the same stale-layout bug. Set `EPHYRA_SEED` for a repeatable run.

Both tools shrink to the same two stories, from opposite ends: everystate from the design, Ephyra from
code.

## Reaching the code

Search fast and wide on the logic, then confirm narrow and slow on the real app.

| Layer | Speed | How | Use it to |
|---|---|---|---|
| Touch logic without UI | Thousands of cases a second | Ephyra driving a long-lived process: Node for TypeScript or JS state code, or a macOS command-line target for Swift logic that doesn't import UIKit | Search: generate sequences of touch, async and lifecycle events |
| Real app in the Simulator | Seconds per case | XCUITest replaying one sequence ([example/swift/ReplayTouches.swift](../examples/ios/drag-import/swift/ReplayTouches.swift)) | Confirm a shrunk counterexample in the real UI |
| Recorded run | One run | [example/swift/Conform.swift](../examples/ios/drag-import/swift/Conform.swift) logs steps, then `everystate conform` checks them against the model | Check the app follows the model |
| A real device | Manual | Real fingers | Final confirmation of anything about touch feel or multi-touch |

**Driving logic from Ephyra.**
- The logic must run without a DOM or UIKit. If it is tangled with views, the first finding is that it
  can't be tested. Report that, and don't refactor product code unless asked.
- One process serves every case, and each input line starts from a fresh state (see the example).
- Loading TypeScript in the driver:
  - Plain `.ts` with no path aliases and no TSX loads directly in Node 23.6+, which strips types.
  - Anything with TSX, `tsconfig` paths, or `import.meta.env` needs bundling first. Use the project's
    own bundler, or `npx esbuild src/<module>.ts --bundle --platform=node --format=esm --outfile=driver/editor-logic.mjs`,
    adding `--define:import.meta.env.<NAME>=...` for each value the code reads. Then import that file
    from the driver.
  - Rebuild it before each test run, so the test never runs stale logic.
- Ephyra's coverage features measure only Rust code, so with a Node or Swift target they see just the
  harness. To steer the search, you can have the driver report a score (for example, distinct states
  reached) and call `ephyra::target(score)`. The example doesn't need one.
- Keep the example's timeout and restart (`TOUCH_DRIVER_TIMEOUT_MS`, default 5 s). A hang becomes a
  shrunk failure instead of a hung test.
- With inline or derived generators, as in the example, `ephyra check` finds nothing to check. Proof
  that the test can fail is then a known bug switched on (`TOUCH_BUG`). Once you add
  `#[ephyra::generator]` functions, or properties that `assume!`, run `ephyra check` as well.
- If the project's tests are TypeScript and the user prefers them in process, fast-check inside the
  existing test runner is the equivalent library. The core skill's rules apply the same way.

**Replaying in the Simulator.**
- `ReplayTouches.swift` reads a JSON list of ops from a file named by `TEST_RUNNER_TOUCH_OPS`. The file
  must be on the Mac, so this works for Simulator runs only. Points are fractions of the window, so one
  sequence fits every device. The ops:

  | Op | Fields |
  |---|---|
  | `tap`, `doubleTap`, `longPress` | `at` |
  | `drag` | `from`, `to` |
  | `pinch` | `scale`; optional `element`: an accessibility identifier or label, otherwise the whole web view. Give each cell an `aria-label` to pinch inside it |
  | `wait`, `backgroundFor` | `seconds` |
  | `background`, `terminateInBackground` | none |
  | `rotate` | `to` |
- Seed the Simulator's photo library with `xcrun simctl addmedia booted <files…>`. The system photo
  picker runs in another process, so a debug-only hook that imports a fixture directly is more
  reliable in a test.
- To count what the app saved (for example, exported copies), the test needs a number it can read:
  either a debug-only label showing the count of saved assets, or the `Conform` log.
- Build once with `build-for-testing`, then run each sequence with `test-without-building`.
  Commands are in the file. Prefix `xcodebuild` with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`
  if `xcode-select` points at the Command Line Tools.
- XCUITest gestures run one after another. They can't fire a cancel mid-drag, or finish an import at
  an exact moment. To reproduce such an ordering, add a debug-only hook the test can control through
  `launchEnvironment`, for example one that holds the import's completion until a tap on a hidden
  debug button. Ask before adding a hook to product code.
- XCUITest touches go through the system's event path and reach `WKWebView` content as touch events.
  Still, confirm one gesture by hand on a device before trusting a web-content-only result.
- If this session has a Simulator control tool that can tap, swipe or move one or two fingers along a
  path, use it to replay a shrunk sequence step by step. Take a screenshot after each step, and attach
  the before and after screenshots of the failing step to the report.

**Recording a run for `everystate conform`.**
- Call `Conform.observe` on the main thread at the place where each model step takes effect. Use the
  model's action and variable names.
- Forward the web editor's steps through the existing script message handler to the same function, so
  JS and native steps share one log.
- That log records when native received each JS step, not when JS took it. JS steps stay in order
  among themselves, and so do native steps. But a JS step can be logged after a native step that
  actually ran later.
  - If a mismatch involves a JS step and a native step next to each other, include a JS sequence
    number in the logged state, and check whether that ordering explains it before calling it a bug.
  - Or log only the side that owns the variables the promise is about.
- Launch with `SIMCTL_CHILD_CONFORM_TRACE=1 xcrun simctl launch booted <bundle id>`. From a UI test,
  set `app.launchEnvironment["CONFORM_TRACE"] = "1"` instead.
- Pull the log with `xcrun simctl get_app_container booted <bundle id> data`; it is at `tmp/conform.jsonl`
  inside that folder.
- Then run `npx everystate@0.4.6 conform -trace run.jsonl Spec.tla`. Add `-hidden N` when some model
  steps aren't logged.
- The logger is compiled only into Debug builds, and only writes when launched with `CONFORM_TRACE`.
