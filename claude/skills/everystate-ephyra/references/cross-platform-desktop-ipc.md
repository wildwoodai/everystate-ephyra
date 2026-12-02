# Cross-Platform Desktop IPC Testing (Electron & Tauri)

Use this reference alongside `everystate-ephyra-macos` or `everystate-ephyra-windows`
when testing **Electron** or **Tauri** desktop apps.

Electron and Tauri apps are **dual-process distributed systems on one machine**: a
sandboxed WebView renderer talking over async IPC (`ipcRenderer`/`ipcMain` or Tauri
`invoke`/events) to a privileged native main process (Node or Rust) that owns files,
SQLite/filesystem locks, native menus, OS windows, and auto-updaters.

---

## 1. High-Risk Dual-Process IPC Failure Modes

Include these in your Phase 1 **Promise Inventory**:

| Failure Class | Concrete Electron / Tauri Bug Examples | Primary Catcher |
|---|---|---|
| **Renderer Reload / Crash While Main Holds State** | Renderer triggers `Cmd+R`/`F5` reload, navigates, or crashes (`render-process-gone`) while Main holds a file lock, SQLite transaction, or in-flight write -> wedged lock or orphaned worker | TLA+ `RendererCrash`/`RendererReload` action resetting renderer variables while preserving main variables! |
| **Async IPC Re-Entrancy & Out-of-Order Replies** | Renderer fires `invoke("save_doc", v1)` then `invoke("save_doc", v2)`; v1 finishes after v2 and overwrites newer state or clobbers dirty indicator | TLA+ split `IpcSend` / `MainExecute` / `IpcReply` actions + Tier 1 IPC queue permutation |
| **Multi-Window Broadcast & Closing Window Races** | Main broadcasts `window.webContents.send(...)` / `app.emit(...)` to a closing `BrowserWindow` (`Object has been destroyed` crash) or two windows edit the same document concurrently | TLA+ `WindowState \in {"open", "closing", "closed"}` + `Broadcast` guard invariant |
| **Native Menu / Tray / Deep Link vs. WebView Modal** | User presses native menu accelerator (`Cmd+S` / `Ctrl+S`, `Cmd+Q` / `Alt+F4`) or clicks OS deep link while a React/DOM modal or unsaved-changes dialog is open | TLA+ native-menu event interleaved with renderer modal state + Tier 2 UI replay |
| **IPC Schema / Preload Serialization Drift** | `NaN`, `undefined`, `BigInt`, circular objects, non-UTF8 paths, or huge payloads cross `contextBridge` / serde IPC boundary -> silent coercion or unhandled rejection | Ephyra boundary/payload generators + round-trip & crash oracles |
| **OS-Specific Shell & Filesystem Divergences** | macOS: `app.on('window-all-closed')` stays alive in Dock + `activate` recreates window + Sandbox bookmarks. Windows: `ERROR_SHARING_VIOLATION` on autosave/auto-update + `MAX_PATH`/backslash/reserved names + taskbar close quits process. | Model OS lifecycle explicitly; verify Tier 2 on both macOS and Windows hosts |

---

## 2. Two-Tier Architecture for Electron & Tauri

### Tier 1 — Fast Headless Dual-Process Core (1,000–50,000 traces/min)

Split the app into two cleanly separable state machines driven by one Ephyra harness:
- **Tauri:** Best case! Your Tauri backend is **already Rust** — Ephyra can drive the real Rust command handlers/state directly in-process (with `EPHYRA_COVERAGE_FILTER=your_tauri_crate` for full LLVM coverage!) while simulating multiple renderer tabs/windows and an explicit in-flight IPC message queue (allowing arbitrary reordering, drop, and renderer reload)!
- **Electron:** Spawn one persistent Node/Bun worker that imports the real Main-process services/IPC handlers AND the Renderer store/reducer, connected by an in-memory **controllable IPC bus** (`sendToMain`, `deliverMainToRenderer`, `dropMessage`, `reloadRenderer`, `closeWindow`). Validate traces via `conform_worker.mjs` (~2–10 ms/call).

### Tier 2 — Real Desktop Window Replay

1. **Electron — Playwright `_electron`:**
   ```ts
   import { _electron as electron, test, expect } from '@playwright/test';

   const app = await electron.launch({
     args: ['dist/main.js'],
     env: {
       ...process.env,
       CONFORM_TRACE_PATH: tracePath,
       API_BASE_URL: faultProxyUrl,
     },
   });
   const win = await app.firstWindow();
   // Trigger native menu/main-process IPC via `app.evaluate(({ BrowserWindow }) => ...)`
   // Trigger DOM actions via `win.getByTestId(...)`
   // Fail loudly on any console error or renderer crash (`win.on('crash', ...)`)
   ```

2. **Tauri — `tauri-driver` (WebDriver) or Playwright CDP:**
   - On Linux/Windows: run `tauri-driver` (`cargo install tauri-driver`) with WebDriverIO or a lightweight WebDriver client driving the real Tauri binary with `CONFORM_TRACE_PATH` and `API_BASE_URL` env vars.
   - On macOS (`WKWebView` does not support `tauri-driver`): combine Tier 1 direct Rust Ephyra testing + WebView renderer Playwright replay (using `everystate-ephyra-web`) + macOS `XCUITest` shell verification (using `everystate-ephyra-macos`) for native menus, windows, file dialogs, and Dock lifecycle!

### Unified Trace Ordering Across Main + Renderer

Both Main and Renderer write into **one** JSONL stream (renderer sends trace entries over a debug-only IPC channel `__conform_log` to Main, which appends sequentially under one lock). That guarantees total ordering at commit points so `everystate conform` stays deterministic with `-hidden 0`!
