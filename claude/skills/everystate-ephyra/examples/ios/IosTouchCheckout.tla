---- MODULE IosTouchCheckout ----
\* Upgraded iOS touch-app example: SwiftUI/UIKit Checkout screen with
\* rapid double-tap, interactive edge-swipe gesture interruption,
\* @MainActor async suspension (await), decoupled backend in-flight payment
\* across OSKillAndRelaunch (jetsam), and spinner liveness.
\*
\* Action -> Code mapping:
\*   TapCheckout           -> CartView.checkoutButton.action
\*   TapPay                -> CheckoutViewModel.tapPay() [before await]
\*   PaySucceed / PayFail  -> CheckoutViewModel.tapPay() [resume after await]
\*   BackendFinishAfterKill-> Server commits charge after client was jetsam-killed
\*   BeginSwipeBack        -> InteractivePopGesture.began
\*   CompleteSwipeBack     -> InteractivePopGesture.ended
\*   CancelSwipeBack       -> InteractivePopGesture.cancelled
\*   EnterBackground       -> ScenePhase.background handler
\*   EnterForeground       -> ScenePhase.active handler
\*   OSKillAndRelaunch     -> App.init() cold state restoration
EXTENDS Naturals

CONSTANTS
  GuardTap,                 \* TRUE = @MainActor synchronously blocks re-entrant TapPay
  ResetGestureOnInterrupt,  \* TRUE = backgrounding cancels any in-progress touch gesture
  IdempotentBackend,        \* TRUE = payment endpoint deduplicates order key across OS kill/relaunch
  MaxTaps                   \* finite bound on tap attempts (e.g. 3)

VARIABLES
  screen,         \* "Cart" | "Checkout" | "Receipt"
  gesture,        \* "idle" | "swipingBack"
  submitting,     \* @MainActor UI spinner / button-disabled flag
  clientInFlight, \* active async payment Tasks attached to current app process
  serverInFlight, \* requests currently executing on backend (survive OSKillAndRelaunch!)
  serverPaid,     \* whether backend has already committed the order charge
  charges,        \* total backend charges executed
  persistedPaid,  \* local persisted receipt (SwiftData / CoreData / Keychain)
  lifecycle,      \* "active" | "background"
  taps            \* total TapPay attempts

vars == <<screen, gesture, submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, lifecycle, taps>>

Init ==
  /\ screen = "Cart"
  /\ gesture = "idle"
  /\ submitting = FALSE
  /\ clientInFlight = 0
  /\ serverInFlight = 0
  /\ serverPaid = FALSE
  /\ charges = 0
  /\ persistedPaid = FALSE
  /\ lifecycle = "active"
  /\ taps = 0

TapCheckout ==
  /\ lifecycle = "active"
  /\ screen = "Cart"
  /\ gesture = "idle"
  /\ screen' = "Checkout"
  /\ UNCHANGED <<gesture, submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, lifecycle, taps>>

\* User taps Pay (before first `await` suspension point on @MainActor).
TapPay ==
  /\ lifecycle = "active"
  /\ screen = "Checkout"
  /\ gesture = "idle"
  /\ taps < MaxTaps
  /\ ~persistedPaid
  /\ (GuardTap => ~submitting)
  /\ taps' = taps + 1
  /\ clientInFlight' = clientInFlight + 1
  /\ serverInFlight' = serverInFlight + 1
  /\ submitting' = TRUE
  /\ UNCHANGED <<screen, gesture, serverPaid, charges, persistedPaid, lifecycle>>

\* Backend commits charge and client resumes after `await`.
PaySucceed ==
  /\ clientInFlight > 0
  /\ serverInFlight > 0
  /\ clientInFlight' = clientInFlight - 1
  /\ serverInFlight' = serverInFlight - 1
  /\ charges' = IF IdempotentBackend /\ serverPaid THEN charges ELSE charges + 1
  /\ serverPaid' = TRUE
  /\ persistedPaid' = TRUE
  /\ submitting' = (clientInFlight > 1)
  /\ screen' = IF lifecycle = "active" /\ screen = "Checkout" THEN "Receipt" ELSE screen
  /\ gesture' = IF lifecycle = "active" /\ screen = "Checkout" THEN "idle" ELSE gesture
  /\ UNCHANGED <<lifecycle, taps>>

\* Async payment Task resumes after `await` with network/card error (backend did not charge).
PayFail ==
  /\ clientInFlight > 0
  /\ serverInFlight > 0
  /\ clientInFlight' = clientInFlight - 1
  /\ serverInFlight' = serverInFlight - 1
  /\ submitting' = (clientInFlight > 1)
  /\ UNCHANGED <<screen, gesture, serverPaid, charges, persistedPaid, lifecycle, taps>>

\* Orphaned server request finishes after iOS killed the client (client never got the response!).
BackendFinishAfterKill ==
  /\ serverInFlight > clientInFlight
  /\ serverInFlight' = serverInFlight - 1
  /\ charges' = IF IdempotentBackend /\ serverPaid THEN charges ELSE charges + 1
  /\ serverPaid' = TRUE
  /\ UNCHANGED <<screen, gesture, submitting, clientInFlight, persistedPaid, lifecycle, taps>>

BeginSwipeBack ==
  /\ lifecycle = "active"
  /\ screen = "Checkout"
  /\ gesture = "idle"
  /\ ~submitting
  /\ gesture' = "swipingBack"
  /\ UNCHANGED <<screen, submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, lifecycle, taps>>

CompleteSwipeBack ==
  /\ lifecycle = "active"
  /\ screen = "Checkout"
  /\ gesture = "swipingBack"
  /\ screen' = "Cart"
  /\ gesture' = "idle"
  /\ UNCHANGED <<submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, lifecycle, taps>>

CancelSwipeBack ==
  /\ lifecycle = "active"
  /\ gesture = "swipingBack"
  /\ gesture' = "idle"
  /\ UNCHANGED <<screen, submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, lifecycle, taps>>

EnterBackground ==
  /\ lifecycle = "active"
  /\ lifecycle' = "background"
  /\ gesture' = IF ResetGestureOnInterrupt THEN "idle" ELSE gesture
  /\ UNCHANGED <<screen, submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, taps>>

EnterForeground ==
  /\ lifecycle = "background"
  /\ lifecycle' = "active"
  /\ screen' = IF persistedPaid THEN "Receipt" ELSE screen
  /\ UNCHANGED <<gesture, submitting, clientInFlight, serverInFlight, serverPaid, charges, persistedPaid, taps>>

\* iOS terminates app (jetsam) and cold-relaunches it; volatile RAM resets, but `serverInFlight` survives!
OSKillAndRelaunch ==
  /\ lifecycle = "background"
  /\ lifecycle' = "active"
  /\ screen' = IF persistedPaid THEN "Receipt" ELSE "Cart"
  /\ gesture' = "idle"
  /\ submitting' = FALSE
  /\ clientInFlight' = 0
  /\ UNCHANGED <<serverInFlight, serverPaid, charges, persistedPaid, taps>>

Next ==
  \/ TapCheckout
  \/ TapPay
  \/ PaySucceed
  \/ PayFail
  \/ BackendFinishAfterKill
  \/ BeginSwipeBack
  \/ CompleteSwipeBack
  \/ CancelSwipeBack
  \/ EnterBackground
  \/ EnterForeground
  \/ OSKillAndRelaunch

\* Weak fairness on async completion ensures the UI spinner never wedges forever.
Spec ==
  /\ Init
  /\ [][Next]_vars
  /\ WF_vars(PaySucceed \/ PayFail)

TypeOK ==
  /\ screen \in {"Cart", "Checkout", "Receipt"}
  /\ gesture \in {"idle", "swipingBack"}
  /\ submitting \in BOOLEAN
  /\ clientInFlight \in 0..MaxTaps
  /\ serverInFlight \in 0..MaxTaps
  /\ serverPaid \in BOOLEAN
  /\ charges \in 0..MaxTaps
  /\ persistedPaid \in BOOLEAN
  /\ lifecycle \in {"active", "background"}
  /\ taps \in 0..MaxTaps

\* Core safety promises:
NoDuplicateClientSubmit == clientInFlight <= 1
ChargedAtMostOnce == charges <= 1
NoWedgedGesture == (lifecycle /= "active") => (gesture = "idle")
ReceiptConsistent == (screen = "Receipt") => (charges = 1 /\ persistedPaid)

\* Core liveness promise: an active submitting spinner must eventually clear.
SpinnerResolves == submitting ~> ~submitting
====
