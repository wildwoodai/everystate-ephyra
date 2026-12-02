---- MODULE SpecOracle ----
\* Worked core example: idempotent charge/job service with retries and lost replies.
\* Verify with `everystate -workers auto -json SpecOracle.tla` and `ephyra_conform_harness.rs`.
EXTENDS Naturals

CONSTANTS
  Idempotent,   \* TRUE = server deduplicates request key; FALSE = broken mutation
  MaxSends      \* upper bound on client send attempts

VARIABLES
  sent,         \* total requests sent by client
  inFlight,     \* requests in flight toward server
  charges,      \* times card/job was actually executed
  seen,         \* whether server has persisted the idempotency key
  replies,      \* replies in flight toward client
  confirmed     \* whether client received confirmation

vars == <<sent, inFlight, charges, seen, replies, confirmed>>

Init ==
  /\ sent = 0
  /\ inFlight = 0
  /\ charges = 0
  /\ seen = FALSE
  /\ replies = 0
  /\ confirmed = FALSE

\* Client sends initial request or retries after timeout.
Send ==
  /\ ~confirmed
  /\ sent < MaxSends
  /\ sent' = sent + 1
  /\ inFlight' = inFlight + 1
  /\ UNCHANGED <<charges, seen, replies, confirmed>>

\* Server processes one in-flight request.
Handle ==
  /\ inFlight > 0
  /\ inFlight' = inFlight - 1
  /\ charges' = IF Idempotent /\ seen THEN charges ELSE charges + 1
  /\ seen' = TRUE
  /\ replies' = replies + 1
  /\ UNCHANGED <<sent, confirmed>>

\* Network drops a reply (keeps at least one path to progress for liveness).
LoseReply ==
  /\ replies > 0
  /\ (sent < MaxSends \/ inFlight + replies > 1)
  /\ replies' = replies - 1
  /\ UNCHANGED <<sent, inFlight, charges, seen, confirmed>>

\* Client receives a reply and marks the charge confirmed.
Receive ==
  /\ replies > 0
  /\ replies' = replies - 1
  /\ confirmed' = TRUE
  /\ UNCHANGED <<sent, inFlight, charges, seen>>

Next == Send \/ Handle \/ LoseReply \/ Receive

Spec ==
  /\ Init
  /\ [][Next]_vars
  /\ WF_vars(Send)
  /\ WF_vars(Handle)
  /\ WF_vars(Receive)

TypeOK ==
  /\ sent \in 0..MaxSends
  /\ inFlight \in 0..MaxSends
  /\ charges \in 0..MaxSends
  /\ seen \in BOOLEAN
  /\ replies \in 0..MaxSends
  /\ confirmed \in BOOLEAN

ChargedAtMostOnce == charges <= 1
EventuallyConfirmed == <>confirmed
====
