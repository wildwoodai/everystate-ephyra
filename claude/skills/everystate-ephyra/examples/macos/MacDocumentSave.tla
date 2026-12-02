---- MODULE MacDocumentSave ----
\* Worked macOS Desktop example: AppKit / SwiftUI macOS NSDocument app with
\* menu bar / keyboard shortcut re-entrancy (`Cmd+S`, `Cmd+W`), window-modal save sheet,
\* NSFilePresenter external edit / iCloud conflict, and async save completion.
\*
\* Action -> Code mapping:
\*   EditDoc               -> DocumentViewModel.applyEdit() / NSTextView change
\*   MenuCmdSaveStart      -> File > Save (Cmd+S) validateMenuItem + async save() start
\*   SaveComplete          -> Async disk write completion handler
\*   MenuCmdClose          -> File > Close (Cmd+W) / windowShouldClose
\*   SheetSaveAndClose     -> Close confirmation sheet "Save" button
\*   SheetDiscardAndClose  -> Close confirmation sheet "Don't Save" button
\*   SheetCancel           -> Close confirmation sheet "Cancel" / Escape
\*   ExternalFileModified  -> NSFilePresenter.presentedItemDidChange()
\*   ResolveConflictReload -> User resolves external conflict by reloading
\*   ReopenWindow          -> Dock icon click / File > Open recent
EXTENDS Naturals

CONSTANTS
  GuardMenuDuringSheet,  \* TRUE = NSMenuItemValidation blocks Cmd+S while sheet/save active; FALSE = broken
  GuardExternalConflict, \* TRUE = blocks blind overwrite when NSFilePresenter saw external edit; FALSE = broken
  MaxOps                 \* finite operation bound (e.g. 3)

VARIABLES
  winState,          \* "open" | "sheetOpen" | "closed"
  docDirty,          \* unsaved edits exist in memory
  saving,            \* async disk write in progress
  closeAfterSave,    \* user chose "Save & Close" from sheet
  externalConflict,  \* external process / iCloud modified file on disk
  ops                \* bounded user/external op counter

vars == <<winState, docDirty, saving, closeAfterSave, externalConflict, ops>>

Init ==
  /\ winState = "open"
  /\ docDirty = FALSE
  /\ saving = FALSE
  /\ closeAfterSave = FALSE
  /\ externalConflict = FALSE
  /\ ops = 0

EditDoc ==
  /\ winState = "open"
  /\ ~saving
  /\ ops < MaxOps
  /\ docDirty' = TRUE
  /\ ops' = ops + 1
  /\ UNCHANGED <<winState, saving, closeAfterSave, externalConflict>>

\* User presses Cmd+S or clicks File > Save in the macOS Menu Bar.
MenuCmdSaveStart ==
  /\ winState /= "closed"
  /\ ~saving
  /\ docDirty
  /\ ops < MaxOps
  /\ (GuardMenuDuringSheet => winState = "open")
  /\ (GuardExternalConflict => ~externalConflict)
  /\ saving' = TRUE
  /\ ops' = ops + 1
  /\ UNCHANGED <<winState, docDirty, closeAfterSave, externalConflict>>

\* Async disk write completes.
SaveComplete ==
  /\ saving
  /\ saving' = FALSE
  /\ docDirty' = FALSE
  /\ winState' = IF closeAfterSave THEN "closed" ELSE winState
  /\ closeAfterSave' = FALSE
  /\ UNCHANGED <<externalConflict, ops>>

\* User presses Cmd+W or clicks red traffic-light close button.
MenuCmdClose ==
  /\ winState = "open"
  /\ ~saving
  /\ IF docDirty THEN
       winState' = "sheetOpen"
     ELSE
       winState' = "closed"
  /\ UNCHANGED <<docDirty, saving, closeAfterSave, externalConflict, ops>>

SheetSaveAndClose ==
  /\ winState = "sheetOpen"
  /\ ~saving
  /\ (GuardExternalConflict => ~externalConflict)
  /\ winState' = "open"
  /\ saving' = TRUE
  /\ closeAfterSave' = TRUE
  /\ UNCHANGED <<docDirty, externalConflict, ops>>

SheetDiscardAndClose ==
  /\ winState = "sheetOpen"
  /\ ~saving
  /\ winState' = "closed"
  /\ docDirty' = FALSE
  /\ UNCHANGED <<saving, closeAfterSave, externalConflict, ops>>

SheetCancel ==
  /\ winState = "sheetOpen"
  /\ winState' = "open"
  /\ UNCHANGED <<docDirty, saving, closeAfterSave, externalConflict, ops>>

\* External editor or iCloud modifies the underlying file on disk.
ExternalFileModified ==
  /\ ~saving
  /\ ~externalConflict
  /\ ops < MaxOps
  /\ externalConflict' = TRUE
  /\ ops' = ops + 1
  /\ UNCHANGED <<winState, docDirty, saving, closeAfterSave>>

ResolveConflictReload ==
  /\ winState = "open"
  /\ ~saving
  /\ externalConflict
  /\ externalConflict' = FALSE
  /\ docDirty' = FALSE
  /\ UNCHANGED <<winState, saving, closeAfterSave, ops>>

ReopenWindow ==
  /\ winState = "closed"
  /\ winState' = "open"
  /\ UNCHANGED <<docDirty, saving, closeAfterSave, externalConflict, ops>>

Next ==
  \/ EditDoc
  \/ MenuCmdSaveStart
  \/ SaveComplete
  \/ MenuCmdClose
  \/ SheetSaveAndClose
  \/ SheetDiscardAndClose
  \/ SheetCancel
  \/ ExternalFileModified
  \/ ResolveConflictReload
  \/ ReopenWindow

Spec ==
  /\ Init
  /\ [][Next]_vars
  /\ WF_vars(SaveComplete)

TypeOK ==
  /\ winState \in {"open", "sheetOpen", "closed"}
  /\ docDirty \in BOOLEAN
  /\ saving \in BOOLEAN
  /\ closeAfterSave \in BOOLEAN
  /\ externalConflict \in BOOLEAN
  /\ ops \in 0..MaxOps

\* Core macOS desktop promises:
NoMenuSaveDuringSheet == ~(winState = "sheetOpen" /\ saving)
NoBlindOverwriteOnConflict == ~(saving /\ externalConflict)
NoCloseWhileSaving == (winState = "closed") => ~saving

\* Liveness: an in-progress save always completes.
SaveAlwaysCompletes == saving ~> ~saving
====
