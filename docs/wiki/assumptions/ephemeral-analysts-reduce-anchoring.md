# Ephemeral Single-Round Workers Materially Reduce Anchoring Over Reused Analysts

## Claim and Conditions

Defaulting bounded analysis, task-shard, and verification workers to `ephemeral: true` (so each wave archives on settlement and follow-up waves start fresh from distilled briefs per `AF1`) improves both solve rate and token efficiency compared to keeping stateful workers alive on `#main` across multiple rounds. Applies to multi-round discovery, debugging, and iterative implementation tasks where early hypotheses can be wrong.

## Why Current Evidence Cannot Settle It

Across 4 `bbswarm` runs on `03-v2-observer-collapse` ([Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)), the `100/100` runs used analysts for 1 round (`4.86M` with `ephemeral: true` analysts; `8.90M` with 1-round non-ephemeral analysts) while both failing runs (`1/100` and `38/100`, `20.3M–20.5M` tokens) reused non-ephemeral analysts for 5–6 rounds. However, `ephemeral` vs non-ephemeral was **not** the controlled independent variable: early probe sampling luck (`T` parity vs threshold confound) is confounded with whether multiple rounds were needed at all (`n = 4` observational split).

## What Leans Toward It

- Forensic per-turn accounting in Pair A (`38/100`) proved `86.5%` (`13.35M` tokens) of the 4.2× token gap came specifically from Turns 3–6 of the two reused `#main` analysts, who locked onto a shared spurious variable after Round 1's `sealed: true` barrier ended.
- Fresh ephemeral verifiers in both Arm 4 (`9` steps) and Pair B (`13` steps) immediately caught flaws or verified clean behavior with ~`0.5M` total tokens—less than a single 4-step warm wake (`799k`) of a bloated persistent analyst in Pair A.
- External motivation from Letta's *Swarm Harnesses* (`AF1`, `docs/protocol.md` P10) aligns with this dynamic.

## Cost If Wrong

If `ephemeral: true` is over-applied to genuinely multi-turn iterative work (e.g. a specialist fixing review comments on a large codebase it already mapped), discarding warm context forces repeated cold-start codebase exploration and wastes fresh input tokens.

## Failure Signal or Exit

- **Failure signal:** A controlled A/B across multiple tasks (with `ephemeral: true` fresh waves vs persistent warm specialists as the sole manipulated variable) shows ephemeral waves lose accuracy or spend more weighted tokens due to lost local context.
- **Exit:** Scope `ephemeral: true` strictly via role archetypes (`verifier`, `analyst`, single-shot `shard`) while keeping `ephemeral: false` for durable multi-turn `implementer` / domain-specialist archetypes on private/DM boards.
