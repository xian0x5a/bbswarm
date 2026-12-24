---------------------------- MODULE BbswarmCore ----------------------------
(* Core protocol safety and liveness model for bbswarm (FM1 / M2 / H7).
   NO SYMMETRY (TLC liveness checking is unsound under symmetry).
   Per-member host delivery is abstracted to {none, runnable_wake, in_flight_steer, kept_ping}.

   Covers:
   - Obligations, shares (open, answered, declined, cancelled, stuck), for-links: L1, F1, Wt1, CY1
   - Reactive parked-state recomputation on every share change (P4, 2026-12-18)
   - RC1 wasted-reminder cap, stuck escalation up for-chains, RV2/H2-A direct revivals
   - CC3 Answer guard and open-only cascade
   - AP2, UR2, declines (DC1), AO4 single-share pass-on with H5 candidate ranking
   - FL2 link replacement without resetting RC1
   - ST1 pause, member archive, swarm frozen/unfreeze dispatch gate (H1), UserStopControl
   - TL2 nondeterministic deadline expiry
   - HF2 / FT-S2 bounded retryable retries, usage_limit wait/resume, failed park
   - EP1 ephemeral lifecycle (w2 is ephemeral, w1 durable)
   - QS1 / QS-A stall detection (gated on ~frozen, skipping paused/failed requesters)
   - CT1, HB1 (partial-decline handback, open-only for inheritance M1), DA3 (#control Notes)
   - BL2 nondeterministic board-access loss cancels / AO4 pass-on
*)
EXTENDS Naturals, FiniteSets

CONSTANTS
  coord,
  ctrl,
  user,
  w1,
  w2,
  MAX_REQS,
  MAX_NOTES,
  MAX_WASTED_REMINDERS,
  MAX_CONTINUATIONS,
  MAX_RETRYABLE_RETRIES,
  MAX_DISRUPTIONS,
  MODE,
  \* 15 core mutant flags (all FALSE in valid configs)
  MUTANT_A_STUCK_SERVES,
  MUTANT_B_TURNEND_RECOMPUTE,
  MUTANT_C_TURNEND_EP1,
  MUTANT_E_NO_CC3_GUARD,
  MUTANT_F_DEADLINE_BLOCKS_QS1,
  MUTANT_G_ALLOW_FOR_CYCLE,
  MUTANT_H_CTRL_FAIL_HOLDS,
  MUTANT_I_FL2_RESETS_RC1,
  MUTANT_J_CTRL_ON_HANDED_BACK,
  MUTANT_K_PAUSED_PING_BLOCKS_QS1,
  MUTANT_L_CTRL_STOP_HOLDS,
  MUTANT_N_FAILED_BLOCKS_QS1,
  MUTANT_O_UNFREEZE_DROPS_WAKES,
  MUTANT_P_AO4_PICKS_PAUSED,
  MUTANT_R_BROADCAST_REVIVES

Managers == {coord, ctrl, user}
Workers == {w1, w2}
TurnMembers == {coord, w1, w2}
ShareTargets == {coord, user, w1, w2}
Members == {coord, ctrl, user, w1, w2}
ReqIds == 1..MAX_REQS

IsManager(m) == m \in Managers
IsEphemeral(m) == m = w2

VARIABLES
  \* Per-member state (coord, w1, w2)
  mState,         \* [TurnMembers -> {"dormant","waiting","stalled","running","paused","failed","retrying","usage_wait","ended"}]
  delivery,       \* [TurnMembers -> {"none","runnable_wake","in_flight_steer","kept_ping"}]
  wakeIsReminder, \* [TurnMembers -> BOOLEAN]
  turnByReminder, \* [TurnMembers -> BOOLEAN]
  madeProgress,   \* [TurnMembers -> SUBSET ReqIds]
  fl2UsedInTurn,  \* [TurnMembers -> BOOLEAN]
  pendingRevive,  \* [TurnMembers -> SUBSET ReqIds]
  retriesUsed,    \* [TurnMembers -> 0..MAX_RETRYABLE_RETRIES]

  \* Per-request state (1..MAX_REQS)
  nextReq,        \* 1..(MAX_REQS + 1)
  rSender,        \* [ReqIds -> Members]
  rByCtrl,        \* [ReqIds -> BOOLEAN]
  rUntil,         \* [ReqIds -> {"all", "any"}]
  rFor,           \* [ReqIds -> SUBSET ReqIds]
  rHandoff,       \* [ReqIds -> {"none", "with_ctrl", "handed_back"}]
  rContDepth,     \* [ReqIds -> 0..MAX_CONTINUATIONS]
  rCands,         \* [ReqIds -> SUBSET ShareTargets]
  rHasDeadline,   \* [ReqIds -> BOOLEAN]
  rShares,        \* [ReqIds -> [ShareTargets -> {"none","open","answered","declined","cancelled","stuck"}]]
  rWasted,        \* [ReqIds -> [ShareTargets -> 0..MAX_WASTED_REMINDERS]]
  rHasResult,     \* [ReqIds -> BOOLEAN]
  rHeld,          \* [ReqIds -> {"none", "pending_ctrl", "deciding", "released", "dropped"}]
  rReleaseCount,  \* [ReqIds -> 0..2]

  \* Swarm state
  frozen,         \* BOOLEAN (H1 dispatch gate)
  ctrlRunning,    \* BOOLEAN (DA3)
  ctrlNotes,      \* 0..MAX_NOTES
  ctrlPinged,     \* BOOLEAN
  notesLeft,      \* 0..MAX_NOTES
  disruptionsLeft,\* 0..MAX_DISRUPTIONS (shared bound for Stop, Freeze, Fault, Archive)
  reportedStuck,  \* SUBSET (ReqIds \X ShareTargets)
  mgrNotifiedStuck, \* SUBSET (ReqIds \X ShareTargets)
  \* Direct violation detectors for action invariants
  badCtrlOnHandedBack,
  badAO4Ranking,
  badBroadcastRevive

vars == <<
  mState, delivery, wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn,
  pendingRevive, retriesUsed,
  nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth, rCands,
  rHasDeadline, rShares, rWasted, rHasResult, rHeld, rReleaseCount,
  frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
  badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive
>>

\* ---- Helper predicates parameterized by state maps ----

AllocReqs(nReq) == { r \in ReqIds : r < nReq }

ReqHasOpenShare(sh, r) == \E x \in ShareTargets : sh[r][x] = "open"
ReqHasStuckShare(sh, r) == \E x \in ShareTargets : sh[r][x] = "stuck"
ReqHasActiveShare(sh, r) == \E x \in ShareTargets : sh[r][x] \in {"open", "stuck"}

ReqIsOpen(sh, held, r) ==
  ReqHasActiveShare(sh, r) \/ held[r] \in {"pending_ctrl", "deciding"}

ReqServesObligation(sh, held, r) ==
  \/ held[r] \in {"pending_ctrl", "deciding"}
  \/ ReqHasOpenShare(sh, r)
  \/ (MUTANT_A_STUCK_SERVES /\ ReqHasStuckShare(sh, r))

\* Obligations m currently owes (non-stuck open shares vs any active shares).
OpenOwesOf(sh, nReq, m) == { r \in AllocReqs(nReq) : sh[r][m] = "open" }
AnyOwesOf(sh, nReq, m) == { r \in AllocReqs(nReq) : sh[r][m] \in {"open", "stuck"} }

IsObligationServed(sh, fMap, sMap, held, nReq, m, o) ==
  \E r \in AllocReqs(nReq) :
    sMap[r] = m /\ o \in fMap[r] /\ ReqServesObligation(sh, held, r)

MemberNeedsReminder(sh, fMap, sMap, held, nReq, m) ==
  \E o \in OpenOwesOf(sh, nReq, m) : ~IsObligationServed(sh, fMap, sMap, held, nReq, m, o)

MemberHasSentOpen(sh, sMap, held, nReq, m) ==
  \E r \in AllocReqs(nReq) : sMap[r] = m /\ ReqIsOpen(sh, held, r)

ComputeParkedKind(sh, fMap, sMap, held, nReq, m) ==
  IF MemberNeedsReminder(sh, fMap, sMap, held, nReq, m) \/ (\E r \in AllocReqs(nReq) : sh[r][m] = "stuck")
  THEN "stalled"
  ELSE IF OpenOwesOf(sh, nReq, m) /= {}
  THEN "waiting"
  ELSE "dormant"

\* Active for-graph cycle check (CY1): edge o -> r iff o \in fMap[r] and both are open.
ActiveReqSet(sh, held, nReq) == { r \in AllocReqs(nReq) : ReqIsOpen(sh, held, r) }

HasForCycle(fMap, actReqs) ==
  IF Cardinality(actReqs) < 2 THEN FALSE
  ELSE
    LET e0 == { <<o, r>> \in actReqs \X actReqs : o \in fMap[r] }
    IN IF e0 = {} THEN FALSE
       ELSE LET step(rel) == rel \cup { <<a, c>> \in actReqs \X actReqs :
                                          \E b \in actReqs : <<a, b>> \in rel /\ <<b, c>> \in rel }
                e1 == step(e0)
                e2 == IF e1 = e0 THEN e1 ELSE step(e1)
            IN \E r \in actReqs : <<r, r>> \in e2

\* H5 candidate ranking for AO4 (lower number = better rank).
CandRank(st, c) ==
  IF c = user THEN 2
  ELSE IF st[c] \in {"dormant", "unspawned"} THEN 1
  ELSE IF st[c] \in {"waiting", "stalled", "running"} THEN 2
  ELSE IF st[c] \in {"retrying", "usage_wait"} THEN 3
  ELSE 4  \* paused or failed

LiveCands(st, cands) == { c \in cands : c = user \/ st[c] /= "ended" }

PickAO4Candidate(st, cands) ==
  LET live == LiveCands(st, cands)
      pausedOrFailed == { c \in live : c \in TurnMembers /\ st[c] \in {"paused", "failed"} }
      minRank == CHOOSE rk \in 1..4 :
                   (\E c \in live : CandRank(st, c) = rk) /\
                   (\A c \in live : CandRank(st, c) >= rk)
      best == { c \in live : CandRank(st, c) = minRank }
  IN IF MUTANT_P_AO4_PICKS_PAUSED /\ pausedOrFailed /= {}
     THEN CHOOSE c \in pausedOrFailed : TRUE
     ELSE CHOOSE c \in best : TRUE

AO4PickViolatesH5(st, cands, picked) ==
  LET live == LiveCands(st, cands)
  IN \E c \in live : CandRank(st, c) < CandRank(st, picked)

\* Deliver a ping to target set pingSet (excluding user/ctrl where handled separately).
ApplyPingDelivery(st, del, wakeRem, pingSet) ==
  LET newDel ==
        [m \in TurnMembers |->
          IF m \in pingSet THEN
            IF st[m] = "running" THEN
              IF del[m] = "none" THEN "in_flight_steer" ELSE del[m]
            ELSE IF st[m] \in {"paused", "failed"} THEN "kept_ping"
            ELSE IF st[m] = "ended" THEN del[m]
            ELSE "runnable_wake"
          ELSE del[m]]
      newWakeRem ==
        [m \in TurnMembers |->
          IF m \in pingSet /\ st[m] \in {"unspawned", "dormant", "waiting", "stalled"}
          THEN FALSE
          ELSE wakeRem[m]]
  IN [del |-> newDel, wakeRem |-> newWakeRem]

\* Reactive recomputation of parked states + reminders + EP1 (P4, H1, H3, ST1).
\* When isTurnEnd = FALSE and MUTANT_B_TURNEND_RECOMPUTE = TRUE, parked states are NOT updated.
RecomputeParked(st, del, wakeRem, sh, fMap, sMap, held, nReq, isTurnEnd) ==
  LET nextSt ==
        [m \in TurnMembers |->
          IF st[m] = "unspawned" THEN
            IF AnyOwesOf(sh, nReq, m) /= {} \/ del[m] = "runnable_wake"
            THEN ComputeParkedKind(sh, fMap, sMap, held, nReq, m)
            ELSE "unspawned"
          ELSE IF st[m] \in {"dormant", "waiting", "stalled"} THEN
            IF ~isTurnEnd /\ MUTANT_B_TURNEND_RECOMPUTE THEN st[m]
            ELSE
              LET pk == ComputeParkedKind(sh, fMap, sMap, held, nReq, m)
              IN IF pk = "dormant" /\ IsEphemeral(m) /\ ~MemberHasSentOpen(sh, sMap, held, nReq, m) /\
                    del[m] = "none" /\ (isTurnEnd \/ ~MUTANT_C_TURNEND_EP1)
                 THEN "ended"
                 ELSE pk
          ELSE IF st[m] = "paused" /\ AnyOwesOf(sh, nReq, m) = {} /\
                  ~MemberHasSentOpen(sh, sMap, held, nReq, m) /\ del[m] = "none" THEN
            \* ST1: cancelling a paused member's work ends the pause (and EP1 if ephemeral).
            IF IsEphemeral(m) /\ (isTurnEnd \/ ~MUTANT_C_TURNEND_EP1) THEN "ended" ELSE "dormant"
          ELSE st[m]]
      nextDel ==
        [m \in TurnMembers |->
          IF st[m] \in {"dormant", "waiting", "stalled"} /\
             (isTurnEnd \/ ~MUTANT_B_TURNEND_RECOMPUTE) /\
             MemberNeedsReminder(sh, fMap, sMap, held, nReq, m) /\
             del[m] = "none"
          THEN "runnable_wake"
          ELSE del[m]]
      nextWakeRem ==
        [m \in TurnMembers |->
          IF st[m] \in {"dormant", "waiting", "stalled"} /\
             (isTurnEnd \/ ~MUTANT_B_TURNEND_RECOMPUTE) /\
             MemberNeedsReminder(sh, fMap, sMap, held, nReq, m) /\
             del[m] = "none"
          THEN TRUE
          ELSE wakeRem[m]]
  IN [st |-> nextSt, del |-> nextDel, wakeRem |-> nextWakeRem]

\* Cascade cancel (CC3): cancelling/declining an obligation cancels every open Request
\* that served ONLY open obligations that are no longer open (iterative fixed point up to MAX_REQS).
CascadeCancel(sh0, held0, fMap, sMap, nReq) ==
  LET step(pair) ==
        LET sh == pair.sh
            he == pair.he
            orphans == { r \in AllocReqs(nReq) :
                           /\ ReqIsOpen(sh, he, r)
                           /\ fMap[r] /= {}
                           /\ \A o \in fMap[r] : sh[o][sMap[r]] \notin {"open", "stuck"} }
        IN IF orphans = {} THEN pair
           ELSE [sh |-> [r \in ReqIds |->
                           IF r \in orphans
                           THEN [x \in ShareTargets |->
                                   IF sh[r][x] \in {"open", "stuck"} THEN "cancelled" ELSE sh[r][x]]
                           ELSE sh[r]],
                 he |-> [r \in ReqIds |->
                           IF r \in orphans /\ he[r] \in {"pending_ctrl", "deciding"}
                           THEN "dropped"
                           ELSE he[r]]]
      p0 == [sh |-> sh0, he |-> held0]
      p1 == step(p0)
      p2 == IF p1 = p0 THEN p1 ELSE step(p1)
      p3 == IF p2 = p1 THEN p2 ELSE step(p2)
  IN IF p3 = p2 THEN p3 ELSE step(p3)

\* ---- Initial State ----
\* Swarm begins with Request 1: user -> coord (initial brief on #main, BD1).

Init ==
  /\ mState = [m \in TurnMembers |-> IF m = coord THEN "waiting" ELSE IF m = w2 THEN "unspawned" ELSE "dormant"]
  /\ delivery = [m \in TurnMembers |-> IF m = coord THEN "runnable_wake" ELSE "none"]
  /\ wakeIsReminder = [m \in TurnMembers |-> FALSE]
  /\ turnByReminder = [m \in TurnMembers |-> FALSE]
  /\ madeProgress = [m \in TurnMembers |-> {}]
  /\ fl2UsedInTurn = [m \in TurnMembers |-> FALSE]
  /\ pendingRevive = [m \in TurnMembers |-> {}]
  /\ retriesUsed = [m \in TurnMembers |-> 0]
  /\ nextReq = 2
  /\ rSender = [r \in ReqIds |-> user]
  /\ rByCtrl = [r \in ReqIds |-> FALSE]
  /\ rUntil = [r \in ReqIds |-> "all"]
  /\ rFor = [r \in ReqIds |-> {}]
  /\ rHandoff = [r \in ReqIds |-> "none"]
  /\ rContDepth = [r \in ReqIds |-> 0]
  /\ rCands = [r \in ReqIds |-> {}]
  /\ rHasDeadline = [r \in ReqIds |-> FALSE]
  /\ rShares = [r \in ReqIds |->
       [x \in ShareTargets |-> IF r = 1 /\ x = coord THEN "open" ELSE "none"]]
  /\ rWasted = [r \in ReqIds |-> [x \in ShareTargets |-> 0]]
  /\ rHasResult = [r \in ReqIds |-> FALSE]
  /\ rHeld = [r \in ReqIds |-> "none"]
  /\ rReleaseCount = [r \in ReqIds |-> 0]
  /\ frozen = FALSE
  /\ ctrlRunning = FALSE
  /\ ctrlNotes = 0
  /\ ctrlPinged = FALSE
  /\ notesLeft = MAX_NOTES
  /\ disruptionsLeft = MAX_DISRUPTIONS
  /\ reportedStuck = {}
  /\ mgrNotifiedStuck = {}
  /\ badCtrlOnHandedBack = FALSE
  /\ badAO4Ranking = FALSE
  /\ badBroadcastRevive = FALSE

\* ---- Host Dispatch & Turn Lifecycle ----

\* Core dispatches a pending runnable_wake to the host when not frozen (H1).
DispatchWake(m) ==
  /\ ~frozen
  /\ ~ctrlRunning
  /\ m \in TurnMembers
  /\ \A x \in TurnMembers : mState[x] /= "running"
  /\ mState[m] \in {"dormant", "waiting", "stalled"}
  /\ delivery[m] = "runnable_wake"
  /\ mState' = [mState EXCEPT ![m] = "running"]
  /\ delivery' = [delivery EXCEPT ![m] = "none"]
  /\ turnByReminder' = [turnByReminder EXCEPT ![m] = wakeIsReminder[m]]
  /\ wakeIsReminder' = [wakeIsReminder EXCEPT ![m] = FALSE]
  /\ madeProgress' = [madeProgress EXCEPT ![m] = {}]
  /\ fl2UsedInTurn' = [fl2UsedInTurn EXCEPT ![m] = FALSE]
  \* Apply any pending direct revivals (H2-A) upon actual wake.
  /\ rShares' = [r \in ReqIds |->
       IF r \in pendingRevive[m] /\ rShares[r][m] = "stuck"
       THEN [rShares[r] EXCEPT ![m] = "open"]
       ELSE rShares[r]]
  /\ rWasted' = [r \in ReqIds |->
       IF r \in pendingRevive[m] /\ rShares[r][m] \in {"open", "stuck"}
       THEN [rWasted[r] EXCEPT ![m] = 0]
       ELSE rWasted[r]]
  /\ pendingRevive' = [pendingRevive EXCEPT ![m] = {}]
  /\ UNCHANGED <<retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Running member reads an in-flight steer (P5).
ConsumeSteer(m) ==
  /\ m \in TurnMembers
  /\ mState[m] = "running"
  /\ delivery[m] = "in_flight_steer"
  /\ delivery' = [delivery EXCEPT ![m] = "none"]
  /\ UNCHANGED <<mState, wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn,
                 pendingRevive, retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rHeld, rReleaseCount, frozen, ctrlRunning, ctrlNotes, ctrlPinged,
                 notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Member ends its turn (P4, P5, RC1, EP1).
\* Note: even while frozen, running turns finish and core computes turn-end wakes into store (H1).
TurnEnds(m) ==
  /\ m \in TurnMembers
  /\ mState[m] = "running"
  /\ LET \* Obligations that wasted this reminder turn (RC1):
         wastedHere ==
           IF turnByReminder[m]
           THEN { o \in OpenOwesOf(rShares, nextReq, m) :
                    ~IsObligationServed(rShares, rFor, rSender, rHeld, nextReq, m, o) /\
                    o \notin madeProgress[m] }
           ELSE {}
         nextWasted ==
           [r \in ReqIds |->
             IF r \in wastedHere
             THEN [rWasted[r] EXCEPT ![m] = @ + 1]
             ELSE rWasted[r]]
         newlyStuck == { r \in wastedHere : nextWasted[r][m] >= MAX_WASTED_REMINDERS }
         nextShares ==
           [r \in ReqIds |->
             IF r \in newlyStuck
             THEN [rShares[r] EXCEPT ![m] = "stuck"]
             ELSE rShares[r]]
         \* HB1: a stuck share hands any with_ctrl Request back to its requester.
         nextHandoff ==
           [r \in ReqIds |->
             IF r \in newlyStuck /\ rHandoff[r] = "with_ctrl" THEN "handed_back" ELSE rHandoff[r]]
         \* Ping requesters of newly stuck shares (and notify Managers for FM1 liveness).
         stuckRequesters == { rSender[r] : r \in newlyStuck }
         stuckCtrl == ctrl \in stuckRequesters
         newMgrNotified == mgrNotifiedStuck \cup { <<r, m>> : r \in { q \in newlyStuck : IsManager(rSender[q]) } }
         \* Steers delivered during the turn are read before turn end (missed-steer handshake is in BbswarmAdapter).
         baseDel0 == [delivery EXCEPT ![m] = "none"]
         baseWakeRem0 == [wakeIsReminder EXCEPT ![m] = FALSE]
         baseSt0 == [mState EXCEPT ![m] = ComputeParkedKind(nextShares, rFor, rSender, rHeld, nextReq, m)]
         \* Ping requesters (other than m) of newly stuck shares:
         pinged == ApplyPingDelivery(baseSt0, baseDel0, baseWakeRem0, stuckRequesters \cap TurnMembers)
         \* Recompute m (always at turn end) and all parked members (unless mutant b skips others!):
         recompAll == RecomputeParked(baseSt0, pinged.del, pinged.wakeRem, nextShares, rFor, rSender, rHeld, nextReq, TRUE)
         recompOnlyM == RecomputeParked(baseSt0, pinged.del, pinged.wakeRem, nextShares, rFor, rSender, rHeld, nextReq, FALSE)
     IN /\ rWasted' = nextWasted
        /\ rShares' = nextShares
        /\ rHandoff' = nextHandoff
        /\ ctrlPinged' = (ctrlPinged \/ stuckCtrl)
        /\ mgrNotifiedStuck' = newMgrNotified
        /\ turnByReminder' = [turnByReminder EXCEPT ![m] = FALSE]
        /\ madeProgress' = [madeProgress EXCEPT ![m] = {}]
        /\ fl2UsedInTurn' = [fl2UsedInTurn EXCEPT ![m] = FALSE]
        /\ retriesUsed' = [retriesUsed EXCEPT ![m] = 0]
        /\ IF MUTANT_B_TURNEND_RECOMPUTE
           THEN \* Mutant (b): update ONLY m at turn end; leave other parked members stale!
                /\ mState' = [baseSt0 EXCEPT ![m] = recompAll.st[m]]
                /\ delivery' = [pinged.del EXCEPT ![m] = recompAll.del[m]]
                /\ wakeIsReminder' = [pinged.wakeRem EXCEPT ![m] = recompAll.wakeRem[m]]
           ELSE \* Normal (and mutant c only affects non-turnEnd recomputes, not m at turn end):
                /\ mState' = [x \in TurnMembers |-> IF x = m THEN recompAll.st[x] ELSE recompOnlyM.st[x]]
                /\ delivery' = [x \in TurnMembers |-> IF x = m THEN recompAll.del[x] ELSE recompOnlyM.del[x]]
                /\ wakeIsReminder' = [x \in TurnMembers |-> IF x = m THEN recompAll.wakeRem[x] ELSE recompOnlyM.wakeRem[x]]
  /\ UNCHANGED <<pendingRevive, nextReq, rSender, rByCtrl, rUntil, rFor, rContDepth,
                 rCands, rHasDeadline, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, notesLeft, disruptionsLeft, reportedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* ---- Posting Requests (L1, F1, AO4/H5, CT1, TL2) ----

ValidTargetsFor(actor) ==
  IF MODE = "CONTROL" THEN
    IF actor = coord THEN {{w1}, {w1, w2}}
    ELSE {}
  ELSE IF MODE = "FL2" THEN
    IF actor = user THEN {{coord}}
    ELSE IF actor = coord THEN {{w1}}
    ELSE IF actor = w1 THEN {{coord}}
    ELSE {}
  ELSE \* MODE = "CORE"
    IF actor = coord THEN {{w1}, {w2}, {w1, w2}, {user}}
    ELSE IF actor = w1 THEN {{coord}, {user}, {w2}}
    ELSE IF actor = w2 THEN {{w1}}
    ELSE {}

PostRequest(actor, targets, until, fLinks, withHandoff, withDeadline) ==
  /\ nextReq <= MAX_REQS
  /\ (IF actor = user THEN (\A x \in TurnMembers : mState[x] /= "running") ELSE mState[actor] = "running")
  /\ targets \in ValidTargetsFor(actor)
  /\ actor \notin targets
  /\ (MODE = "CONTROL" =>
        /\ actor = coord /\ nextReq = 2 /\ withHandoff /\ fLinks = {1} /\ until = "all"
        /\ (withDeadline => targets = {w1}))
  /\ (MODE = "FL2" =>
        /\ until = "all" /\ ~withHandoff /\ ~withDeadline
        /\ (actor = user => nextReq = 2 /\ rShares[1][coord] = "open" /\ fLinks = {})
        /\ (actor = coord =>
              /\ (nextReq = 2 /\ fLinks = {1})
              \/ (nextReq = 3 /\ rSender[2] = user /\ fLinks = {1}))
        /\ (actor = w1 => nextReq = 3 /\ rSender[2] = coord /\ fLinks = {2}))
  /\ (MODE = "CORE" =>
        /\ ~withHandoff
        /\ (actor = coord /\ nextReq = 2 => fLinks = {1})
        /\ (actor = coord /\ nextReq = 3 =>
              /\ rShares[2][w1] /= "none" /\ rShares[2][w2] = "none" /\ ~rHasDeadline[2]
              /\ fLinks = {1} /\ ~withDeadline
              /\ ((targets = {w2} /\ until = "all") \/ (targets = {w1, w2} /\ until = "any")))
        /\ (actor = w1 =>
              /\ nextReq = 3 /\ until = "all" /\ ~withDeadline
              /\ rShares[2][w2] = "none" /\ rUntil[2] = "all" /\ ~rHasDeadline[2])
        /\ (actor = w2 =>
              /\ nextReq = 3 /\ until = "all" /\ ~withDeadline
              /\ rShares[2][w1] = "none" /\ rUntil[2] = "all")
        /\ (until = "any" => targets = {w1, w2} /\ ~withDeadline)
        /\ (targets = {user} => until = "all" /\ ~withDeadline /\ (actor = coord => fLinks = {1}))
        /\ (withDeadline => actor = coord /\ nextReq = 2 /\ targets = {w1} /\ fLinks = {1} /\ ~\E q \in AllocReqs(nextReq) : rHasDeadline[q]))
  /\ LET liveTgts == LiveCands(mState, targets)
     IN /\ liveTgts /= {}
        \* L1 & F1: non-Managers must serve at least one of their own open obligations.
        /\ (fLinks \subseteq OpenOwesOf(rShares, nextReq, actor))
        /\ (~IsManager(actor) => fLinks /= {})
        /\ (fLinks = {} \/ Cardinality(fLinks) = 1)  \* Single link at creation; FL2 can combine
        /\ LET r == nextReq
               picked == IF until = "any" THEN PickAO4Candidate(mState, liveTgts) ELSE coord
               pingTargets == IF until = "any" THEN {picked} ELSE liveTgts
               badRank == (until = "any" /\ AO4PickViolatesH5(mState, liveTgts, picked))
               newShares == [rShares EXCEPT ![r] =
                               [x \in ShareTargets |-> IF x \in pingTargets THEN "open" ELSE "none"]]
               newCands == [rCands EXCEPT ![r] = IF until = "any" THEN liveTgts \ {picked} ELSE {}]
               newSender == [rSender EXCEPT ![r] = actor]
               newFor == [rFor EXCEPT ![r] = fLinks]
               newHandoff == [rHandoff EXCEPT ![r] = IF withHandoff THEN "with_ctrl" ELSE "none"]
               pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, pingTargets \cap TurnMembers)
               recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, newShares, newFor, newSender, rHeld, nextReq + 1, FALSE)
           IN /\ nextReq' = nextReq + 1
              /\ rSender' = newSender
              /\ rByCtrl' = [rByCtrl EXCEPT ![r] = FALSE]
              /\ rUntil' = [rUntil EXCEPT ![r] = until]
              /\ rFor' = newFor
              /\ rHandoff' = newHandoff
              /\ rContDepth' = [rContDepth EXCEPT ![r] = 0]
              /\ rCands' = newCands
              /\ rHasDeadline' = [rHasDeadline EXCEPT ![r] = withDeadline]
              /\ rShares' = newShares
              /\ rHasResult' = [rHasResult EXCEPT ![r] = FALSE]
              /\ rHeld' = [rHeld EXCEPT ![r] = "none"]
              /\ rReleaseCount' = [rReleaseCount EXCEPT ![r] = 0]
              /\ badAO4Ranking' = (badAO4Ranking \/ badRank)
              /\ mState' = recomp.st
              /\ delivery' = recomp.del
              /\ wakeIsReminder' = recomp.wakeRem
              \* Sending a new Request serving o resets RC1 wasted count & records progress for actor.
              /\ rWasted' = [q \in ReqIds |->
                   IF q \in fLinks /\ actor \in ShareTargets
                   THEN [rWasted[q] EXCEPT ![actor] = 0]
                   ELSE rWasted[q]]
              /\ madeProgress' =
                   IF actor \in TurnMembers /\ turnByReminder[actor]
                   THEN [madeProgress EXCEPT ![actor] = @ \cup fLinks]
                   ELSE madeProgress
  /\ UNCHANGED <<turnByReminder, fl2UsedInTurn, pendingRevive, retriesUsed,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badBroadcastRevive>>

\* ---- Answering & Declining (AP2, UR2, DC1, AO4, CC3, HB1, CT1) ----

\* CC3 Answer guard: cannot Answer/decline r while actor still has an open Request serving ONLY r
\* (among currently open obligations of actor).
ViolatesCC3AnswerGuard(actor, r) ==
  \E q \in AllocReqs(nextReq) :
    /\ rSender[q] = actor
    /\ ReqIsOpen(rShares, rHeld, q)
    /\ r \in rFor[q]
    /\ \A o \in rFor[q] : (o = r \/ rShares[o][actor] \notin {"open", "stuck"})

PostAnswerOrDecline(actor, r, isDecline, ur2Ping) ==
  /\ r \in AllocReqs(nextReq)
  /\ rShares[r][actor] \in {"open", "stuck"}
  /\ (IF actor = user THEN (\A x \in TurnMembers : mState[x] /= "running") ELSE mState[actor] = "running")
  /\ (isDecline => ~ur2Ping)  \* UR2 is an explicit Answer ping
  /\ (isDecline => r = 2 \/ rUntil[r] = "any" \/ rHandoff[r] = "with_ctrl")
  /\ (ur2Ping => rHandoff[r] = "with_ctrl" \/ Cardinality({ x \in ShareTargets : rShares[r][x] \in {"open", "stuck"} }) > 1)
  \* CC3 Answer guard (disabled under mutant (e))!
  /\ (MUTANT_E_NO_CC3_GUARD \/ isDecline \/ ~ViolatesCC3AnswerGuard(actor, r))
  /\ LET \* AO4 pass-on on decline (unless no eligible candidate remains).
         hasNextCand == isDecline /\ rUntil[r] = "any" /\ LiveCands(mState, rCands[r]) /= {}
         nextCand == IF hasNextCand THEN PickAO4Candidate(mState, LiveCands(mState, rCands[r])) ELSE coord
         badRank == hasNextCand /\ AO4PickViolatesH5(mState, LiveCands(mState, rCands[r]), nextCand)
         sh0 ==
           IF hasNextCand
           THEN [rShares EXCEPT ![r][actor] = "declined", ![r][nextCand] = "open"]
           ELSE [rShares EXCEPT ![r][actor] = IF isDecline THEN "declined" ELSE "answered"]
         candsNext == IF hasNextCand THEN [rCands EXCEPT ![r] = @ \ {nextCand}] ELSE rCands
         \* Cascade cancel on decline (CC3) — also runs if mutant (e) bypassed guard? No, guard is for Answer!
         casc == IF isDecline THEN CascadeCancel(sh0, rHeld, rFor, rSender, nextReq)
                 ELSE [sh |-> sh0, he |-> rHeld]
         sh1 == casc.sh
         he1 == casc.he
         \* Stage settled?
         settled == ~ReqHasActiveShare(sh1, r)
         \* HB1: UR2 Answer ping hands a with_ctrl chain back at once; otherwise with_ctrl goes to ctrl on settle.
         handBackNow == (rHandoff[r] = "with_ctrl" /\ ur2Ping)
         goToCtrl ==
           /\ settled
           /\ ~handBackNow
           /\ (rHandoff[r] = "with_ctrl" \/ (MUTANT_J_CTRL_ON_HANDED_BACK /\ rHandoff[r] = "handed_back"))
           /\ (rContDepth[r] < MAX_CONTINUATIONS \/ MUTANT_J_CTRL_ON_HANDED_BACK)
           /\ he1[r] = "none"
         nextHandoff ==
           [rHandoff EXCEPT ![r] = IF handBackNow THEN "handed_back" ELSE @]
         nextHeld ==
           IF goToCtrl THEN [he1 EXCEPT ![r] = "pending_ctrl"] ELSE he1
         \* Who gets pinged?
         \* - AO4 pass-on pings nextCand (NOT requester).
         \* - UR2 pings requester immediately.
         \* - Decline (without AO4 pass-on and without with_ctrl) pings requester immediately (AP2).
         \* - Settlement (without goToCtrl) pings requester once (AP2).
         pingRequester ==
           /\ ~hasNextCand
           /\ ( ur2Ping
                \/ (isDecline /\ rHandoff[r] /= "with_ctrl")
                \/ (settled /\ ~goToCtrl) )
         pingSet ==
           (IF hasNextCand THEN {nextCand} ELSE {}) \cup
           (IF pingRequester THEN {rSender[r]} ELSE {})
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, pingSet \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, sh1, rFor, rSender, nextHeld, nextReq, FALSE)
     IN /\ rShares' = sh1
        /\ rCands' = candsNext
        /\ rHasResult' = [rHasResult EXCEPT ![r] = IF rHandoff[r] = "with_ctrl" THEN TRUE ELSE @]
        /\ rHandoff' = nextHandoff
        /\ rHeld' = nextHeld
        /\ rWasted' = [rWasted EXCEPT ![r][actor] = 0]
        /\ ctrlPinged' = (ctrlPinged \/ (pingRequester /\ rSender[r] = ctrl))
        /\ badAO4Ranking' = (badAO4Ranking \/ badRank)
        /\ badCtrlOnHandedBack' = (badCtrlOnHandedBack \/ (goToCtrl /\ rHandoff[r] = "handed_back"))
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
        /\ madeProgress' =
             IF actor \in TurnMembers /\ turnByReminder[actor]
             THEN [madeProgress EXCEPT ![actor] = @ \cup {r}]
             ELSE madeProgress
  /\ UNCHANGED <<turnByReminder, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rContDepth, rHasDeadline, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck, badBroadcastRevive>>

\* ---- Cancel (CC3, AO4 per-share pass-on H5, HB1) ----

CancelShareOrRequest(actor, r, singleTarget) ==
  /\ MODE /= "FL2"
  /\ r \in AllocReqs(nextReq)
  /\ ReqIsOpen(rShares, rHeld, r)
  /\ (IF actor = user THEN (\A x \in TurnMembers : mState[x] /= "running") ELSE mState[actor] = "running")
  /\ (IsManager(actor) \/ rSender[r] = actor)
  /\ (actor = user =>
        /\ singleTarget = ctrl
        /\ (\/ r = 1
            \/ (MODE = "CONTROL" /\ rHandoff[r] = "with_ctrl")
            \/ (MODE = "CORE" /\ (rShares[r][w2] \in {"open", "stuck"} \/
                                  \E x \in TurnMembers : rShares[r][x] \in {"open", "stuck"} /\ mState[x] \in {"paused", "failed"}))))
  /\ (actor = coord => r = 2 /\ (singleTarget = ctrl \/ rUntil[r] = "any"))
  /\ (actor \in Workers => rSender[r] = actor /\ singleTarget = ctrl)
  /\ (IF singleTarget = ctrl THEN TRUE
      ELSE /\ rShares[r][singleTarget] \in {"open", "stuck"}
           /\ (rUntil[r] = "any" \/ Cardinality({ x \in ShareTargets : rShares[r][x] \in {"open", "stuck"} }) > 1))
  /\ LET \* singleTarget = ctrl means cancel whole Request; otherwise cancel singleTarget's share.
         isWhole == (singleTarget = ctrl)
         passOn == ~isWhole /\ rUntil[r] = "any" /\ LiveCands(mState, rCands[r]) /= {}
         nextCand == IF passOn THEN PickAO4Candidate(mState, LiveCands(mState, rCands[r])) ELSE coord
         badRank == passOn /\ AO4PickViolatesH5(mState, LiveCands(mState, rCands[r]), nextCand)
         sh0 ==
           IF isWhole THEN
             [rShares EXCEPT ![r] =
               [x \in ShareTargets |-> IF rShares[r][x] \in {"open", "stuck"} THEN "cancelled" ELSE rShares[r][x]]]
           ELSE IF passOn THEN
             [rShares EXCEPT ![r][singleTarget] = "cancelled", ![r][nextCand] = "open"]
           ELSE
             [rShares EXCEPT ![r][singleTarget] = "cancelled"]
         candsNext == IF passOn THEN [rCands EXCEPT ![r] = @ \ {nextCand}] ELSE rCands
         he0 ==
           IF isWhole /\ rHeld[r] \in {"pending_ctrl", "deciding"}
           THEN [rHeld EXCEPT ![r] = "dropped"]
           ELSE rHeld
         casc == CascadeCancel(sh0, he0, rFor, rSender, nextReq)
         sh1 == casc.sh
         he1 == casc.he
         settled == ~ReqHasActiveShare(sh1, r)
         \* HB1: all-cancelled stage (no result) hands back instead of invoking ctrl; whole cancel ends chain.
         goToCtrl ==
           /\ ~isWhole
           /\ settled
           /\ rHasResult[r]
           /\ rHandoff[r] = "with_ctrl"
           /\ rContDepth[r] < MAX_CONTINUATIONS
           /\ he1[r] = "none"
         handBackAllCancelled ==
           /\ ~isWhole /\ settled /\ ~rHasResult[r] /\ rHandoff[r] = "with_ctrl"
         nextHandoff ==
           [rHandoff EXCEPT ![r] = IF isWhole \/ handBackAllCancelled THEN "handed_back" ELSE @]
         nextHeld == IF goToCtrl THEN [he1 EXCEPT ![r] = "pending_ctrl"] ELSE he1
         \* Cancel never wakes parked cancelled members; pass-on pings nextCand;
         \* non-whole settlement (not sent to ctrl) pings requester if actor /= requester.
         pingRequester == ~isWhole /\ ~passOn /\ settled /\ ~goToCtrl /\ rSender[r] /= actor
         pingSet ==
           (IF passOn THEN {nextCand} ELSE {}) \cup
           (IF pingRequester THEN {rSender[r]} ELSE {})
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, pingSet \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, sh1, rFor, rSender, nextHeld, nextReq, FALSE)
     IN /\ rShares' = sh1
        /\ rCands' = candsNext
        /\ rHandoff' = nextHandoff
        /\ rHeld' = nextHeld
        /\ ctrlPinged' = (ctrlPinged \/ (pingRequester /\ rSender[r] = ctrl))
        /\ badAO4Ranking' = (badAO4Ranking \/ badRank)
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rContDepth, rHasDeadline,
                 rWasted, rHasResult, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badBroadcastRevive>>

\* ---- FL2: Replace an open Request's for list (CY1, RC1 non-reset) ----

FL2ChangeFor(actor, r, newLinks) ==
  /\ MODE \in {"CORE", "FL2"}
  /\ actor \in TurnMembers
  /\ mState[actor] = "running"
  /\ ~fl2UsedInTurn[actor]
  /\ Cardinality(OpenOwesOf(rShares, nextReq, actor)) >= 2
  /\ r \in AllocReqs(nextReq)
  /\ rSender[r] = actor
  /\ ReqIsOpen(rShares, rHeld, r)
  /\ newLinks \subseteq OpenOwesOf(rShares, nextReq, actor)
  /\ newLinks /= {}
  /\ newLinks /= rFor[r]
  /\ LET nextFor == [rFor EXCEPT ![r] = newLinks]
         actReqs == ActiveReqSet(rShares, rHeld, nextReq)
     IN /\ (MUTANT_G_ALLOW_FOR_CYCLE \/ ~HasForCycle(nextFor, actReqs))
        /\ rFor' = nextFor
        /\ fl2UsedInTurn' = [fl2UsedInTurn EXCEPT ![actor] = TRUE]
        \* Mutant (i): wrongly resets wasted reminders for obligations in newLinks (or all actor's obligations).
        /\ rWasted' =
             IF MUTANT_I_FL2_RESETS_RC1
             THEN [q \in ReqIds |->
                     IF q \in OpenOwesOf(rShares, nextReq, actor)
                     THEN [rWasted[q] EXCEPT ![actor] = 0]
                     ELSE rWasted[q]]
             ELSE rWasted
        /\ LET recomp == RecomputeParked(mState, delivery, wakeIsReminder, rShares, nextFor, rSender, rHeld, nextReq, FALSE)
           IN /\ mState' = recomp.st
              /\ delivery' = recomp.del
              /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rHandoff, rContDepth, rCands,
                 rHasDeadline, rShares, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* ---- Notes, Direct Revival (RV2 / H2-A), Manager Broadcasts (H2-A), #control Notes (DA3) ----

\* Direct @member ping (or user typing in member's thread): revives per RV2 / H2-A.
DirectPingOrUserSpeak(actor, target) ==
  /\ MODE = "CORE"
  /\ notesLeft > 0
  /\ target \in TurnMembers
  /\ mState[target] \notin {"unspawned", "ended"}
  /\ (mState[target] \in {"paused", "failed"} \/ \E r \in AllocReqs(nextReq) : rShares[r][target] = "stuck")
  /\ (IF actor = user THEN (\A x \in TurnMembers : mState[x] /= "running") ELSE (mState[actor] = "running" /\ actor /= target))
  /\ LET canReviveReq(r) ==
           /\ r \in AllocReqs(nextReq)
           /\ rShares[r][target] \in {"open", "stuck"}
           /\ (rSender[r] = actor \/ actor \in {coord, user})
         revReqs == { r \in AllocReqs(nextReq) : canReviveReq(r) }
         \* User speaking/pinging resumes paused/failed immediately; others keep ping & defer revival (H2-A).
         userResumes == (actor = user /\ mState[target] \in {"paused", "failed"})
         immediateRevive == (mState[target] \notin {"paused", "failed"} \/ userResumes)
         allRev == revReqs \cup (IF userResumes THEN pendingRevive[target] ELSE {})
         sh1 == [r \in ReqIds |->
                  IF immediateRevive /\ r \in allRev /\ rShares[r][target] = "stuck"
                  THEN [rShares[r] EXCEPT ![target] = "open"]
                  ELSE rShares[r]]
         wasted1 == [r \in ReqIds |->
                      IF immediateRevive /\ r \in allRev /\ rShares[r][target] \in {"open", "stuck"}
                      THEN [rWasted[r] EXCEPT ![target] = 0]
                      ELSE rWasted[r]]
         st0 == IF userResumes THEN [mState EXCEPT ![target] = "waiting"] ELSE mState
         del0 == IF userResumes THEN [delivery EXCEPT ![target] = "runnable_wake"] ELSE delivery
         wake0 == IF userResumes THEN [wakeIsReminder EXCEPT ![target] = FALSE] ELSE wakeIsReminder
         pinged == IF userResumes
                   THEN [del |-> del0, wakeRem |-> wake0]
                   ELSE ApplyPingDelivery(st0, del0, wake0, {target})
         recomp == RecomputeParked(st0, pinged.del, pinged.wakeRem, sh1, rFor, rSender, rHeld, nextReq, FALSE)
     IN /\ notesLeft' = notesLeft - 1
        /\ rShares' = sh1
        /\ rWasted' = wasted1
        /\ pendingRevive' = [pendingRevive EXCEPT ![target] =
             IF userResumes THEN {}
             ELSE IF mState[target] \in {"paused", "failed"} THEN @ \cup revReqs
             ELSE @]
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Manager @main/@board broadcast Note: wakes targets, NEVER revives stuck shares (H2-A; mutant r)!
ManagerBroadcastNote(actor) ==
  /\ MODE = "CORE"
  /\ notesLeft > 0
  /\ actor \in {coord, user}
  /\ (IF actor = user THEN (\A x \in TurnMembers : mState[x] /= "running") ELSE mState[actor] = "running")
  /\ LET targets == { m \in TurnMembers : m /= actor /\ mState[m] \notin {"unspawned", "ended"} }
         stuckTargets == { <<r, m>> \in AllocReqs(nextReq) \X targets : rShares[r][m] = "stuck" }
         sh1 ==
           IF MUTANT_R_BROADCAST_REVIVES
           THEN [r \in ReqIds |->
                   [x \in ShareTargets |->
                     IF <<r, x>> \in stuckTargets THEN "open" ELSE rShares[r][x]]]
           ELSE rShares
         wasted1 ==
           IF MUTANT_R_BROADCAST_REVIVES
           THEN [r \in ReqIds |->
                   [x \in ShareTargets |->
                     IF <<r, x>> \in stuckTargets THEN 0 ELSE rWasted[r][x]]]
           ELSE rWasted
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, targets)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, sh1, rFor, rSender, rHeld, nextReq, FALSE)
     IN /\ stuckTargets /= {}
        /\ notesLeft' = notesLeft - 1
        /\ rShares' = sh1
        /\ rWasted' = wasted1
        /\ badBroadcastRevive' = (badBroadcastRevive \/ (MUTANT_R_BROADCAST_REVIVES /\ stuckTargets /= {}))
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking>>

\* Non-Manager posts a Note on #control to trigger the control system (DA3).
PostControlNote(actor) ==
  /\ MODE = "CONTROL"
  /\ notesLeft > 0
  /\ actor = w1
  /\ ctrlNotes = 0
  /\ mState[actor] = "running"
  /\ ~\E q \in AllocReqs(nextReq) : rHeld[q] \in {"pending_ctrl", "deciding"}
  /\ notesLeft' = notesLeft - 1
  /\ ctrlNotes' = ctrlNotes + 1
  /\ UNCHANGED <<mState, delivery, wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn,
                 pendingRevive, retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rHeld, rReleaseCount, frozen, ctrlRunning, ctrlPinged, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* ---- TL2 Deadline, BL2 Nondeterministic Loss of Board Access ----

DeadlinePasses(r) ==
  /\ r \in AllocReqs(nextReq)
  /\ rHasDeadline[r]
  /\ ReqHasActiveShare(rShares, r)
  /\ LET nextHandoff == [rHandoff EXCEPT ![r] = IF rHandoff[r] = "with_ctrl" THEN "handed_back" ELSE @]
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, {rSender[r]} \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, rShares, rFor, rSender, rHeld, nextReq, FALSE)
     IN /\ rHasDeadline' = [rHasDeadline EXCEPT ![r] = FALSE]
        /\ rHandoff' = nextHandoff
        /\ ctrlPinged' = (ctrlPinged \/ rSender[r] = ctrl)
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rContDepth, rCands,
                 rShares, rWasted, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Nondeterministic BL2 loss of board posting right for a non-Manager worker.
BL2LoseAccess(r, m) ==
  /\ MODE \in {"CORE", "CONTROL"}
  /\ r \in AllocReqs(nextReq)
  /\ m \in Workers
  /\ rShares[r][m] = "open"
  /\ (rUntil[r] = "any" \/ rHandoff[r] = "with_ctrl")
  /\ LET passOn == (rUntil[r] = "any" /\ LiveCands(mState, rCands[r]) /= {})
         nextCand == IF passOn THEN PickAO4Candidate(mState, LiveCands(mState, rCands[r])) ELSE coord
         badRank == passOn /\ AO4PickViolatesH5(mState, LiveCands(mState, rCands[r]), nextCand)
         sh0 ==
           IF passOn THEN [rShares EXCEPT ![r][m] = "cancelled", ![r][nextCand] = "open"]
           ELSE [rShares EXCEPT ![r][m] = "cancelled"]
         candsNext == IF passOn THEN [rCands EXCEPT ![r] = @ \ {nextCand}] ELSE rCands
         casc == CascadeCancel(sh0, rHeld, rFor, rSender, nextReq)
         sh1 == casc.sh
         he1 == casc.he
         settled == ~ReqHasActiveShare(sh1, r)
         handBack == settled /\ ~rHasResult[r] /\ rHandoff[r] = "with_ctrl"
         goToCtrl == settled /\ rHasResult[r] /\ rHandoff[r] = "with_ctrl" /\
                     rContDepth[r] < MAX_CONTINUATIONS /\ he1[r] = "none"
         nextHandoff == [rHandoff EXCEPT ![r] = IF handBack THEN "handed_back" ELSE @]
         nextHeld == IF goToCtrl THEN [he1 EXCEPT ![r] = "pending_ctrl"] ELSE he1
         pingReq == ~passOn /\ settled /\ ~goToCtrl
         pingSet == (IF passOn THEN {nextCand} ELSE {}) \cup (IF pingReq THEN {rSender[r]} ELSE {})
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, pingSet \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, sh1, rFor, rSender, nextHeld, nextReq, FALSE)
     IN /\ rShares' = sh1
        /\ rCands' = candsNext
        /\ rHandoff' = nextHandoff
        /\ rHeld' = nextHeld
        /\ ctrlPinged' = (ctrlPinged \/ (pingReq /\ rSender[r] = ctrl))
        /\ badAO4Ranking' = (badAO4Ranking \/ badRank)
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rContDepth, rHasDeadline,
                 rWasted, rHasResult, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badBroadcastRevive>>

\* ---- ST1 Stop, Member Archive, Swarm Freeze/Unfreeze (H1), FT-S2 Faults ----

UserStopMember(m) ==
  /\ disruptionsLeft > 0
  /\ m \in {coord, w1}
  /\ mState[m] = "running"
  /\ disruptionsLeft' = disruptionsLeft - 1
  /\ LET hasKept == (delivery[m] = "in_flight_steer")
         shouldPause == (AnyOwesOf(rShares, nextReq, m) /= {} \/ MemberHasSentOpen(rShares, rSender, rHeld, nextReq, m) \/ hasKept)
     IN /\ mState' = [mState EXCEPT ![m] =
             IF shouldPause THEN "paused"
             ELSE IF IsEphemeral(m) THEN "ended"
             ELSE "dormant"]
        /\ delivery' = [delivery EXCEPT ![m] = IF hasKept THEN "kept_ping" ELSE "none"]
        /\ wakeIsReminder' = [wakeIsReminder EXCEPT ![m] = FALSE]
        /\ turnByReminder' = [turnByReminder EXCEPT ![m] = FALSE]
        /\ madeProgress' = [madeProgress EXCEPT ![m] = {}]
        /\ fl2UsedInTurn' = [fl2UsedInTurn EXCEPT ![m] = FALSE]
  /\ UNCHANGED <<pendingRevive, retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rHeld, rReleaseCount, frozen, ctrlRunning, ctrlNotes, ctrlPinged,
                 notesLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Archiving a worker thread ends it for good: open shares decline (with AO4 pass-on), sent Reqs cancel.
UserArchiveWorker(m) ==
  /\ MODE = "CORE"
  /\ disruptionsLeft > 0
  /\ m \in Workers
  /\ mState[m] \in {"dormant", "waiting", "stalled", "paused", "failed"}
  /\ AnyOwesOf(rShares, nextReq, m) /= {}
  /\ disruptionsLeft' = disruptionsLeft - 1
  /\ LET sh0 ==
           [r \in ReqIds |->
             IF r \in AllocReqs(nextReq) /\ rSender[r] = m THEN
               [x \in ShareTargets |-> IF rShares[r][x] \in {"open", "stuck"} THEN "cancelled" ELSE rShares[r][x]]
             ELSE IF r \in AllocReqs(nextReq) /\ rShares[r][m] \in {"open", "stuck"} THEN
               IF rUntil[r] = "any" /\ LiveCands([mState EXCEPT ![m] = "ended"], rCands[r]) /= {}
               THEN [rShares[r] EXCEPT ![m] = "declined",
                                       ![PickAO4Candidate([mState EXCEPT ![m] = "ended"], LiveCands([mState EXCEPT ![m] = "ended"], rCands[r]))] = "open"]
               ELSE [rShares[r] EXCEPT ![m] = "declined"]
             ELSE rShares[r]]
         candsNext ==
           [r \in ReqIds |->
             IF r \in AllocReqs(nextReq) /\ rShares[r][m] \in {"open", "stuck"} /\
                rUntil[r] = "any" /\ LiveCands([mState EXCEPT ![m] = "ended"], rCands[r]) /= {}
             THEN rCands[r] \ {PickAO4Candidate([mState EXCEPT ![m] = "ended"], LiveCands([mState EXCEPT ![m] = "ended"], rCands[r]))}
             ELSE rCands[r]]
         he0 == [r \in ReqIds |->
                   IF r \in AllocReqs(nextReq) /\ rSender[r] = m /\ rHeld[r] \in {"pending_ctrl", "deciding"}
                   THEN "dropped" ELSE rHeld[r]]
         casc == CascadeCancel(sh0, he0, rFor, rSender, nextReq)
         sh1 == casc.sh
         he1 == casc.he
         declinedReqs == { r \in AllocReqs(nextReq) : rShares[r][m] \in {"open", "stuck"} }
         passCands == { PickAO4Candidate([mState EXCEPT ![m] = "ended"], LiveCands([mState EXCEPT ![m] = "ended"], rCands[r])) :
                        r \in { q \in declinedReqs : rUntil[q] = "any" /\ LiveCands([mState EXCEPT ![m] = "ended"], rCands[q]) /= {} } }
         pingReqs == { rSender[r] : r \in { q \in declinedReqs :
                         ~(rUntil[q] = "any" /\ LiveCands([mState EXCEPT ![m] = "ended"], rCands[q]) /= {}) /\
                         rHandoff[q] /= "with_ctrl" } }
         st0 == [mState EXCEPT ![m] = "ended"]
         del0 == [delivery EXCEPT ![m] = "none"]
         wake0 == [wakeIsReminder EXCEPT ![m] = FALSE]
         pinged == ApplyPingDelivery(st0, del0, wake0, (passCands \cup pingReqs) \cap TurnMembers)
         recomp == RecomputeParked(st0, pinged.del, pinged.wakeRem, sh1, rFor, rSender, he1, nextReq, FALSE)
     IN /\ rShares' = sh1
        /\ rCands' = candsNext
        /\ rHeld' = he1
        /\ rHasResult' = [r \in ReqIds |-> rHasResult[r] \/ (r \in declinedReqs)]
        /\ pendingRevive' = [pendingRevive EXCEPT ![m] = {}]
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rHasDeadline, rWasted, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* H1: Archiving coordinator freezes the swarm (host-dispatch gate only).
FreezeSwarm ==
  /\ ~frozen
  /\ MODE = "CORE"
  /\ disruptionsLeft > 0
  /\ mState[coord] /= "running"
  /\ frozen' = TRUE
  /\ disruptionsLeft' = disruptionsLeft - 1
  /\ UNCHANGED <<mState, delivery, wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn,
                 pendingRevive, retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rHeld, rReleaseCount, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

UnfreezeSwarm ==
  /\ frozen
  /\ frozen' = FALSE
  /\ IF MUTANT_O_UNFREEZE_DROPS_WAKES
     THEN \* Mutant (o): wrongly drops wakes/reminders stored while frozen!
          /\ delivery' = [m \in TurnMembers |-> IF delivery[m] = "runnable_wake" THEN "none" ELSE delivery[m]]
          /\ wakeIsReminder' = [m \in TurnMembers |-> FALSE]
     ELSE UNCHANGED <<delivery, wakeIsReminder>>
  /\ UNCHANGED <<mState, turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rShares, rWasted, rHasResult, rHeld, rReleaseCount,
                 ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* FT-S2: Running turn fails (retryable / usage_limit wait vs fatal -> park failed).
TurnFails(m, kind) ==
  /\ MODE = "CORE"
  /\ disruptionsLeft > 0
  /\ m \in {coord, w1}
  /\ mState[m] = "running"
  /\ kind \in (IF m = w1 THEN {"retry_or_usage", "fatal"} ELSE {"fatal"})
  /\ disruptionsLeft' = disruptionsLeft - 1
  /\ turnByReminder' = [turnByReminder EXCEPT ![m] = FALSE]
  /\ madeProgress' = [madeProgress EXCEPT ![m] = {}]
  /\ fl2UsedInTurn' = [fl2UsedInTurn EXCEPT ![m] = FALSE]
  /\ IF kind = "retry_or_usage" /\ retriesUsed[m] < MAX_RETRYABLE_RETRIES THEN
       /\ mState' = [mState EXCEPT ![m] = "retrying"]
       /\ retriesUsed' = [retriesUsed EXCEPT ![m] = @ + 1]
       /\ delivery' = [delivery EXCEPT ![m] = "runnable_wake"]
       /\ wakeIsReminder' = [wakeIsReminder EXCEPT ![m] = turnByReminder[m]]
     ELSE
       \* Park failed for the user (mirroring ST1 paused): NO pending wake (unless mutant n)!
       /\ mState' = [mState EXCEPT ![m] = "failed"]
       /\ delivery' = [delivery EXCEPT ![m] =
            IF MUTANT_N_FAILED_BLOCKS_QS1 THEN "runnable_wake"
            ELSE IF delivery[m] = "in_flight_steer" THEN "kept_ping"
            ELSE "none"]
       /\ wakeIsReminder' = [wakeIsReminder EXCEPT ![m] = FALSE]
       /\ UNCHANGED retriesUsed
  /\ UNCHANGED <<pendingRevive, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rHeld, rReleaseCount, frozen, ctrlRunning, ctrlNotes, ctrlPinged,
                 notesLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Automatic retry timer or usage_limit resetAt arrives -> transitions back to parked with runnable_wake.
AutoRetryOrUsageResumes(m) ==
  /\ ~frozen
  /\ m \in TurnMembers
  /\ mState[m] \in {"retrying", "usage_wait"}
  /\ mState' = [mState EXCEPT ![m] = ComputeParkedKind(rShares, rFor, rSender, rHeld, nextReq, m)]
  /\ delivery' = [delivery EXCEPT ![m] = "runnable_wake"]
  /\ UNCHANGED <<wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive,
                 retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rShares, rWasted, rHasResult, rHeld, rReleaseCount,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* ---- Control System (CT1, HB1, DA3, ST1 UserStopControl, FT-S2 CtrlFail) ----

HasControlTrigger ==
  \/ ctrlNotes > 0
  \/ ctrlPinged
  \/ \E r \in AllocReqs(nextReq) : rHeld[r] = "pending_ctrl"

StartControlRun ==
  /\ ~frozen
  /\ ~ctrlRunning
  /\ \A x \in TurnMembers : mState[x] /= "running"
  /\ HasControlTrigger
  /\ ctrlRunning' = TRUE
  /\ ctrlNotes' = 0
  /\ ctrlPinged' = FALSE
  /\ rHeld' = [r \in ReqIds |-> IF rHeld[r] = "pending_ctrl" THEN "deciding" ELSE rHeld[r]]
  /\ UNCHANGED <<mState, delivery, wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn,
                 pendingRevive, retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rReleaseCount, frozen, notesLeft, disruptionsLeft,
                 reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Control continues a deciding CT1 chain r in requester's name (M1: open-only for inheritance!).
ControlContinueChain(r, target) ==
  /\ ctrlRunning
  /\ r \in AllocReqs(nextReq)
  /\ rHeld[r] = "deciding"
  /\ rContDepth[r] < MAX_CONTINUATIONS
  /\ nextReq <= MAX_REQS
  /\ target \in Workers
  /\ (IF MODE = "CONTROL"
      THEN (rContDepth[r] = 0 => target = w2) /\ (rContDepth[r] = 1 => target = w1)
      ELSE target = w2)
  /\ mState[target] /= "ended"
  /\ target /= rSender[r]
  /\ LET nr == nextReq
         reqOwner == rSender[r]
         \* M1: inherit ONLY currently open obligations from rFor[r].
         openFor == { o \in rFor[r] : rShares[o][reqOwner] \in {"open", "stuck"} }
         newShares == [rShares EXCEPT ![nr] =
                         [x \in ShareTargets |-> IF x = target THEN "open" ELSE "none"]]
         newSender == [rSender EXCEPT ![nr] = reqOwner]
         newFor == [rFor EXCEPT ![nr] = openFor]
         newHeld == [rHeld EXCEPT ![r] = "released", ![nr] = "none"]
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, {target} \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, newShares, newFor, newSender, newHeld, nextReq + 1, FALSE)
     IN /\ nextReq' = nextReq + 1
        /\ rSender' = newSender
        /\ rByCtrl' = [rByCtrl EXCEPT ![nr] = TRUE]
        /\ rUntil' = [rUntil EXCEPT ![nr] = "all"]
        /\ rFor' = newFor
        /\ rHandoff' = [rHandoff EXCEPT ![nr] = "with_ctrl"]
        /\ rContDepth' = [rContDepth EXCEPT ![nr] = rContDepth[r] + 1]
        /\ rCands' = [rCands EXCEPT ![nr] = {}]
        /\ rHasDeadline' = [rHasDeadline EXCEPT ![nr] = FALSE]
        /\ rShares' = newShares
        /\ rHasResult' = [rHasResult EXCEPT ![nr] = TRUE]  \* Prior stage already had a result
        /\ rHeld' = newHeld
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 rWasted, rReleaseCount, frozen, ctrlRunning, ctrlNotes, ctrlPinged,
                 notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Control explicitly releases a deciding chain r back to its requester.
ControlReleaseChain(r) ==
  /\ ctrlRunning
  /\ r \in AllocReqs(nextReq)
  /\ rHeld[r] = "deciding"
  /\ LET newHeld == [rHeld EXCEPT ![r] = "released"]
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, {rSender[r]} \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, rShares, rFor, rSender, newHeld, nextReq, FALSE)
     IN /\ rHeld' = newHeld
        /\ rReleaseCount' = [rReleaseCount EXCEPT ![r] = @ + 1]
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 frozen, ctrlRunning, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Control ends normally (core auto-releases any deciding chains it left undecided, CT1).
ControlEnds ==
  /\ ctrlRunning
  /\ LET undec == { r \in AllocReqs(nextReq) : rHeld[r] = "deciding" }
         newHeld == [r \in ReqIds |-> IF r \in undec THEN "released" ELSE rHeld[r]]
         newRel == [r \in ReqIds |-> IF r \in undec THEN rReleaseCount[r] + 1 ELSE rReleaseCount[r]]
         reqs == { rSender[r] : r \in undec }
         pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, reqs \cap TurnMembers)
         recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, rShares, rFor, rSender, newHeld, nextReq, FALSE)
     IN /\ ctrlRunning' = FALSE
        /\ rHeld' = newHeld
        /\ rReleaseCount' = newRel
        /\ mState' = recomp.st
        /\ delivery' = recomp.del
        /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 frozen, ctrlNotes, ctrlPinged, notesLeft, disruptionsLeft, reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* Control run fails (CT1, FT-S2) -> releases undecided chains (unless mutant h)!
ControlFails ==
  /\ ctrlRunning
  /\ disruptionsLeft > 0
  /\ disruptionsLeft' = disruptionsLeft - 1
  /\ ctrlRunning' = FALSE
  /\ LET undec == { r \in AllocReqs(nextReq) : rHeld[r] = "deciding" }
     IN IF MUTANT_H_CTRL_FAIL_HOLDS THEN
          UNCHANGED <<rHeld, rReleaseCount, mState, delivery, wakeIsReminder>>
        ELSE
          LET newHeld == [r \in ReqIds |-> IF r \in undec THEN "released" ELSE rHeld[r]]
              newRel == [r \in ReqIds |-> IF r \in undec THEN rReleaseCount[r] + 1 ELSE rReleaseCount[r]]
              reqs == { rSender[r] : r \in undec }
              pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, reqs \cap TurnMembers)
              recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, rShares, rFor, rSender, newHeld, nextReq, FALSE)
          IN /\ rHeld' = newHeld
             /\ rReleaseCount' = newRel
             /\ mState' = recomp.st
             /\ delivery' = recomp.del
             /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 frozen, ctrlNotes, ctrlPinged, notesLeft,
                 reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* User stops a control run (ST1, CT1) -> releases undecided chains (unless mutant l)!
UserStopControl ==
  /\ ctrlRunning
  /\ disruptionsLeft > 0
  /\ disruptionsLeft' = disruptionsLeft - 1
  /\ ctrlRunning' = FALSE
  /\ LET undec == { r \in AllocReqs(nextReq) : rHeld[r] = "deciding" }
     IN IF MUTANT_L_CTRL_STOP_HOLDS THEN
          UNCHANGED <<rHeld, rReleaseCount, mState, delivery, wakeIsReminder>>
        ELSE
          LET newHeld == [r \in ReqIds |-> IF r \in undec THEN "released" ELSE rHeld[r]]
              newRel == [r \in ReqIds |-> IF r \in undec THEN rReleaseCount[r] + 1 ELSE rReleaseCount[r]]
              reqs == { rSender[r] : r \in undec }
              pinged == ApplyPingDelivery(mState, delivery, wakeIsReminder, reqs \cap TurnMembers)
              recomp == RecomputeParked(mState, pinged.del, pinged.wakeRem, rShares, rFor, rSender, newHeld, nextReq, FALSE)
          IN /\ rHeld' = newHeld
             /\ rReleaseCount' = newRel
             /\ mState' = recomp.st
             /\ delivery' = recomp.del
             /\ wakeIsReminder' = recomp.wakeRem
  /\ UNCHANGED <<turnByReminder, madeProgress, fl2UsedInTurn, pendingRevive, retriesUsed,
                 nextReq, rSender, rByCtrl, rUntil, rFor, rHandoff, rContDepth,
                 rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 frozen, ctrlNotes, ctrlPinged, notesLeft,
                 reportedStuck, mgrNotifiedStuck,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* ---- QS1 Global Stall Detection (QS-A, H1, ST1, FT-S2) ----

ActionableStuckShares ==
  { <<r, m>> \in AllocReqs(nextReq) \X ShareTargets :
      /\ rShares[r][m] = "stuck"
      /\ (IF rSender[r] \notin TurnMembers THEN TRUE ELSE mState[rSender[r]] \notin {"paused", "failed"}) }

TrueQuiet ==
  /\ \A m \in TurnMembers : mState[m] \notin {"running", "retrying", "usage_wait"}
  /\ ~ctrlRunning
  /\ ~HasControlTrigger
  /\ \A r \in AllocReqs(nextReq) : rHeld[r] /= "deciding"
  /\ \A m \in TurnMembers : delivery[m] \notin {"runnable_wake", "in_flight_steer"}

EffectiveQuietForQS1 ==
  /\ TrueQuiet
  /\ (~MUTANT_F_DEADLINE_BLOCKS_QS1 \/ ~\E r \in AllocReqs(nextReq) : rHasDeadline[r] /\ ReqHasActiveShare(rShares, r))
  /\ (~MUTANT_K_PAUSED_PING_BLOCKS_QS1 \/ ~\E m \in TurnMembers : mState[m] = "paused" /\ delivery[m] = "kept_ping")
  /\ (~MUTANT_N_FAILED_BLOCKS_QS1 \/ ~\E m \in TurnMembers : mState[m] = "failed")

CheckQS1Stall ==
  /\ ~frozen
  /\ EffectiveQuietForQS1
  /\ ActionableStuckShares \ reportedStuck /= {}
  /\ reportedStuck' = reportedStuck \cup ActionableStuckShares
  /\ mgrNotifiedStuck' = mgrNotifiedStuck \cup ActionableStuckShares
  /\ UNCHANGED <<mState, delivery, wakeIsReminder, turnByReminder, madeProgress, fl2UsedInTurn,
                 pendingRevive, retriesUsed, nextReq, rSender, rByCtrl, rUntil, rFor,
                 rHandoff, rContDepth, rCands, rHasDeadline, rShares, rWasted, rHasResult,
                 rHeld, rReleaseCount, frozen, ctrlRunning, ctrlNotes, ctrlPinged,
                 notesLeft, disruptionsLeft,
                 badCtrlOnHandedBack, badAO4Ranking, badBroadcastRevive>>

\* ---- Next-State Relation & Fairness ----

Next ==
  \/ \E m \in TurnMembers :
       \/ DispatchWake(m)
       \/ TurnEnds(m)
       \/ AutoRetryOrUsageResumes(m)
  \/ /\ nextReq <= MAX_REQS
     /\ \E a \in ({user} \cup { m \in TurnMembers : mState[m] = "running" }) :
          \E tgts \in ValidTargetsFor(a),
             u \in (IF MODE = "CORE" THEN {"all", "any"} ELSE {"all"}),
             fl \in ({{}} \cup {{o} : o \in OpenOwesOf(rShares, nextReq, a)}),
             ho \in (IF MODE = "CONTROL" THEN {TRUE} ELSE {FALSE}),
             dl \in (IF MODE = "FL2" THEN {FALSE} ELSE {FALSE, TRUE}) :
            PostRequest(a, tgts, u, fl, ho, dl)
  \/ \E a \in ({user} \cup { m \in TurnMembers : mState[m] = "running" }) :
       \E r \in OpenOwesOf(rShares, nextReq, a) \cup { q \in AllocReqs(nextReq) : rShares[q][a] = "stuck" },
          dec \in {FALSE, TRUE}, ur2 \in {FALSE, TRUE} :
         PostAnswerOrDecline(a, r, dec, ur2)
  \/ \E a \in ({user} \cup { m \in TurnMembers : mState[m] = "running" }) :
       \E r \in AllocReqs(nextReq),
          st \in ({ctrl} \cup ShareTargets) :
         CancelShareOrRequest(a, r, st)
  \/ \E a \in { m \in TurnMembers : mState[m] = "running" /\ ~fl2UsedInTurn[m] } :
       \E r \in AllocReqs(nextReq) :
         /\ rSender[r] = a
         /\ \E nl \in SUBSET OpenOwesOf(rShares, nextReq, a) :
              FL2ChangeFor(a, r, nl)
  \/ /\ notesLeft > 0
     /\ \/ \E a \in ({user} \cup { m \in TurnMembers : mState[m] = "running" }),
              t \in TurnMembers :
             DirectPingOrUserSpeak(a, t)
        \/ \E a \in ({user} \cup { m \in {coord} : mState[m] = "running" }) :
             ManagerBroadcastNote(a)
        \/ \E a \in { m \in Workers : mState[m] = "running" } :
             PostControlNote(a)
  \/ \E r \in AllocReqs(nextReq) : DeadlinePasses(r)
  \/ /\ MODE \in {"CORE", "CONTROL"}
     /\ \E r \in AllocReqs(nextReq), m \in Workers : BL2LoseAccess(r, m)
  \/ /\ disruptionsLeft > 0
     /\ \/ \E m \in { x \in TurnMembers : mState[x] = "running" } : UserStopMember(m)
        \/ /\ MODE = "CORE"
           /\ \E m \in Workers : UserArchiveWorker(m)
        \/ UserStopControl
        \/ /\ MODE = "CORE" /\ ~frozen /\ FreezeSwarm
        \/ /\ MODE = "CORE"
           /\ \E m \in { x \in TurnMembers : mState[x] = "running" },
                 k \in {"retry_or_usage", "fatal"} :
                TurnFails(m, k)
        \/ ControlFails
  \/ /\ frozen /\ UnfreezeSwarm
  \/ /\ ~frozen /\ ~ctrlRunning /\ StartControlRun
  \/ /\ ctrlRunning
     /\ \/ \E r \in AllocReqs(nextReq), t \in Workers : ControlContinueChain(r, t)
        \/ \E r \in AllocReqs(nextReq) : ControlReleaseChain(r)
        \/ ControlEnds
  \/ CheckQS1Stall

CoreProgress ==
  \/ UnfreezeSwarm
  \/ StartControlRun
  \/ ControlEnds
  \/ CheckQS1Stall
  \/ \E m \in TurnMembers :
       \/ DispatchWake(m)
       \/ TurnEnds(m)
       \/ AutoRetryOrUsageResumes(m)

Fairness == WF_vars(CoreProgress)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ---- Safety Invariants (FM1) ----

\* CY1: The active for-graph has no cycle.
InvAcyclicForGraph == ~HasForCycle(rFor, ActiveReqSet(rShares, rHeld, nextReq))

\* F1: Every open Request of a non-Manager serves at least one open obligation of its sender.
InvF1NonManagerRequestsServeOpen ==
  \A r \in AllocReqs(nextReq) :
    (ReqIsOpen(rShares, rHeld, r) /\ ~IsManager(rSender[r])) =>
      \E o \in rFor[r] : rShares[o][rSender[r]] \in {"open", "stuck"}

\* AO4: Every until:any Request has at most one open/stuck share at a time.
InvUntilAnyAtMostOneOpen ==
  \A r \in AllocReqs(nextReq) :
    rUntil[r] = "any" =>
      Cardinality({ x \in ShareTargets : rShares[r][x] \in {"open", "stuck"} }) <= 1

\* EP1: An ended member owes nothing and has no open sent Request.
InvEndedOwesNothing ==
  \A m \in TurnMembers :
    mState[m] = "ended" =>
      AnyOwesOf(rShares, nextReq, m) = {} /\ ~MemberHasSentOpen(rShares, rSender, rHeld, nextReq, m)

\* CT1 / HB1: Held settlement ping released at most once; control never runs on handed-back chain;
\* no chain stays stuck in 'deciding' once the control run has ended/failed/stopped.
InvCT1AndHB1 ==
  /\ ~badCtrlOnHandedBack
  /\ \A r \in AllocReqs(nextReq) : rReleaseCount[r] <= 1
  /\ (~ctrlRunning => \A r \in AllocReqs(nextReq) : rHeld[r] /= "deciding")

\* RC1: No obligation exceeds MAX_WASTED_REMINDERS wasted reminders.
InvWastedRemindersBounded ==
  \A r \in AllocReqs(nextReq), m \in ShareTargets : rWasted[r][m] <= MAX_WASTED_REMINDERS

\* FT-S2: A member parked failed keeps no runnable_wake.
InvFailedHasNoPendingWake ==
  \A m \in TurnMembers : mState[m] = "failed" => delivery[m] /= "runnable_wake"

\* H5 & H2-A action invariants.
InvAO4RankingAndNoBroadcastRevive == ~badAO4Ranking /\ ~badBroadcastRevive

\* Transitive wait-on-user/paused/failed chain (EXCLUDING stuck shares as recursive sinks, catching mutant a!).
WaitsOnUserOrHeldSet ==
  LET base == { <<r, m>> \in AllocReqs(nextReq) \X ShareTargets :
                  /\ rShares[r][m] = "open"
                  /\ (m = user \/ (m \in TurnMembers /\ mState[m] \in {"paused", "failed"})) }
  IN IF base = {} THEN {}
     ELSE LET step(S) == S \cup { <<r, m>> \in AllocReqs(nextReq) \X TurnMembers :
                                    /\ rShares[r][m] = "open"
                                    /\ \E r2 \in AllocReqs(nextReq), m2 \in ShareTargets :
                                         /\ rSender[r2] = m
                                         /\ r \in rFor[r2]
                                         /\ <<r2, m2>> \in S }
              s1 == step(base)
              s2 == IF s1 = base THEN s1 ELSE step(s1)
          IN IF s2 = s1 THEN s2 ELSE step(s2)

\* FM1 / QS1 Safety: while not frozen and quiet, every open share is either itself stuck
\* or waits down its for-chain on user, a paused member, or a failed member; QS1 trigger is not
\* falsely blocked by future deadlines, paused kept_pings, or failed members; and an eligible
\* ephemeral member is already ended.
InvQS1Sound ==
  (~frozen /\ TrueQuiet) =>
    /\ \A r \in AllocReqs(nextReq), m \in ShareTargets :
         rShares[r][m] = "open" => <<r, m>> \in WaitsOnUserOrHeldSet
    /\ (ActionableStuckShares /= {} => EffectiveQuietForQS1)
    /\ ( (mState[w2] \in {"dormant", "waiting", "stalled"} /\
          AnyOwesOf(rShares, nextReq, w2) = {} /\
          ~MemberHasSentOpen(rShares, rSender, rHeld, nextReq, w2) /\
          delivery[w2] = "none")
         => FALSE )

\* ---- Liveness Properties (FM1, compact 4-branch formulation) ----

\* Every open share eventually settles, waits down its chain on user/paused/failed,
\* or goes stuck and notifies a Manager or the user.
LiveOpenSharesResolve ==
  []<>( \A r \in AllocReqs(nextReq), m \in ShareTargets :
          /\ (rShares[r][m] = "open" => <<r, m>> \in WaitsOnUserOrHeldSet)
          /\ ( (rShares[r][m] = "stuck" /\
                (IF rSender[r] \notin TurnMembers THEN TRUE ELSE mState[rSender[r]] \notin {"paused", "failed"}))
               => <<r, m>> \in mgrNotifiedStuck ) )

\* Every held CT1 settlement is eventually released or dropped.
LiveHeldSettlementsResolve ==
  []<>( \A r \in AllocReqs(nextReq) : rHeld[r] \notin {"pending_ctrl", "deciding"} )

\* QS1 Liveness: whenever not frozen and quiet, every actionable stuck share is eventually reported to user.
LiveQS1StallReported ==
  []<>( (~frozen /\ TrueQuiet) => (ActionableStuckShares \subseteq reportedStuck) )

\* EP1 Liveness: once spawned, an ephemeral member eligible to end eventually ends.
LiveEphemeralEnds ==
  []<>( mState[w2] \in {"unspawned", "ended", "paused", "failed", "running", "retrying", "usage_wait"}
        \/ AnyOwesOf(rShares, nextReq, w2) /= {}
        \/ MemberHasSentOpen(rShares, rSender, rHeld, nextReq, w2)
        \/ delivery[w2] /= "none" )

=============================================================================
