---- MODULE WebCartSync ----
\* Worked Web App example: Two-tab SPA with async fetch + AbortController/epoch guard,
\* BroadcastChannel cross-tab sync, offline mode, and F5 tab reload from localStorage.
\*
\* Action -> Code mapping:
\*   UserEdit(t)         -> CartStore.addItem() [before fetch resolves]
\*   DeliverResponse(t,e)-> CartStore fetch().then() commit [after await]
\*   BroadcastSync(t)    -> BroadcastChannel('cart').onmessage handler
\*   GoOffline / GoOnline-> window offline / online event handlers
\*   ReloadTab(t)        -> Browser F5 reload hydrating from localStorage
EXTENDS Naturals

CONSTANTS
  Tabs,               \* e.g. {"t1", "t2"}
  GuardStaleResponse, \* TRUE = AbortController / epoch check drops stale responses; FALSE = broken mutation
  MaxEdits            \* finite bound on edits (e.g. 2)

VARIABLES
  serverVer,          \* authoritative server cart version
  persistedVer,       \* latest committed version stored in localStorage
  tabVer,             \* [Tabs -> 0..MaxEdits] rendered version in each tab
  tabEpoch,           \* [Tabs -> 0..MaxEdits] latest request epoch sent by each tab
  maxSeen,            \* [Tabs -> 0..MaxEdits] highest version ever rendered in each tab
  inFlight,           \* [Tabs -> SUBSET (1..MaxEdits)] outstanding fetch responses per tab
  online              \* browser network connectivity

vars == <<serverVer, persistedVer, tabVer, tabEpoch, maxSeen, inFlight, online>>

Init ==
  /\ serverVer = 0
  /\ persistedVer = 0
  /\ tabVer = [t \in Tabs |-> 0]
  /\ tabEpoch = [t \in Tabs |-> 0]
  /\ maxSeen = [t \in Tabs |-> 0]
  /\ inFlight = [t \in Tabs |-> {}]
  /\ online = TRUE

\* User submits an edit in tab `t`; spawns an async HTTP request for next version.
UserEdit(t) ==
  /\ online
  /\ serverVer < MaxEdits
  /\ LET next == serverVer + 1 IN
       /\ serverVer' = next
       /\ tabEpoch' = [tabEpoch EXCEPT ![t] = next]
       /\ inFlight' = [inFlight EXCEPT ![t] = @ \cup {next}]
       /\ UNCHANGED <<persistedVer, tabVer, maxSeen, online>>

\* An in-flight fetch response `e` arrives at tab `t` (may arrive out of order!).
DeliverResponse(t, e) ==
  /\ e \in inFlight[t]
  /\ inFlight' = [inFlight EXCEPT ![t] = @ \ {e}]
  /\ IF GuardStaleResponse /\ e < tabEpoch[t] THEN
       UNCHANGED <<serverVer, persistedVer, tabVer, tabEpoch, maxSeen, online>>
     ELSE
       /\ tabVer' = [tabVer EXCEPT ![t] = e]
       /\ persistedVer' = IF e > persistedVer THEN e ELSE persistedVer
       /\ maxSeen' = [maxSeen EXCEPT ![t] = IF e > @ THEN e ELSE @]
       /\ UNCHANGED <<serverVer, tabEpoch, online>>

\* BroadcastChannel propagates a newer committed version from `src` to another tab `dst`.
BroadcastSync(src, dst) ==
  /\ src /= dst
  /\ tabVer[src] > tabVer[dst]
  /\ tabVer' = [tabVer EXCEPT ![dst] = tabVer[src]]
  /\ maxSeen' = [maxSeen EXCEPT ![dst] = IF tabVer[src] > @ THEN tabVer[src] ELSE @]
  /\ tabEpoch' = [tabEpoch EXCEPT ![dst] = IF tabVer[src] > @ THEN tabVer[src] ELSE @]
  /\ UNCHANGED <<serverVer, persistedVer, inFlight, online>>

GoOffline ==
  /\ online
  /\ online' = FALSE
  /\ UNCHANGED <<serverVer, persistedVer, tabVer, tabEpoch, maxSeen, inFlight>>

GoOnline ==
  /\ ~online
  /\ online' = TRUE
  /\ UNCHANGED <<serverVer, persistedVer, tabVer, tabEpoch, maxSeen, inFlight>>

\* User refreshes tab `t` (cancels in-flight fetches in that tab and hydrates from localStorage).
ReloadTab(t) ==
  /\ inFlight[t] = {} \/ ~online
  /\ inFlight' = [inFlight EXCEPT ![t] = {}]
  /\ tabVer' = [tabVer EXCEPT ![t] = persistedVer]
  /\ tabEpoch' = [tabEpoch EXCEPT ![t] = persistedVer]
  /\ maxSeen' = [maxSeen EXCEPT ![t] = IF persistedVer > @ THEN persistedVer ELSE @]
  /\ UNCHANGED <<serverVer, persistedVer, online>>

Next ==
  \/ \E t \in Tabs : UserEdit(t)
  \/ \E t \in Tabs, e \in 1..MaxEdits : DeliverResponse(t, e)
  \/ \E s, d \in Tabs : BroadcastSync(s, d)
  \/ GoOffline
  \/ GoOnline
  \/ \E t \in Tabs : ReloadTab(t)

\* Weak fairness on response delivery and cross-tab sync guarantees convergence.
Spec ==
  /\ Init
  /\ [][Next]_vars
  /\ \A t \in Tabs : WF_vars(\E e \in inFlight[t] : DeliverResponse(t, e))
  /\ \A s \in Tabs : \A d \in Tabs : WF_vars(BroadcastSync(s, d))

TypeOK ==
  /\ serverVer \in 0..MaxEdits
  /\ persistedVer \in 0..MaxEdits
  /\ tabVer \in [Tabs -> 0..MaxEdits]
  /\ tabEpoch \in [Tabs -> 0..MaxEdits]
  /\ maxSeen \in [Tabs -> 0..MaxEdits]
  /\ inFlight \in [Tabs -> SUBSET (1..MaxEdits)]
  /\ online \in BOOLEAN

\* Core safety promise: a stale out-of-order fetch response must NEVER regress a tab's UI!
NoStaleOverwrite == \A t \in Tabs : tabVer[t] >= maxSeen[t]

\* Core liveness promise: all outstanding fetches eventually drain (no stuck spinners).
InFlightDrains == (\E t \in Tabs : inFlight[t] /= {}) ~> (\A t \in Tabs : inFlight[t] = {})
====
