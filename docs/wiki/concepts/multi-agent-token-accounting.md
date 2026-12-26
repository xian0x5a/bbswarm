# Multi-Agent Token Accounting and Purity Auditing

Cross-harness multi-agent benchmarks are vulnerable to silent accounting gaps whenever a provider spawns internal subagents or swarm workers outside the host's own thread-tracking database.

## The Host-DB Blind Spot

In [3-harness observer-collapse benchmark](../findings/three-harness-observer-collapse-bench.md), the host's SQLite turn-usage table matched on-disk transcripts to the exact token for host-managed threads (native delegation and `bbswarm`), but captured only the root coordinator (`1.12M` input / `10.7k` output) for a provider-native `/swarm` arm—**missing `89.7%`** of that arm's actual token usage (`9.45M` input / `277.6k` output across 3 internal worker conversations). Relying on host-level usage aggregates would have falsely reported native `/swarm` as ~9× cheaper than it actually was.

## Required Audit Discipline for Harness Comparisons

1. **Sum every on-disk conversation transcript** under the isolated provider state directory and assert `unmapped_brain_dirs = []` (zero unaccounted sessions).
2. **Verify model and reasoning-effort purity across every step** (`PLANNER_RESPONSE` / provider turn logs) across root, delegated children, swarm workers, and stateless `control` runs—provider defaults frequently promote child sessions to higher reasoning effort unless explicitly pinned.
3. **Strip ambient user context** (isolated `HOME`, empty workspace rules/skills, zero user MCP servers, no access to benchmark source directories) so comparisons measure harness and protocol mechanics rather than hidden global instructions.
4. **Separate non-cached cost (`fresh + output`) from cached reads** and report weighted cost indices (e.g. `1 : 0.1 : 6` and `1 : 0.25 : 4` for `fresh : cache : output`) alongside raw totals, because multi-turn anchoring inflates cache reads while cold-start harnesses inflate fresh input.

## Related

- [3-harness observer-collapse benchmark](../findings/three-harness-observer-collapse-bench.md)
- [Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)
- [ACP control harness tax and diet](../findings/acp-control-harness-tax-and-diet.md)
