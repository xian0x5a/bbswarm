# bbswarm TLA+ Model Checking (`FM1` / `M2`)

This directory contains the formal TLA+ specifications, TLC configurations, and teeth-check mutants for the deterministic core of `bbswarm` (`docs/protocol.md`, `FM1`).

## Toolchain

Verified with:

- **JDK:** Eclipse Temurin OpenJDK `21.0.13.1+2-LTS` (any JDK 11+ works)
- **TLC:** `tla2tools.jar` (`TLC2 Version 2026.12.24.010009`, rev `8650790`)

## Spec Split (`H7`)

The model is split into three small specs so TLC completes quickly and liveness checking stays sound:

1. **`BbswarmCore.tla`** (`BbswarmCore.cfg`, `BbswarmControl.cfg`, `BbswarmFL2.cfg`) — **Safety + Liveness, NO `SYMMETRY`** (TLC liveness checking is unsound under symmetry). Per-member host delivery is abstracted to `{"none", "runnable_wake", "in_flight_steer", "kept_ping"}`.
   - `BbswarmCore.cfg` (`MODE = "CORE"`): general swarm protocol (`MAX_REQS = 3`, `MAX_NOTES = 1`, `MAX_WASTED_REMINDERS = 1`, `MAX_RETRYABLE_RETRIES = 1`, `MAX_DISRUPTIONS = 1`, `ST1`, `H1` freeze/unfreeze, `FT-S2`, `AO4`/`H5`, `CY1`, `RV2`/`H2-A`, `TL2`, `BL2` nondeterministic cancel, `EP1`, `QS1`/`QS-A`).
   - `BbswarmControl.cfg` (`MODE = "CONTROL"`): focused multi-stage `CT1`/`HB1`/`DA3` check (`MAX_REQS = 4`, `MAX_NOTES = 1`, `MAX_CONTINUATIONS = 2`, `MAX_DISRUPTIONS = 1`, Stage 2+ release, second continuation, `TL2`/`BL2`/`UR2`/stuck handbacks, `#control` Note, Stop/failure mid-Stage 2, user cancel during `control`).
   - `BbswarmFL2.cfg` (`MODE = "FL2"`): focused `FL2`/`RC1` check at the real `MAX_WASTED_REMINDERS = 2` bound (`MAX_REQS = 3`, `MAX_DISRUPTIONS = 1`, link swapping across two open obligations `{1} <-> {2}` and `CY1` cycle guard).
2. **`BbswarmAdapter.tla`** (`BbswarmAdapter.cfg`) — **Safety + Liveness, NO `SYMMETRY`**. Single-member host delivery handshake: steer vs queue fallback, UI-blocking dialog holds (`M5`), Stop dropping unread steers (`ST1`), failed turns holding unread pings & respecting held user messages (`FT-S2`, `M2`), two-phase `dispatching -> delivered` crash recovery (`M2`), detached background commands (`DC-A`, `G6`), and `EP1` checked strictly after P5 turn-end continuation (`H3`).
3. **`BbswarmBoards.tla`** (`BbswarmBoards.cfg`) — **Safety only, `SYMMETRY SymWorkers`** strictly on `Workers = {w1, w2}` with symmetric `Init` (`topicCreator \in Workers`). Covers `#main`, `#control`, ordinary board `TOPIC` (`open`, `private`, `stale`, `creator`), DM boards (`{coord, w1}`, `{coord, w2}`, `{w1, w2}`, `DP1`), `I6`, `BK`/`L2`, `SB3`, `BL2`, `BL3` (`sealed: true`), structured `refs` `CTB3` (`M3`), `RE1` (`M3`), and `EP1` board cleanup / `@board` excluding `ended` (`H3`).

## How to Run

Always run TLC with `-deadlock` (a quiet settled swarm is a valid end state; stalls are checked via `InvQS1Sound` and `LiveQS1StallReported`):

```bash
TLC="java -XX:+UseParallelGC -cp /path/to/tla2tools.jar tlc2.TLC -workers auto"
METADIR=/tmp/bbswarm-tlc-meta

# Valid specs (all must exit 0 with "No error has been found")
$TLC -deadlock -cleanup -noTE -checkpoint 0 -lncheck final -metadir "$METADIR/adapter" -config model/BbswarmAdapter.cfg model/BbswarmAdapter.tla
$TLC -deadlock -cleanup -noTE -checkpoint 0 -metadir "$METADIR/boards"  -config model/BbswarmBoards.cfg  model/BbswarmBoards.tla
$TLC -deadlock -cleanup -noTE -checkpoint 0 -lncheck final -metadir "$METADIR/core"    -config model/BbswarmCore.cfg    model/BbswarmCore.tla
$TLC -deadlock -cleanup -noTE -checkpoint 0 -lncheck final -metadir "$METADIR/control" -config model/BbswarmControl.cfg model/BbswarmCore.tla
$TLC -deadlock -cleanup -noTE -checkpoint 0 -lncheck final -metadir "$METADIR/fl2"     -config model/BbswarmFL2.cfg     model/BbswarmCore.tla

# Run a mutant (every mutant MUST fail TLC with a non-zero exit code)
$TLC -deadlock -cleanup -noTE -checkpoint 0 -lncheck final -metadir "$METADIR/mutant_a" -config model/mutants/a_stuck_serves.cfg model/BbswarmCore.tla
```

## Property-to-Protocol Mapping

| Spec | Property | Kind | Protocol Rule |
|---|---|---|---|
| `BbswarmCore` | `InvAcyclicForGraph` | Safety | `CY1` (P6) |
| `BbswarmCore` | `InvF1NonManagerRequestsServeOpen` | Safety | `F1`, `CC3` (P3, P4) |
| `BbswarmCore` | `InvUntilAnyAtMostOneOpen` | Safety | `AO4` (P3) |
| `BbswarmCore` | `InvEndedOwesNothing` | Safety | `EP1` (P4) |
| `BbswarmCore` | `InvCT1AndHB1` | Safety | `CT1`, `HB1` (P10) |
| `BbswarmCore` | `InvWastedRemindersBounded` | Safety | `RC1` (P4) |
| `BbswarmCore` | `InvFailedHasNoPendingWake` | Safety | `FT-S2`, `QS1` (P6, P7) |
| `BbswarmCore` | `InvAO4RankingAndNoBroadcastRevive` | Safety | `H5` (`AO4`), `H2-A` (`RV2`) (P3, P4) |
| `BbswarmCore` | `InvQS1Sound` | Safety | `QS1`/`QS-A`, `H1`, `ST1`, `FT-S2` (P6, P7) |
| `BbswarmCore` | `LiveOpenSharesResolve` | Liveness | `FM1`, `RC1`, `FL2`, `H1` (P4, P6, P7) |
| `BbswarmCore` | `LiveHeldSettlementsResolve` | Liveness | `CT1`, `ST1`, `FT-S2` (P7, P10) |
| `BbswarmCore` | `LiveQS1StallReported` | Liveness | `QS1`/`QS-A`, `TL2`, `ST1`, `FT-S2` (P3, P6, P7) |
| `BbswarmCore` | `LiveEphemeralEnds` | Liveness | `EP1` (P4) |
| `BbswarmAdapter` | `InvNoSendDuringDialog` | Safety | `M5` `isBlockedOnUserUI` (P7) |
| `BbswarmAdapter` | `InvNoRetryAheadOfUserHeld` | Safety | `M2` user `queueHeld` (P7) |
| `BbswarmAdapter` | `InvNoLostPings` | Safety | `ST1`, `FT-S2`, `M2` (P5, P7) |
| `BbswarmAdapter` | `InvEndedNoPendingWork` | Safety | `H3`, `EP1`, `DC-A` (P4, P7) |
| `BbswarmAdapter` | `InvDispatchConsistent` | Safety | `M2` two-phase `dispatching -> delivered` (P7) |
| `BbswarmAdapter` | `LivePingsDeliveredOrUserHeld` | Liveness | `DL2`, `ST1`, `FT-S2` (P5, P7) |
| `BbswarmAdapter` | `LiveEphemeralEnds` | Liveness | `EP1`, `H3` (P4, P7) |
| `BbswarmBoards` | `InvNoOpenShareWithoutPostRight` | Safety | `BL2` (P2) |
| `BbswarmBoards` | `InvSealedAnswersHidden` | Safety | `BL3` `sealed: true` (P3) |
| `BbswarmBoards` | `InvMainNeverPrivateOrLocked` | Safety | `P2`, `BL2` |
| `BbswarmBoards` | `InvPrivateAlwaysInviteOnly` | Safety | `I6`, `BL2` (P2) |
| `BbswarmBoards` | `InvDMMembersFixed` | Safety | `N2`, `DP1` (P2) |
| `BbswarmBoards` | `InvUserAndCtrlNeverOnBoards` | Safety | `UM1`, `DA3` (P9, P10) |
| `BbswarmBoards` | `InvEndedLeftNonDMBoardsAndOwesNothing` | Safety | `EP1`, `H3` (P2, P4) |
| `BbswarmBoards` | `InvUntilAnyAtMostOneOpen` | Safety | `AO4` (P3) |
| `BbswarmBoards` | `InvNoSelfOrCtrlShare` | Safety | `G2`, `DA3` (P3, P10) |
| `BbswarmBoards` | `InvActionGuards` | Safety | `BK`/`L2`, `CTB3`/`M3`, `RE1`/`M3` (P2, P3) |

## Teeth-Check Mutants (`(a)`–`(s)`)

| ID | Config | Spec | Injected Trap | Protocol Rule |
|---|---|---|---|---|
| (a) | `mutants/a_stuck_serves.cfg` | `BbswarmCore` | Stuck share keeps serving requester's obligation | `RC1`, `P4` |
| (b) | `mutants/b_turnend_recompute.cfg` | `BbswarmCore` | Parked states recomputed only at turn ends | `P4` (2026-12-18) |
| (c) | `mutants/c_turnend_ep1.cfg` | `BbswarmCore` | `EP1` checked only at turn ends | `EP1` |
| (d) | `mutants/d_no_bl2_cancel.cfg` | `BbswarmBoards` | No `BL2` cancel on leave/remove/privatize | `BL2` |
| (e) | `mutants/e_no_cc3_guard.cfg` | `BbswarmCore` | No `CC3` Answer guard | `CC3`, `F1` |
| (f) | `mutants/f_deadline_blocks_qs1.cfg` | `BbswarmCore` | Future deadline holds `QS1` back | `QS1`, `TL2` |
| (g) | `mutants/g_allow_for_cycle.cfg` | `BbswarmCore` | `for` link may close a loop | `CY1` |
| (h) | `mutants/h_ctrl_fail_holds.cfg` | `BbswarmCore` | Undecided chains not released after failed `control` run | `CT1`, `FT-S2` |
| (i) | `mutants/i_fl2_resets_rc1.cfg` | `BbswarmCore` | Changed `for` link resets wasted-reminder count | `RC1`, `FL2` |
| (j) | `mutants/j_ctrl_on_handed_back.cfg` | `BbswarmCore` | `control` still runs for a handed-back chain | `HB1` |
| (k) | `mutants/k_paused_ping_blocks_qs1.cfg` | `BbswarmCore` | Kept ping on paused member counts as pending wake | `QS1`, `ST1` |
| (l) | `mutants/l_ctrl_stop_holds.cfg` | `BbswarmCore` | Stopping a `control` run leaves undecided chains held | `CT1`, `ST1` |
| (m) | `mutants/m_failed_drops_ping.cfg` | `BbswarmAdapter` | Unread ping on failed turn counts as delivered | `FT-S2` |
| (n) | `mutants/n_failed_blocks_qs1.cfg` | `BbswarmCore` | Member parked `failed` keeps pending wake / blocks `QS1` | `QS1`, `FT-S2` |
| (o) | `mutants/o_unfreeze_drops_wakes.cfg` | `BbswarmCore` | Unfreezing swarm drops wakes generated while frozen | `H1`, `QS1` |
| (p) | `mutants/p_ao4_picks_paused.cfg` | `BbswarmCore` | `AO4` picks `paused`/`failed` ahead of `dormant` | `H5`, `AO4` |
| (q) | `mutants/q_ep1_early_archive.cfg` | `BbswarmAdapter` | `EP1` archives before missed steer / buffered ping runs | `H3`, `EP1` |
| (r) | `mutants/r_broadcast_revives.cfg` | `BbswarmCore` (`CORE`) | Manager `@main`/`@board` broadcast revives stuck shares | `H2-A`, `RV2` |
| (s) | `mutants/s_bl3_sealed_leak.cfg` | `BbswarmBoards` | Answerer reads sibling Answer on open `sealed: true` Request | `BL3` |

## Verified Run Results (2026-12-23)

Verified with OpenJDK `21.0.13.1+2-LTS` and `TLC2 Version 2026.12.24.010009` (rev `8650790`):

### Valid Specs (5 / 5 Passed, 0 Errors)

| Config | Spec | Checking | States Generated | Distinct States | Depth | Duration | Result |
|---|---|---|---:|---:|---:|---:|---|
| `BbswarmCore.cfg` | `BbswarmCore.tla` (`MODE="CORE"`) | Safety + Liveness (no symmetry) | 9,197,775 | 3,714,146 | 43 | 04m 25s | **PASS** (`exit 0`) |
| `BbswarmControl.cfg` | `BbswarmCore.tla` (`MODE="CONTROL"`) | Safety + Liveness (no symmetry) | 137,864 | 63,444 | 28 | 05s | **PASS** (`exit 0`) |
| `BbswarmFL2.cfg` | `BbswarmCore.tla` (`MODE="FL2"`) | Safety + Liveness (no symmetry) | 5,237 | 2,325 | 32 | 00s | **PASS** (`exit 0`) |
| `BbswarmAdapter.cfg` | `BbswarmAdapter.tla` | Safety + Liveness (no symmetry) | 84,610 | 21,353 | 18 | 00s | **PASS** (`exit 0`) |
| `BbswarmBoards.cfg` | `BbswarmBoards.tla` | Safety (`SYMMETRY SymWorkers`) | 557,767,898 | 7,267,552 | 18 | 04m 52s | **PASS** (`exit 0`) |

### Teeth-Check Mutants (19 / 19 Caught)

| ID | Base Config | Exit | Violated Property | States Generated | Distinct States | Duration | Verdict |
|---|---|---:|---|---:|---:|---:|---|
| (a) | `BbswarmCore` | 12 | `InvQS1Sound` | 18,044 | 9,851 | 02s | **CAUGHT** |
| (b) | `BbswarmCore` | 12 | `InvQS1Sound` | 1,816 | 1,073 | 01s | **CAUGHT** |
| (c) | `BbswarmCore` | 12 | `InvQS1Sound` | 14,819 | 8,250 | 02s | **CAUGHT** |
| (d) | `BbswarmBoards` | 12 | `InvNoOpenShareWithoutPostRight` | 112,435 | 21,997 | 02s | **CAUGHT** |
| (e) | `BbswarmCore` | 12 | `InvF1NonManagerRequestsServeOpen` | 2,318 | 1,237 | 01s | **CAUGHT** |
| (f) | `BbswarmCore` | 12 | `InvQS1Sound` | 129,890 | 65,144 | 11s | **CAUGHT** |
| (g) | `BbswarmCore` | 12 | `InvAcyclicForGraph` | 10,051 | 5,653 | 02s | **CAUGHT** |
| (h) | `BbswarmControl` | 12 | `InvCT1AndHB1` | 1,421 | 826 | 01s | **CAUGHT** |
| (i) | `BbswarmFL2` | 13 | `LiveOpenSharesResolve` (temporal) | 3,562 | 1,640 | 01s | **CAUGHT** |
| (j) | `BbswarmControl` | 12 | `InvCT1AndHB1` | 694 | 412 | 00s | **CAUGHT** |
| (k) | `BbswarmCore` | 12 | `InvQS1Sound` | 35,225 | 18,893 | 04s | **CAUGHT** |
| (l) | `BbswarmControl` | 12 | `InvCT1AndHB1` | 1,704 | 986 | 01s | **CAUGHT** |
| (m) | `BbswarmAdapter` | 12 | `InvNoLostPings` | 1,459 | 726 | 00s | **CAUGHT** |
| (n) | `BbswarmCore` | 12 | `InvFailedHasNoPendingWake` | 67 | 54 | 00s | **CAUGHT** |
| (o) | `BbswarmCore` | 12 | `InvQS1Sound` | 103 | 68 | 00s | **CAUGHT** |
| (p) | `BbswarmCore` | 12 | `InvAO4RankingAndNoBroadcastRevive` | 8,763 | 5,032 | 02s | **CAUGHT** |
| (q) | `BbswarmAdapter` | 12 | `InvEndedNoPendingWork` | 140 | 72 | 00s | **CAUGHT** |
| (r) | `BbswarmCore` | 12 | `InvAO4RankingAndNoBroadcastRevive` | 145 | 99 | 00s | **CAUGHT** |
| (s) | `BbswarmBoards` | 12 | `InvSealedAnswersHidden` | 258,158 | 33,066 | 03s | **CAUGHT** |
