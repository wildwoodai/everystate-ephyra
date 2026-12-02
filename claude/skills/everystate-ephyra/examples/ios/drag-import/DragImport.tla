---- MODULE DragImport ----
\* A touch editor: the user drags photos between cells while a photo import finishes in the background.
\* Promise: no photo is ever lost or duplicated, whatever order the touches, a system cancel and the
\* import's completion arrive in. Each action names the UIKit / app callback it stands for.
EXTENDS Naturals, FiniteSets

CONSTANTS
  N,            \* number of cells (3: two photos, one empty cell)
  FreshLayout,  \* TRUE: the import places its photo into the layout as it is when the import finishes
                \* FALSE: it writes back a copy of the layout taken when the import started
  SafeReturn    \* TRUE: a cancelled drag returns the photo to its cell only if that cell is still empty
                \* FALSE: it writes the photo back into its old cell unconditionally

ASSUME N >= 3

Cells == 1..N
Photos == {"a", "b", "new"}

VARIABLES
  layout,       \* the photo in each cell, "" for an empty cell
  held,         \* the photo under the user's finger, "" when no drag is in progress
  origin,       \* the cell the held photo came from, 0 when no drag is in progress
  import,       \* "idle", "running" or "done"
  snapshot      \* the layout the import read when it started

vars == <<layout, held, origin, import, snapshot>>

Init ==
  /\ layout = [c \in Cells |-> IF c = 1 THEN "a" ELSE IF c = 2 THEN "b" ELSE ""]
  /\ held = "" /\ origin = 0 /\ import = "idle" /\ snapshot = layout

\* importPhotos(): the user picks a photo; decoding starts on a background queue.
StartImport ==
  /\ import = "idle"
  /\ import' = "running" /\ snapshot' = layout
  /\ UNCHANGED <<layout, held, origin>>

\* Pan recognizer .began on a filled cell: the photo lifts out of its cell.
PickUp(c) ==
  /\ held = "" /\ layout[c] /= ""
  /\ held' = layout[c] /\ origin' = c /\ layout' = [layout EXCEPT ![c] = ""]
  /\ UNCHANGED <<import, snapshot>>

\* Pan recognizer .ended over an empty cell: the photo lands there.
Drop(c) ==
  /\ held /= "" /\ layout[c] = ""
  /\ layout' = [layout EXCEPT ![c] = held] /\ held' = "" /\ origin' = 0
  /\ UNCHANGED <<import, snapshot>>

\* Pan recognizer .cancelled (incoming call, Control Center, app backgrounded) or .ended over a
\* full cell: the photo goes back.
Return ==
  /\ held /= ""
  /\ LET dest == IF SafeReturn /\ layout[origin] /= ""
                   THEN CHOOSE c \in Cells : layout[c] = ""
                   ELSE origin
     IN layout' = [layout EXCEPT ![dest] = held]
  /\ held' = "" /\ origin' = 0
  /\ UNCHANGED <<import, snapshot>>

\* The import's completion handler runs on the main queue and places the new photo in a free cell.
FinishImport ==
  /\ import = "running"
  /\ LET base == IF FreshLayout THEN layout ELSE snapshot
     IN \E c \in {d \in Cells : base[d] = ""} : layout' = [base EXCEPT ![c] = "new"]
  /\ import' = "done"
  /\ UNCHANGED <<held, origin, snapshot>>

Next ==
  \/ StartImport \/ FinishImport \/ Return
  \/ \E c \in Cells : PickUp(c) \/ Drop(c)

Spec == Init /\ [][Next]_vars /\ WF_vars(FinishImport) /\ WF_vars(Return)

TypeOK ==
  /\ layout \in [Cells -> Photos \cup {""}]
  /\ held \in Photos \cup {""} /\ origin \in 0..N
  /\ import \in {"idle", "running", "done"}

Count(p) == Cardinality({c \in Cells : layout[c] = p}) + (IF held = p THEN 1 ELSE 0)
Expected == {"a", "b"} \cup (IF import = "done" THEN {"new"} ELSE {})

NoPhotoLostOrDuplicated == \A p \in Photos : Count(p) = IF p \in Expected THEN 1 ELSE 0

\* Liveness: a drag always ends, and an import always finishes.
DragsEnd == (held /= "") ~> (held = "")
ImportFinishes == (import = "running") ~> (import = "done")
====
