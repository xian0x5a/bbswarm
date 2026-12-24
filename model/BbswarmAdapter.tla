--------------------------- MODULE BbswarmAdapter ---------------------------
(* Single-member host delivery handshake model for bbswarm (M2 / H7).
   Covers:
   - Steer vs queue fallback (P5, P7, steer rejected at turn boundary)
   - isBlockedOnUserUI dialog holds (M5, P7)
   - Stop dropping unread steers and pausing the member (ST1, P7)
   - Failed turns preserving unread pings & respecting held user messages (FT-S2, M2)
   - Dual-store dispatching -> delivered crash recovery (M2, P7)
   - Detached background commands outliving a turn (DC-A, G6, P7)
   - EP1 checked strictly after P5 turn-end continuation (H3, EP1)
*)
EXTENDS Naturals

CONSTANTS
  MAX_PINGS,
  MAX_FAULTS,
  MAX_STOPS,
  MAX_DIALOGS,
  MAX_CRASHES,
  MAX_DETACHED,
  MUTANT_FAILED_DROPS_PING,   \* Mutant (m): unread ping on failed turn counts delivered
  MUTANT_EP1_EARLY_ARCHIVE    \* Mutant (q): EP1 archives before missed steer / buffered ping runs

VARIABLES
  ephemeral,        \* BOOLEAN: whether this member is ephemeral
  owes,             \* BOOLEAN: member currently owes an open share
  sentOpen,         \* BOOLEAN: member has an open Request it sent
  memberState,      \* "parked" | "running" | "paused" | "failed" | "retrying" | "ended"
  corePings,        \* 0..MAX_PINGS: pings buffered in the core store not yet handed to the host
  inFlightSteer,    \* "none" | "unread" | "read"
  dispatchingWake,  \* BOOLEAN: core store recorded a wake as 'dispatching' before calling the host (M2)
  dispatchBatch,    \* 0..MAX_PINGS: pings carried by the in-progress dispatching wake
  hostCommittedWake,\* BOOLEAN: whether the host committed the dispatching wake before any crash
  hostRun,          \* "idle" | "running"
  runPromptPings,   \* 0..MAX_PINGS: pings carried by the currently running turn's prompt
  hostBlockedOnUI,  \* BOOLEAN: isBlockedOnUserUI (approval/question/secret/link dialog, M5)
  hostDetachedCmd,  \* BOOLEAN: detached background command holding turn completion (DC-A)
  hostCoreQueued,   \* 0..MAX_PINGS: pings in a core-queued host message
  hostUserQueuedHeld,\* BOOLEAN: user message held behind a failed run (M2)
  pingsSent,        \* 0..MAX_PINGS: total pings generated
  pingsDelivered,   \* 0..MAX_PINGS: pings genuinely processed by member
  droppedPings,     \* 0..MAX_PINGS: pings wrongly marked delivered without being read
  faultsLeft,
  stopsLeft,
  dialogsLeft,
  crashesLeft,
  detachedLeft,
  sentDuringDialog,
  retriedAheadOfUserHeld

vars == <<
  ephemeral, owes, sentOpen, memberState, corePings, inFlightSteer,
  dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
  hostBlockedOnUI, hostDetachedCmd, hostCoreQueued, hostUserQueuedHeld,
  pingsSent, pingsDelivered, droppedPings,
  faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
  sentDuringDialog, retriedAheadOfUserHeld
>>

UnreadSteerCount == IF inFlightSteer = "unread" THEN 1 ELSE 0

CanEndEphemeral(nextOwes, nextSentOpen, nextCorePings, nextUnreadSteer, nextCoreQueued, nextDetached, nextUserHeld) ==
  /\ ephemeral
  /\ ~nextOwes
  /\ ~nextSentOpen
  /\ ~nextDetached
  /\ ~nextUserHeld
  /\ nextCoreQueued = 0
  /\ IF MUTANT_EP1_EARLY_ARCHIVE
     THEN TRUE
     ELSE (nextCorePings = 0 /\ nextUnreadSteer = 0)

Init ==
  /\ ephemeral \in {FALSE, TRUE}
  /\ owes \in {FALSE, TRUE}
  /\ sentOpen \in {FALSE, TRUE}
  /\ memberState = "parked"
  /\ corePings = 0
  /\ inFlightSteer = "none"
  /\ dispatchingWake = FALSE
  /\ dispatchBatch = 0
  /\ hostCommittedWake = FALSE
  /\ hostRun = "idle"
  /\ runPromptPings = 0
  /\ hostBlockedOnUI = FALSE
  /\ hostDetachedCmd = FALSE
  /\ hostCoreQueued = 0
  /\ hostUserQueuedHeld = FALSE
  /\ pingsSent = 0
  /\ pingsDelivered = 0
  /\ droppedPings = 0
  /\ faultsLeft = MAX_FAULTS
  /\ stopsLeft = MAX_STOPS
  /\ dialogsLeft = MAX_DIALOGS
  /\ crashesLeft = MAX_CRASHES
  /\ detachedLeft = MAX_DETACHED
  /\ sentDuringDialog = FALSE
  /\ retriedAheadOfUserHeld = FALSE

\* ---- Environment / external events ----

\* A new ping arrives for this member (if not ended).
PingArrives ==
  /\ memberState /= "ended"
  /\ pingsSent < MAX_PINGS
  /\ pingsSent' = pingsSent + 1
  /\ corePings' = corePings + 1
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostBlockedOnUI, hostDetachedCmd, hostCoreQueued, hostUserQueuedHeld,
                 pingsDelivered, droppedPings, faultsLeft, stopsLeft, dialogsLeft,
                 crashesLeft, detachedLeft, sentDuringDialog, retriedAheadOfUserHeld>>

\* An external cancel clears owes or sentOpen while parked (reactive EP1 check, H3).
ExternalClearWork ==
  /\ memberState = "parked"
  /\ hostRun = "idle"
  /\ ~dispatchingWake
  /\ (owes \/ sentOpen)
  /\ \E nextOwes \in {FALSE, owes}, nextSent \in {FALSE, sentOpen}:
       /\ (nextOwes /= owes \/ nextSent /= sentOpen)
       /\ owes' = nextOwes
       /\ sentOpen' = nextSent
       /\ memberState' =
            IF CanEndEphemeral(nextOwes, nextSent, corePings, UnreadSteerCount, hostCoreQueued, hostDetachedCmd, hostUserQueuedHeld)
            THEN "ended"
            ELSE "parked"
  /\ UNCHANGED <<ephemeral, corePings, inFlightSteer, dispatchingWake, dispatchBatch,
                 hostCommittedWake, hostRun, runPromptPings, hostBlockedOnUI, hostDetachedCmd,
                 hostCoreQueued, hostUserQueuedHeld, pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* ---- Core -> Host delivery (Steer, Queue fallback, Two-phase Wake M2) ----

\* Steer one buffered ping into an actively running, unblocked turn.
CoreSendSteer ==
  /\ memberState = "running"
  /\ hostRun = "running"
  /\ ~hostBlockedOnUI
  /\ ~dispatchingWake
  /\ corePings > 0
  /\ inFlightSteer = "none"
  /\ corePings' = corePings - 1
  /\ inFlightSteer' = "unread"
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, dispatchingWake, dispatchBatch,
                 hostCommittedWake, hostRun, runPromptPings, hostBlockedOnUI, hostDetachedCmd,
                 hostCoreQueued, hostUserQueuedHeld, pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Race: steer attempted right as turn ended -> fallback queues in the host.
CoreQueueFallback ==
  /\ memberState = "parked"
  /\ hostRun = "idle"
  /\ ~hostBlockedOnUI
  /\ ~dispatchingWake
  /\ ~hostUserQueuedHeld
  /\ corePings > 0
  /\ hostCoreQueued = 0
  /\ hostCoreQueued' = corePings
  /\ corePings' = 0
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostBlockedOnUI, hostDetachedCmd, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Host starts a queued message on its own when idle.
HostStartQueuedRun ==
  /\ hostRun = "idle"
  /\ ~hostBlockedOnUI
  /\ ~dispatchingWake
  /\ memberState \in {"parked", "retrying"}
  /\ hostCoreQueued > 0
  /\ ~hostUserQueuedHeld
  /\ hostRun' = "running"
  /\ memberState' = "running"
  /\ runPromptPings' = hostCoreQueued
  /\ hostCoreQueued' = 0
  /\ UNCHANGED <<ephemeral, owes, sentOpen, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostBlockedOnUI,
                 hostDetachedCmd, hostUserQueuedHeld, pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Phase 1 (M2): core writes 'dispatching' in the core store before calling the host.
\* DC-A: incoming pings (corePings > 0) and retries dispatch even while hostDetachedCmd = TRUE
\* (starting a new run immediately without killing the detached command),
\* while RC1 reminders (owes alone) defer until hostDetachedCmd clears.
CoreBeginWakeDispatch ==
  /\ memberState \in {"parked", "retrying"}
  /\ hostRun = "idle"
  /\ ~hostBlockedOnUI
  /\ ~dispatchingWake
  /\ hostCoreQueued = 0
  /\ ~hostUserQueuedHeld
  /\ (memberState = "retrying" \/ corePings > 0 \/ (owes /\ ~hostDetachedCmd))
  /\ dispatchingWake' = TRUE
  /\ dispatchBatch' = corePings
  /\ corePings' = 0
  /\ hostCommittedWake' = FALSE
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, inFlightSteer,
                 hostRun, runPromptPings, hostBlockedOnUI, hostDetachedCmd, hostCoreQueued,
                 hostUserQueuedHeld, pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Phase 2a (M2): host commits the dispatched wake and starts the run.
HostCommitDispatchedWake ==
  /\ dispatchingWake
  /\ ~hostCommittedWake
  /\ hostRun = "idle"
  /\ hostCommittedWake' = TRUE
  /\ hostRun' = "running"
  /\ memberState' = "running"
  /\ runPromptPings' = dispatchBatch
  /\ UNCHANGED <<ephemeral, owes, sentOpen, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostBlockedOnUI, hostDetachedCmd,
                 hostCoreQueued, hostUserQueuedHeld, pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Phase 2b (M2): core promotes dispatching -> delivered after the host commits.
CoreConfirmWake ==
  /\ dispatchingWake
  /\ hostCommittedWake
  /\ dispatchingWake' = FALSE
  /\ dispatchBatch' = 0
  /\ hostCommittedWake' = FALSE
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, corePings, inFlightSteer,
                 hostRun, runPromptPings, hostBlockedOnUI, hostDetachedCmd, hostCoreQueued,
                 hostUserQueuedHeld, pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Crash between Phase 1 and Phase 2b (M2 startup recovery).
ServerCrashDuringDispatch ==
  /\ dispatchingWake
  /\ crashesLeft > 0
  /\ crashesLeft' = crashesLeft - 1
  /\ IF hostCommittedWake
     THEN \* Run was committed in the host store and cut off by server restart -> FT-S2 immediate retry, no duplicate.
          /\ dispatchingWake' = FALSE
          /\ dispatchBatch' = 0
          /\ hostCommittedWake' = FALSE
          /\ hostRun' = "idle"
          /\ memberState' = "retrying"
          /\ corePings' = corePings + runPromptPings + UnreadSteerCount + hostCoreQueued
          /\ runPromptPings' = 0
          /\ inFlightSteer' = "none"
          /\ hostCoreQueued' = 0
          /\ hostDetachedCmd' = FALSE
     ELSE \* Run never reached the host store -> core rolls dispatching wake back for clean re-dispatch.
          /\ dispatchingWake' = FALSE
          /\ corePings' = corePings + dispatchBatch
          /\ dispatchBatch' = 0
          /\ UNCHANGED <<hostCommittedWake, hostRun, memberState, runPromptPings,
                         inFlightSteer, hostCoreQueued, hostDetachedCmd>>
  /\ UNCHANGED <<ephemeral, owes, sentOpen, hostBlockedOnUI, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* ---- In-turn behavior, Dialogs (M5), Stop (ST1), Faults (FT-S2), Detached Cmd (DC-A) ----

\* Running member reads an in-flight steer at the next step boundary.
SteerReadAtStep ==
  /\ hostRun = "running"
  /\ ~hostBlockedOnUI
  /\ inFlightSteer = "unread"
  /\ inFlightSteer' = "read"
  /\ pingsDelivered' = pingsDelivered + 1
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, corePings,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostBlockedOnUI, hostDetachedCmd, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, droppedPings, faultsLeft, stopsLeft, dialogsLeft,
                 crashesLeft, detachedLeft, sentDuringDialog, retriedAheadOfUserHeld>>

\* Member opens a UI-blocking dialog (approval / question / secret / link dialog, M5).
DialogOpen ==
  /\ hostRun = "running"
  /\ ~hostBlockedOnUI
  /\ ~dispatchingWake
  /\ dialogsLeft > 0
  /\ dialogsLeft' = dialogsLeft - 1
  /\ hostBlockedOnUI' = TRUE
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostDetachedCmd, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

DialogClose ==
  /\ hostBlockedOnUI
  /\ hostBlockedOnUI' = FALSE
  /\ UNCHANGED <<ephemeral, owes, sentOpen, memberState, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostDetachedCmd, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Running turn completes normally. May clear owes/sentOpen and/or leave a detached command (DC-A).
\* Any unread steer missed the last step and is kept for P5 continuation.
TurnCompletes ==
  /\ hostRun = "running"
  /\ ~hostBlockedOnUI
  /\ ~dispatchingWake
  /\ \E nextOwes \in {FALSE, owes},
        nextSent \in {FALSE, sentOpen},
        spawnDetached \in (IF detachedLeft > 0 /\ ~hostDetachedCmd THEN {FALSE, TRUE} ELSE {FALSE}):
       LET nextDetached == hostDetachedCmd \/ spawnDetached
           missed == UnreadSteerCount
           nextCorePings == corePings + missed
           shouldEnd == CanEndEphemeral(nextOwes, nextSent, nextCorePings, missed, hostCoreQueued, nextDetached, hostUserQueuedHeld)
       IN /\ hostRun' = "idle"
          /\ owes' = nextOwes
          /\ sentOpen' = nextSent
          /\ hostDetachedCmd' = nextDetached
          /\ detachedLeft' = IF spawnDetached THEN detachedLeft - 1 ELSE detachedLeft
          /\ pingsDelivered' = pingsDelivered + runPromptPings
          /\ runPromptPings' = 0
          /\ inFlightSteer' = "none"
          /\ corePings' = nextCorePings
          /\ memberState' = IF shouldEnd THEN "ended" ELSE "parked"
  /\ UNCHANGED <<ephemeral, dispatchingWake, dispatchBatch, hostCommittedWake,
                 hostBlockedOnUI, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, droppedPings, faultsLeft, stopsLeft, dialogsLeft,
                 crashesLeft, sentDuringDialog, retriedAheadOfUserHeld>>

\* DC-A: detached background command finishes -> clears background hold and
\* host automatically starts a continuation run if idle (or delivers in-turn if already running).
DetachedCmdFinishes ==
  /\ hostDetachedCmd
  /\ ~dispatchingWake
  /\ ~hostBlockedOnUI
  /\ hostDetachedCmd' = FALSE
  /\ IF hostRun = "idle" /\ memberState \in {"parked", "retrying"} /\ ~hostUserQueuedHeld
     THEN \* Host offers a continuation run automatically.
          /\ hostRun' = "running"
          /\ memberState' = "running"
     ELSE UNCHANGED <<hostRun, memberState>>
  /\ UNCHANGED <<ephemeral, owes, sentOpen, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, runPromptPings,
                 hostBlockedOnUI, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* DC-A: detached background command hold times out silently -> host clears background hold with no run;
\* re-runs EP1 / turn-end check.
DetachedCmdTimesOut ==
  /\ hostDetachedCmd
  /\ hostRun = "idle"
  /\ ~dispatchingWake
  /\ hostDetachedCmd' = FALSE
  /\ memberState' =
       IF memberState = "parked" /\
          CanEndEphemeral(owes, sentOpen, corePings, UnreadSteerCount, hostCoreQueued, FALSE, hostUserQueuedHeld)
       THEN "ended"
       ELSE memberState
  /\ UNCHANGED <<ephemeral, owes, sentOpen, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostBlockedOnUI, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* User Stop (ST1): interrupts running turn (or detached command), drops unread steer and
\* cancels core-queued messages back into corePings, pauses if any work or ping remains.
UserStop ==
  /\ stopsLeft > 0
  /\ ~dispatchingWake
  /\ (hostRun = "running" \/ hostDetachedCmd)
  /\ stopsLeft' = stopsLeft - 1
  /\ hostRun' = "idle"
  /\ hostBlockedOnUI' = FALSE
  /\ hostDetachedCmd' = FALSE
  /\ LET kept == corePings + UnreadSteerCount + hostCoreQueued
     IN /\ pingsDelivered' = pingsDelivered + runPromptPings
        /\ runPromptPings' = 0
        /\ inFlightSteer' = "none"
        /\ hostCoreQueued' = 0
        /\ corePings' = kept
        /\ memberState' =
             IF owes \/ sentOpen \/ kept > 0
             THEN "paused"
             ELSE IF CanEndEphemeral(FALSE, FALSE, 0, 0, 0, FALSE, hostUserQueuedHeld)
                  THEN "ended"
                  ELSE "parked"
  /\ UNCHANGED <<ephemeral, owes, sentOpen, dispatchingWake, dispatchBatch,
                 hostCommittedWake, hostUserQueuedHeld, pingsSent, droppedPings,
                 faultsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Turn fails (FT-S2): prompt and any unread steer / core-queued message were NOT delivered
\* (except under mutant (m)). If a user message is held behind the failure (M2), park 'failed'.
TurnFails ==
  /\ hostRun = "running"
  /\ ~dispatchingWake
  /\ faultsLeft > 0
  /\ \E retryable \in {FALSE, TRUE}, userMsgHeld \in {FALSE, TRUE}:
       LET unread == UnreadSteerCount + hostCoreQueued
       IN /\ faultsLeft' = faultsLeft - 1
          /\ hostRun' = "idle"
          /\ hostBlockedOnUI' = FALSE
          /\ hostDetachedCmd' = FALSE
          /\ inFlightSteer' = "none"
          /\ hostCoreQueued' = 0
          /\ hostUserQueuedHeld' = (hostUserQueuedHeld \/ userMsgHeld)
          /\ IF MUTANT_FAILED_DROPS_PING
             THEN /\ corePings' = corePings + runPromptPings
                  /\ droppedPings' = droppedPings + unread
             ELSE /\ corePings' = corePings + runPromptPings + unread
                  /\ droppedPings' = droppedPings
          /\ runPromptPings' = 0
          /\ memberState' =
               IF retryable /\ ~(hostUserQueuedHeld \/ userMsgHeld)
               THEN "retrying"
               ELSE "failed"
  /\ UNCHANGED <<ephemeral, owes, sentOpen, dispatchingWake, dispatchBatch,
                 hostCommittedWake, pingsSent, pingsDelivered,
                 stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* User speaks to a paused or failed member (or releases a held user message): resumes it.
UserResumes ==
  /\ memberState \in {"paused", "failed"}
  /\ hostRun = "idle"
  /\ ~dispatchingWake
  /\ hostRun' = "running"
  /\ memberState' = "running"
  /\ runPromptPings' = corePings
  /\ corePings' = 0
  /\ hostUserQueuedHeld' = FALSE
  /\ UNCHANGED <<ephemeral, owes, sentOpen, inFlightSteer, dispatchingWake, dispatchBatch,
                 hostCommittedWake, hostBlockedOnUI, hostDetachedCmd, hostCoreQueued,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

\* Even while parked with no corePings/owes, an ephemeral member eligible for EP1 ends.
CoreEndEligibleEphemeral ==
  /\ memberState = "parked"
  /\ hostRun = "idle"
  /\ ~dispatchingWake
  /\ CanEndEphemeral(owes, sentOpen, corePings, UnreadSteerCount, hostCoreQueued, hostDetachedCmd, hostUserQueuedHeld)
  /\ memberState' = "ended"
  /\ UNCHANGED <<ephemeral, owes, sentOpen, corePings, inFlightSteer,
                 dispatchingWake, dispatchBatch, hostCommittedWake, hostRun, runPromptPings,
                 hostBlockedOnUI, hostDetachedCmd, hostCoreQueued, hostUserQueuedHeld,
                 pingsSent, pingsDelivered, droppedPings,
                 faultsLeft, stopsLeft, dialogsLeft, crashesLeft, detachedLeft,
                 sentDuringDialog, retriedAheadOfUserHeld>>

Next ==
  \/ PingArrives
  \/ ExternalClearWork
  \/ CoreSendSteer
  \/ CoreQueueFallback
  \/ HostStartQueuedRun
  \/ CoreBeginWakeDispatch
  \/ HostCommitDispatchedWake
  \/ CoreConfirmWake
  \/ ServerCrashDuringDispatch
  \/ SteerReadAtStep
  \/ DialogOpen
  \/ DialogClose
  \/ TurnCompletes
  \/ DetachedCmdFinishes
  \/ DetachedCmdTimesOut
  \/ UserStop
  \/ TurnFails
  \/ UserResumes
  \/ CoreEndEligibleEphemeral

Fairness ==
  /\ WF_vars(CoreSendSteer)
  /\ WF_vars(HostStartQueuedRun)
  /\ WF_vars(CoreBeginWakeDispatch)
  /\ WF_vars(HostCommitDispatchedWake)
  /\ WF_vars(CoreConfirmWake)
  /\ WF_vars(SteerReadAtStep)
  /\ WF_vars(DialogClose)
  /\ WF_vars(TurnCompletes)
  /\ WF_vars(DetachedCmdFinishes)
  /\ WF_vars(DetachedCmdTimesOut)
  /\ WF_vars(CoreEndEligibleEphemeral)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ---- Safety Invariants ----

InvNoSendDuringDialog == ~sentDuringDialog

InvNoRetryAheadOfUserHeld == ~retriedAheadOfUserHeld

\* Every ping ever sent is either genuinely delivered or still held somewhere to be delivered.
InvNoLostPings ==
  /\ droppedPings = 0
  /\ pingsDelivered + corePings + (IF hostCommittedWake THEN 0 ELSE dispatchBatch) + runPromptPings + UnreadSteerCount + hostCoreQueued = pingsSent

\* An ended ephemeral member never leaves behind pending work, unread steers, queued wakes or detached cmds (H3).
InvEndedNoPendingWork ==
  (memberState = "ended") =>
    /\ ~owes
    /\ ~sentOpen
    /\ corePings = 0
    /\ inFlightSteer = "none"
    /\ hostCoreQueued = 0
    /\ ~hostDetachedCmd
    /\ ~dispatchingWake
    /\ dispatchBatch = 0
    /\ hostRun = "idle"

\* Two-phase M2 invariant: never dispatching while a prior run is already active without committed flag.
InvDispatchConsistent ==
  (dispatchingWake /\ ~hostCommittedWake) => (hostRun = "idle")

\* ---- Liveness Properties ----

\* Every sent ping is eventually delivered unless the member is parked paused/failed awaiting the user.
LivePingsDeliveredOrUserHeld ==
  [](pingsDelivered < pingsSent => <>(pingsDelivered = pingsSent \/ memberState \in {"paused", "failed"}))

\* An ephemeral member with no open obligations, no open sent Requests, and not paused/failed eventually ends.
LiveEphemeralEnds ==
  []((ephemeral /\ ~owes /\ ~sentOpen /\ memberState \notin {"paused", "failed"}) =>
     <>(memberState \in {"ended", "paused", "failed"}))

=============================================================================
