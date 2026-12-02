---
name: everystate-ephyra-windows
argument-hint: "[what to check, e.g. autosave while the file is locked]"
description: Use when a Windows desktop app (WinUI 3, WPF, WinForms, Win32/C++, Qt, or Electron/Tauri on Windows) needs real bugs found or a risky change verified, especially DispatcherQueue/STA re-entrancy and async void, ERROR_SHARING_VIOLATION file locks from antivirus or indexers, modal z-order deadlocks, DPI scaling, MSIX/updater races, or path edge cases; or when FlaUI UI Automation should replay a model-checked race. Uses everystate (TLA+), Ephyra and FlaUI.
---

# Windows Desktop App Testing (everystate + Ephyra)

Verify native Windows desktop apps (WinUI 3, WPF, WinForms, C++/Win32, Qt) and Windows
Electron/Tauri hosts using the **Two-Tier Windows Architecture** backed by the core
closed-loop workflow in [everystate-ephyra](../everystate-ephyra/SKILL.md).

> **Electron or Tauri app on Windows?** Also load
> [cross-platform-desktop-ipc.md](../everystate-ephyra/references/cross-platform-desktop-ipc.md)
> for dual-process IPC concurrency, Playwright `_electron`, and `tauri-driver` WebDriver replay.

## Shared References & Windows Examples (Load On Demand)

- **Core engine, E2E, security & repo contract:**
  [everystate-reference.md](../everystate-ephyra/references/everystate-reference.md),
  [ephyra-reference.md](../everystate-ephyra/references/ephyra-reference.md),
  [integration-patterns.md](../everystate-ephyra/references/integration-patterns.md),
  [e2e-and-security-testing.md](../everystate-ephyra/references/e2e-and-security-testing.md),
  [VERIFICATION.md template](../everystate-ephyra/templates/VERIFICATION.md)
- **Windows Worked Examples:**
  [WinDocumentSave.tla](../everystate-ephyra/examples/windows/WinDocumentSave.tla),
  [WinDocumentSave.cfg](../everystate-ephyra/examples/windows/WinDocumentSave.cfg),
  [WinDocumentSaveBroken.cfg](../everystate-ephyra/examples/windows/WinDocumentSaveBroken.cfg),
  [ConformObserver.cs](../everystate-ephyra/examples/windows/ConformObserver.cs),
  [FlaUIScriptRunnerTests.cs](../everystate-ephyra/examples/windows/FlaUIScriptRunnerTests.cs)
- **Scripts (in the core skill's `scripts/`):**
  [check_env.py](../everystate-ephyra/scripts/check_env.py),
  [fault_proxy.py](../everystate-ephyra/scripts/fault_proxy.py),
  [trace_to_seed.py](../everystate-ephyra/scripts/trace_to_seed.py),
  [run_verification_gate.py](../everystate-ephyra/scripts/run_verification_gate.py)

---

## Step 0: Windows Preflight

```sh
python3 "${CLAUDE_SKILL_DIR}/../everystate-ephyra/scripts/check_env.py" --platform windows
```

*(Note: Tier 1 TLA+ checking and platform-neutral `.NET`/Rust core testing work on macOS, Linux, and Windows; Tier 2 Windows UI Automation (`FlaUI` / `WinAppDriver`) requires a Windows host or Windows CI runner. `run_verification_gate.py` uses `SPEC=PATH` syntax so Windows `C:\...` drive paths never collide.)*

---

## 1. High-Risk Windows Desktop Failure Taxonomy (Phase 1 Promise Inventory)

| Failure Class | Concrete Windows Bug Examples | Primary Catcher |
|---|---|---|
| **`DispatcherQueue` / `async void` / STA Re-Entrancy** | `async void OnSaveClick` suspends at `await`, second `Ctrl+S` or `DispatcherTimer` autosave re-enters concurrently; calling `.Result`/`.Wait()` on UI thread causes classic `SynchronizationContext` deadlock; modal `ShowDialog()` / `DoEvents()` pumps Win32 messages mid-mutation | Split every `await` in TLA+ / PlusCal (`WinDocumentSave.tla`) + Tier 1 deterministic `SynchronizationContext` |
| **Win32 File Locking (`ERROR_SHARING_VIOLATION`)** | Windows Defender, Search Indexer, OneDrive, or a second save handle locks target file (`0x80070020`) during autosave/save -> crashes or truncates file instead of atomic temp-file + `ReplaceFile` retry | TLA+ `IndexerAcquireLock`/`IndexerReleaseLock` + `NoCorruptedFile` + Tier 2 `FileShare.None` lock injection |
| **Modal Owner-Window & Z-Order Deadlocks** | Opening a `ContentDialog` while another `ContentDialog` is open (WinUI throws `COMException`!); WPF/WinForms modal dialog missing `Owner` hides behind main window leaving main window permanently disabled | TLA+ `uiState \in {"idle", "saving", "modalOpen"}` + Tier 2 FlaUI UIA3 responsiveness & modal checks |
| **Windows Path, Encoding & Filesystem Hazards** | `MAX_PATH` (>260 chars without `\\?\`), reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`), trailing dots/spaces, case-insensitive filename collisions, UNC paths (`\\server\share`), UTF-16 surrogate pairs | Ephyra Windows-path valid-by-construction & edge generators + round-trip / crash oracles |
| **Registry / `%APPDATA%` / MSIX Persistence & Crash Recovery** | Process killed (`TerminateProcess`) or system reboot (`WM_QUERYENDSESSION`) mid-write -> corrupt JSON/SQLite/Registry config; MSIX packaged app virtualized filesystem path confusion | TLA+ `ProcessCrashAndRecover` + Tier 1/2 kill & relaunch restoration oracle |
| **Per-Monitor DPI, High Contrast & Native Handles** | Dragging window across 100% <-> 200% DPI monitors (`WM_DPICHANGED`) clips primary buttons; Windows High Contrast hides controls; GDI/USER/HWND handle leaks in Win32/C++ | Tier 2 FlaUI bounding-box/off-screen check + Application Verifier / PerfMon handle count invariant |

---

## 2. Two-Tier Windows Desktop Architecture

```text
                    ┌──────────────────────────────────────────┐
                    │ formal/WinDoc.tla + .cfg + Broken.cfg    │
                    │ everystate -workers auto (safety+live)   │
                    └────────────────────┬─────────────────────┘
                                         │
          ┌──────────────────────────────┴──────────────────────────────┐
          ▼                                                             ▼
┌───────────────────────────────────────┐    ┌─────────────────────────────────────────┐
│ TIER 1: Fast Headless .NET/C++ Worker │    │ TIER 2: Real Windows UI (`FlaUI` UIA3)  │
│ (1,000–50,000 traces/min, zero flake) │    │ (10–200 traces + shrunk repro replays)  │
│                                       │    │                                         │
│ Ephyra (Rust) ──stdin/stdout JSONL──► │    │ Canonical JSON (`trace_to_seed.py`)     │
│ Persistent `dotnet` (or ASan C++      │    │   ──► `FlaUIScriptRunnerTests.cs`       │
│ child process) worker driving real    │    │       (UIA3 AutomationId, Ctrl+S/Alt+F4,│
│ ViewModel / Commands / SaveService    │    │        real Win32 `FileShare.None` lock │
│ with deterministic SyncContext &      │    │        injection, `fault_proxy.py`,     │
│ virtual filesystem fault injection    │    │        Application Verifier / MSVC ASan)│
│   ──► `everystate conform`            │    │   ──► `ConformObserver.cs` JSONL        │
│   ──► `coverlet` / LLVM coverage loop │    │   ──► `everystate conform -json`        │
└───────────────────────────────────────┘    └─────────────────────────────────────────┘
```

### Tier 1 — Headless `.NET` / C++ Worker + Coverage Feedback
- **C# (WinUI 3 / WPF / WinForms):** Keep ViewModels, `ICommand` handlers, and file/sync services in a platform-neutral `.NET` class library (`net8.0` / `net9.0`). Drive it from Ephyra via a persistent `dotnet` stdio JSONL worker with a **single-threaded deterministic `SynchronizationContext`** and a virtual filesystem that injects `IOException` (`HResult = 0x80070020` / `ERROR_SHARING_VIOLATION`).
  - **Bridge 3 (.NET Coverage):** Run under `dotnet test --collect:"XPlat Code Coverage"` (`coverlet`) and feed uncovered `catch (IOException)` / cancellation / retry branches back into `<Spec>.tla` and Ephyra.
- **C++ (Win32 / Qt):** Compile the headless worker with MSVC `/fsanitize=address` (or Clang ASan/UBSan) and **always isolate it as a child process** so access violations (`0xC0000005`) become clean shrinkable Ephyra failures (`ephyra::signature("cpp-access-violation")`).

### Tier 2 — Real Windows UI Automation (`FlaUI` UIA3) + `fault_proxy.py`
1. **Instrument with [`ConformObserver.cs`](../everystate-ephyra/examples/windows/ConformObserver.cs)** (`[Conditional("DEBUG")]` — zero Release overhead, thread-safe lock, `Debug.Fail` on `null`/floats). Set stable `AutomationProperties.AutomationId` on all WinUI/WPF controls.
2. **Export canonical scripts & replay with [`FlaUIScriptRunnerTests.cs`](../everystate-ephyra/examples/windows/FlaUIScriptRunnerTests.cs):**
   ```sh
   python3 "${CLAUDE_SKILL_DIR}/../everystate-ephyra/scripts/trace_to_seed.py" ce.json \
     --spec-name WinDocumentSave --csharp-enum DesktopOp --out-json C:\temp\win_script.json
   ```
   - Prefer **FlaUI (`FlaUI.UIA3`)** over legacy `WinAppDriver` (actively maintained, zero external server daemon, direct C# xUnit integration).
   - Inject real **Win32 sharing locks** directly from the test (`new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None)`) to prove atomic `ReplaceFile` retry actually survives Windows Defender / Search Indexer locks!
   - Drive network/API steps deterministically via [`fault_proxy.py`](../everystate-ephyra/scripts/fault_proxy.py).
   - **Fail loudly (`Assert.Fail`)** on any unmapped TLA+ action.
3. **Windows Environment Matrix (Run top shrunk scripts across):**
   - **DPI Scaling:** 100% vs. 150%/200% scale (assert primary buttons remain within window bounds and invocable via UIA3).
   - **Win32 Handle & Heap Checks:** Enable **Application Verifier** (`appverif` — Heaps, Handles, Locks) for C++/Win32 apps and assert GDI/USER handle count stays bounded across repeated open/close cycles.
   - **Hard Process Kill:** `app.Kill()` mid-session -> relaunch -> verify atomic recovery & zero config corruption.
   - **Unprivileged vs. Standard User + Non-ASCII / Long Paths:** Test user profiles with spaces, Unicode (`C:\Users\Jörg\...`), and deep paths.
4. **Run all 4 mandatory gates** via `run_verification_gate.py` (using `SPEC=PATH` syntax, e.g. `--broken-cfg formal\WinDoc.tla=formal\WinDocBroken.cfg`).

---

## 3. Full-Stack E2E, Security, Convergence & Windows Pitfalls

- **Risk Tiers & `VERIFICATION.md`:** Select **`Quick` / `Standard` / `Deep`** from repo-local `VERIFICATION.md` (installers/MSIX, auto-updater, file locks, auth, IPC -> `Deep`).
- **Tier 2.5 Visual & Release-Bundle E2E:** Inspect `FlaUIScriptRunnerTests.cs` `Capture.Element` screenshots across 100% and 150–200% DPI scaling, use `fault_proxy.py --upstream` for real backends, and smoke-test the uninstrumented Release/MSIX binary (see [e2e-and-security-testing.md](../everystate-ephyra/references/e2e-and-security-testing.md)).
- **Security Layer (`Deep` mode):** Fuzz Windows path traversal (`..\`), NTFS Alternate Data Streams (`file.txt:ads`), reserved names (`CON`/`NUL`/`COM1`), UNC paths (`\\host\share`), privilege/UAC boundaries, and unsafe IPC payloads.
- **Fresh-Context Audit & Convergence:** Dispatch the auditor in `Deep` mode with the Agent tool (`subagent_type` `everystate-ephyra:verification-auditor` as a plugin, `verification-auditor` as personal skills; fallback in the core skill's Phase 5), cap fix cycles at 3 (fix whole `async void` / file-sharing bug classes), archive confirmed bugs under `traces/incidents/`, and emit `--pr-summary`.
- **Never run FlaUI in a locked RDP/headless session** without an interactive desktop session (Windows UIA requires an active desktop; document as an **Environment** constraint if headless CI lacks one).
- **Avoid `async void` in handlers:** If your TLA+ spec or Ephyra catches an overlapping UI operation, check first for `async void` event handlers lacking re-entrancy guards or missing `CanExecute` updates!
- **Tier 1 PASS + Tier 2 `conform` exit `20`:** Usually indicates XAML binding not refreshing `IsEnabled`/`CanExecuteChanged`, WinUI `ContentDialog` double-show crash, or Win32 `FileShare` flag mismatch on real NTFS!
