# Trust-Based Soft-Policy Compliance Without an External Control Gate

## Claim and Conditions

Under [Verbatim Policy Delivery](../concepts/verbatim-policy-delivery.md) (`CP1-V`), members running on frontier coding models follow `CP1.policy` reliably enough on ordinary Requests—including spawning independent verifiers before final submission—that routine tasks do not need a stateless `control` (`CT1`) gate on every stage. Applies to cooperative coding swarms using frontier models where occasional skipped verification on borderline soft thresholds is acceptable.

## Why Current Evidence Cannot Settle It

Our paired benchmark ([Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)) tested an **unambiguous** standing Policy ("Before submitting `solution.py`, ensure an independent ephemeral verifier...") at `n = 2` on one benchmark problem. It did not test **soft subjective thresholds** (e.g. "skip verify if the change is small/trivial" or conditional security-review triggers like "hold auth/SQL changes") across diverse real coding repositories or weaker/smaller models, where implementer confirmation bias is strongest.

## What Leans Toward It

- In both `TRUST-VERBATIM` benchmark runs, the coordinator read the core-injected verbatim Policy and spawned an independent ephemeral verifier without `handoff: control` (`0` skipped verifications, `0` paraphrasing drift).
- Removing `control` from routine paths saved `48k–53k` fresh tokens and `20–28s` per 2-stage chain while matching `handoff: control`'s pass rate (`1/2` vs `1/2`).
- `CT1` (`handoff: control`) remains available as an opt-in gate for high-stakes Requests.

## Cost If Wrong

On subjective or conditional Policies, an anchored implementer may rationalize skipping verification or security review ("minor cleanup, tests pass"), letting subtle bugs reach the requester or user unchecked—the same self-certification failure mode observed in [Zero-CoT System-1 binary gate benchmark](../findings/system1-classifier-gate-benchmark.md).

## Failure Signal or Exit

- **Failure signal:** Dogfooding or multi-repo benchmarks show workers skipping verification on non-trivial changes (>50 lines, schema/auth edits) despite a standing Policy requiring it.
- **Exit:** Route high-stakes Requests through opt-in `handoff: control` (with `SLIM` 7-tool isolation and `@control`-authorized `releaseOn: "pass"`), or add requester-declared static verification stages (`CT3`) for tasks that must never skip verification.
