# Trust-Based Verbatim Policy Delivery (`CP1-V`)

`CP1-V` replaces routine post-hoc `control` Policy enforcement with direct, core-mediated verbatim delivery of `CP1.policy` to swarm members, letting everyday work run on ordinary Requests (`handoff` omitted) with zero `control` wake overhead and zero paraphrasing drift across delegation hops.

## Mechanism

- **Single source of truth:** `CP1.policy` remains stored authoritatively in the core (editable only by `user` and `coordinator`). The core never parses or interprets the Policy text.
- **Versioned incremental injection:** The core tracks a monotonic `policy_version` on `control_plans` (incremented only when `policy` text changes; edits to `problem`, `strategy`, `focus`, or `DM1` leave it unchanged) and a per-member `seen_policy_version` cursor. On each wake or steer where `policy_version > seen_policy_version`, the core prepends the verbatim Policy block (or a one-line cleared notice if `policy` became empty after the member previously saw one). When `coordinator` updates `policy`, its own cursor advances so its edit is not echoed back; `user` edits reach every member including `coordinator`.
- **Two-phase fault-safe cursors (`M2` / `FT-S2` / `ST1`):** `seen_policy_version` advances only on `confirmDispatched` (recording `prior_seen_policy_version` on the delivered wake batch). Whenever confirmed wakes or steers are reclaimed on turn failure, user stop, or cancelled queued run, the cursor clamps back via `MIN(seen_policy_version, prior_seen_policy_version)` so retries and resumes never silently drop an unread Policy. Starting a fresh context (`AF1`, e.g. `/clear` / `freshContext`) or replacing a child `coordinator` thread during `promote` resets `seen_policy_version` to `0`.

## Security Trust vs Epistemic Trust

`bbswarm` is security-trust-based by design (`ID1`, `P9`), but independent verification (`VG1`) guards against LLM **confirmation bias**, not malice. Under `CP1-V`, unambiguous standing rules ("before submitting, spawn an independent ephemeral verifier") work reliably in practice ([Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)), whereas subjective thresholds ("skip verify if trivial") rely on member discipline; see [Trust-based soft-policy compliance](../assumptions/trust-based-soft-policy-compliance.md).

## Scaling Beyond a Single Policy String

- **Short Policies (<~300 tokens):** Eager first-wake injection costs `<0.3%` of a typical worker's context with `0` extra steps. Folding Policy behind a pre-exit tool call is net negative: it adds a full LLM turn at peak (30k–100k) context, misses in-flight budget/safety rules, and invites skipped checks.
- **Large heterogeneous swarms (10–30 agents across multiple roles):** One monolithic Policy string causes cross-role noise and thinking waste. `docs/protocol.md` (`P10 CP1`) pairs optional swarm-wide `policy` (empty by default -> 0 tokens when unused) with named **role archetypes** (`archetypes[key]: string | { text, ephemeral?, providerInstanceId?, model?, options?, runtimeMode? }`), immutably bound at `spawn(archetype?: key)` with additive semantics (both delivered when both non-empty; archetype-only when global `policy` is empty), independent monotonic version cursors (`seen_policy_version` and `seen_archetype_version` with tombstone deactivation and full `M2` rollback / `AF1` reset), compact `Available archetypes` wake headers, and `per-member > wave-level > archetype > HS4` typed defaults with live `H1` permission-ceiling clamping.
- **Start-of-turn race:** Separate `create_swarm` and `control_plan(update)` calls deliver Policy as a late mid-turn steer (~26k tokens) while the coordinator is already running Turn 1; seeding an inline initial Control Plan (`problem`, `strategy`, `focus`, `policy`, `archetypes`, `controlAgent`) atomically in `create_swarm` delivers `CP1` on Turn 1 Step 1 with zero mid-turn steer.

## Related

- [Stateless Control Overhead and Harness Tax](stateless-control-overhead.md)
- [Active Forgetting, Ephemeral Workers, and Batch Spawn](active-forgetting-and-ephemeral-analysts.md)
- [Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)
- [Trust-based soft-policy compliance](../assumptions/trust-based-soft-policy-compliance.md)
