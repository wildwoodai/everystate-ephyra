---- MODULE WinDocumentSave ----
\* Worked Windows Desktop example: WinUI 3 / WPF app with DispatcherQueue / async void
\* save re-entrancy, Win32 ERROR_SHARING_VIOLATION from antivirus/Search Indexer locks,
\* atomic ReplaceFile retry, modal owner-window dialogs, and process crash recovery.
\*
\* Action -> Code mapping:
\*   UserEdit               -> MainViewModel.OnTextChanged()
\*   ClickSaveOrCtrlS       -> SaveCommand.Execute() [before await]
\*   AutosaveTick           -> DispatcherTimer autosave tick
\*   IndexerAcquireLock     -> External Win32 handle lock (Defender/Indexer/OneDrive)
\*   IndexerReleaseLock     -> External Win32 handle closed
\*   WriteAttempt           -> File.Write / ReplaceFile completion on background thread
\*   OpenModalDialog        -> ContentDialog.ShowAsync() / Window.ShowDialog()
\*   CloseModalDialog       -> Dialog dismissed
\*   ProcessCrashAndRecover -> App restart from atomic temp/last-good file
EXTENDS Naturals

CONSTANTS
  GuardAsyncSave,     \* TRUE = serializes save + atomic ReplaceFile retry on sharing violation; FALSE = broken
  MaxOps              \* finite op bound (e.g. 3)

VARIABLES
  uiState,            \* "idle" | "saving" | "modalOpen"
  docDirty,           \* unsaved edits in memory
  saveTasks,          \* count of active overlapping save tasks (async void / autosave race!)
  indexerLocked,      \* external Win32 process holds sharing lock on target path
  corruptedWrite,     \* TRUE if overlapping writes or non-atomic write during sharing lock corrupted file
  ops                 \* bounded op counter

vars == <<uiState, docDirty, saveTasks, indexerLocked, corruptedWrite, ops>>

Init ==
  /\ uiState = "idle"
  /\ docDirty = FALSE
  /\ saveTasks = 0
  /\ indexerLocked = FALSE
  /\ corruptedWrite = FALSE
  /\ ops = 0

UserEdit ==
  /\ uiState = "idle"
  /\ ops < MaxOps
  /\ docDirty' = TRUE
  /\ ops' = ops + 1
  /\ UNCHANGED <<uiState, saveTasks, indexerLocked, corruptedWrite>>

\* User clicks Save or presses Ctrl+S on DispatcherQueue UI thread.
ClickSaveOrCtrlS ==
  /\ uiState /= "modalOpen"
  /\ docDirty
  /\ ops < MaxOps
  /\ (GuardAsyncSave => saveTasks = 0)
  /\ saveTasks' = saveTasks + 1
  /\ uiState' = "saving"
  /\ ops' = ops + 1
  /\ UNCHANGED <<docDirty, indexerLocked, corruptedWrite>>

\* Background DispatcherTimer fires autosave while user may already be saving!
AutosaveTick ==
  /\ docDirty
  /\ ops < MaxOps
  /\ (GuardAsyncSave => saveTasks = 0)
  /\ saveTasks' = saveTasks + 1
  /\ uiState' = IF uiState = "idle" THEN "saving" ELSE uiState
  /\ ops' = ops + 1
  /\ UNCHANGED <<docDirty, indexerLocked, corruptedWrite>>

IndexerAcquireLock ==
  /\ ~indexerLocked
  /\ ops < MaxOps
  /\ indexerLocked' = TRUE
  /\ ops' = ops + 1
  /\ UNCHANGED <<uiState, docDirty, saveTasks, corruptedWrite>>

IndexerReleaseLock ==
  /\ indexerLocked
  /\ indexerLocked' = FALSE
  /\ UNCHANGED <<uiState, docDirty, saveTasks, corruptedWrite, ops>>

\* In-flight save attempts to flush/commit the Win32 file.
WriteAttempt ==
  /\ saveTasks > 0
  /\ IF indexerLocked THEN
       IF GuardAsyncSave THEN
         \* Atomic ReplaceFile retry waits until indexer releases lock (no corruption).
         UNCHANGED <<uiState, docDirty, saveTasks, indexerLocked, corruptedWrite, ops>>
       ELSE
         \* Unprotected write hits ERROR_SHARING_VIOLATION and leaves truncated/corrupt file!
         /\ saveTasks' = saveTasks - 1
         /\ corruptedWrite' = TRUE
         /\ uiState' = IF saveTasks = 1 /\ uiState = "saving" THEN "idle" ELSE uiState
         /\ UNCHANGED <<docDirty, indexerLocked, ops>>
     ELSE
       /\ saveTasks' = saveTasks - 1
       /\ corruptedWrite' = IF saveTasks > 1 THEN TRUE ELSE corruptedWrite
       /\ docDirty' = FALSE
       /\ uiState' = IF saveTasks = 1 /\ uiState = "saving" THEN "idle" ELSE uiState
       /\ UNCHANGED <<indexerLocked, ops>>

OpenModalDialog ==
  /\ uiState = "idle"
  /\ uiState' = "modalOpen"
  /\ UNCHANGED <<docDirty, saveTasks, indexerLocked, corruptedWrite, ops>>

CloseModalDialog ==
  /\ uiState = "modalOpen"
  /\ uiState' = IF saveTasks > 0 THEN "saving" ELSE "idle"
  /\ UNCHANGED <<docDirty, saveTasks, indexerLocked, corruptedWrite, ops>>

ProcessCrashAndRecover ==
  /\ uiState /= "modalOpen"
  /\ saveTasks = 0
  /\ uiState' = "idle"
  /\ docDirty' = FALSE
  /\ UNCHANGED <<saveTasks, indexerLocked, corruptedWrite, ops>>

Next ==
  \/ UserEdit
  \/ ClickSaveOrCtrlS
  \/ AutosaveTick
  \/ IndexerAcquireLock
  \/ IndexerReleaseLock
  \/ WriteAttempt
  \/ OpenModalDialog
  \/ CloseModalDialog
  \/ ProcessCrashAndRecover

\* Weak fairness on indexer lock release and write completion guarantees save progress.
Spec ==
  /\ Init
  /\ [][Next]_vars
  /\ WF_vars(IndexerReleaseLock)
  /\ WF_vars(WriteAttempt)

TypeOK ==
  /\ uiState \in {"idle", "saving", "modalOpen"}
  /\ docDirty \in BOOLEAN
  /\ saveTasks \in 0..MaxOps
  /\ indexerLocked \in BOOLEAN
  /\ corruptedWrite \in BOOLEAN
  /\ ops \in 0..MaxOps

\* Core Windows desktop promises:
NoConcurrentWrites == saveTasks <= 1
NoCorruptedFile == ~corruptedWrite

\* Liveness: an in-progress save never stalls indefinitely behind transient indexer locks.
SaveEventuallyFinishes == (uiState = "saving") ~> (uiState /= "saving")
====
