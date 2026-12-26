# Concepts

One line per concept page. Protocol & system concepts cover mechanisms, multi-agent dynamics, and host interactions; evaluation & method concepts cover benchmarks, measurement pitfalls, and verification methods.

## Protocol & system concepts

- [Stateless Control Overhead and Harness Tax](concepts/stateless-control-overhead.md) — separates small stateless protocol payloads (~1k fresh tokens) from coding-agent harness tax (~11.6k–22k cold prompts), MCP schema bloat, and `CT1` chatter/trampolines.
- [Trust-Based Verbatim Policy Delivery (`CP1-V`)](concepts/verbatim-policy-delivery.md) — core-mediated monotonic `policy_version` delivery with `M2` reclaim rollback and `AF1`/`promote` reset, enabling zero-control everyday execution and scaling to named role archetypes.
- [Active Forgetting (`AF1`), Ephemeral Workers, and Atomic Batch Spawn](concepts/active-forgetting-and-ephemeral-analysts.md) — explains how persistent `#main` reuse causes superlinear cache blowouts and unsealed anchoring, why single-member `spawn` creates the stand-by ceremony and an `EP1` death race, and how adaptive wake budgeting removes flat 2 KB `read` round-trips.

## Evaluation & method concepts

- [Multi-Agent Token Accounting and Purity Auditing](concepts/multi-agent-token-accounting.md) — why host usage DBs can miss ~90% of provider-native internal worker tokens and how to audit every on-disk transcript for effort purity and weighted cost.
