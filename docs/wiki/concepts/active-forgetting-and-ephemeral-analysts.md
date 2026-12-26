# Active Forgetting (`AF1`), Ephemeral Workers, and Atomic Batch Spawn

Multi-agent benchmarks on hard discovery tasks reveal two tightly coupled protocol-ergonomics failure modes that together dominate both token cost and solution accuracy: reusing stateful workers across multiple failed rounds, and the two-step "stand-by" ceremony forced by single-member `spawn`.

## Multi-Round Anchoring on Persistent Workers

Reusing the same non-ephemeral (`ephemeral: false`) workers on `#main` across 4–6 sequential rounds produces two compounding regressions observed in [Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md):

1. **Superlinear cache blowout:** Each additional round re-reads every prior failed trajectory. Across two 20M-token failing runs, Turns 3–6 of two persistent `#main` analysts accounted for `86.5%` (`13.35M`–`14.61M` tokens) of the entire 4.2× token gap versus a clean `4.86M`-token run.
2. **Cross-round unsealing and mutual lock-in:** While Round 1 used `sealed: true`, follow-up rounds to the same `#main` sessions ran unsealed, letting both analysts read each other's and the coordinator's speculative framing and lock onto false hidden variables.

By contrast, making bounded analysts, task shards, and verifiers `ephemeral: true` forces `EP1` archival after each wave so any follow-up wave starts from a distilled brief and verified artifacts (`AF1`). See [Ephemeral workers reduce anchoring](../assumptions/ephemeral-analysts-reduce-anchoring.md).

- **Why `ephemeral` stays non-revivable:** Allowing `ephemeral` members to revive reopens the anchoring trap and complicates `FM1` (`InvEndedOwesNothing`, `LiveEphemeralEnds`). Durable off-`#main` specialists that sleep quietly and revive on direct ping already exist as `ephemeral: false` members on private/DM boards (outside `#main`).
- **Open instruction question — fresh agent per review round:** Even with `ephemeral: true` available, an open question tracked in [Ideas](../ideas.md) is whether member instructions should go further and explicitly prescribe spawning a fresh ephemeral agent by default for every review and re-check round (analogous to multi-agent host defaults for review delegation), versus keeping the softer guidance ("prefer ephemeral for bounded analysts, task shards, and verifiers") so durable follow-up reviewers remain easy when desired.

## The "Stand-By Spawn Ceremony" and `EP1` Race

Because single-member `spawn` creates one member plus one unsealed 1-share Request (`BD1`), whereas `sealed: true` (`BL3`) and single-wake `AP2` fan-in require one multi-share Request, coordinators consistently invent a 2-step workaround: spawn $N$ workers with dummy `"Stand by"` briefs, then post the real multi-share Request.

- **Measured waste & scale cliff:** Even for 2 workers this wastes `88k–104k` tokens across 4 extra turns; at 20 parallel workers it creates 20 separate `AP2` wakes on the coordinator (~1.5M–2.5M tokens).
- **`EP1` death race:** When spawning with `ephemeral: true`, if a worker answers `"Ready"` to its stand-by brief before the coordinator's follow-up Request lands, `EP1` immediately ends and archives it (observed with only an `800ms` safety margin in [Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)).
- **Structural fix (`docs/protocol.md` P3 `BD1`):** Atomic multi-member `spawn(members[], sealed?)` commits all $N$ members and 1 shared multi-share `until: "all"` Request in one transaction—zero stand-by turns, zero `EP1` race, single `AP2` settlement wake, and zero new `FM1` states.

## Wake-Body Truncation Tax (`EX2`)

A flat `2,000`-byte per-body wake truncation (originally inherited from conservative `<= 8,000`-byte MCP tool-result paging) cuts ordinary `2–7 KB` Answers even when a wake carries only 1–2 items, forcing 3–16 extra full-context `read` turns per run. Because host wake/steer prompts are not subject to MCP tool-result truncation caps, `docs/protocol.md` (`P3 EX2`) specifies proportional wake budgeting—`clamp(floor(16_000 / nFullItems), 600, 8_000)` UTF-8 bytes counting only body-bearing items so headline-only board entries never dilute `nFullItems`—eliminating unnecessary `read` round-trips while keeping 25-worker fan-in settlements bounded and preserving `<= 8,000`-byte MCP `inbox`/`read` pages.

## Related

- [Verbatim Policy Delivery](verbatim-policy-delivery.md)
- [Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)
- [3-harness observer-collapse benchmark](../findings/three-harness-observer-collapse-bench.md)
- [Ephemeral workers reduce anchoring](../assumptions/ephemeral-analysts-reduce-anchoring.md)
