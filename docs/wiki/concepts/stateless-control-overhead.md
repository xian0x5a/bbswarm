# Stateless Control Overhead and Harness Tax

Running `control` (`P10`, `DA3`) as a stateless decision agent incurs two separate costs: the protocol payload itself and the host harness wrapper around it. Empirical runs show the protocol payload is tiny, whereas the harness tax dominates when `DM1` inherits a heavy coding-agent runtime.

## Decomposition of Control-Run Overhead

1. **Protocol payload (small):** `CP1` plan text, held `CT1` chain trigger bodies, bounded request graph, and unread headlines since cursor total roughly 1k–3k dynamic tokens (measured at `926` fresh dynamic tokens on a warm minimal RPC CLI harness in [ACP control harness tax and diet](../findings/acp-control-harness-tax-and-diet.md)).
2. **Coding-agent harness tax (dominant):** Spawning a full thread + coding-agent session for a single-turn `TS1`-jailed router pays the harness's built-in coding system prompt and tool schemas on every run. On ACP harnesses that lack cross-session prefix caching (`cache_read_tokens = 0` on step 1 of every new session) and cannot strip built-in coding tools via CLI flags, this creates an irreducible cold-start floor (~11.6k tokens before MCP tools; ~22k–28k+ before stripping workspace rules and user customizations; see [ACP control harness tax and diet](../findings/acp-control-harness-tax-and-diet.md)).
3. **MCP tool schema bloat:** Exposing all 15 bbswarm tools to `control` feeds ~6k–7k tokens of unusable schemas (`create_swarm`, `list_swarms`, `control_plan`, `inbox`, `board`, `relink_for`, `swarm_control`, `search_history`), bloating cold starts and causing small-model tool misfires. Trimming to the 7 action/read tools (`release_chain`, `post`, `spawn`, `cancel`, `read`, `request_graph`, `headlines`) cuts both prefix size and misfire rate.
4. **Protocol chatter and trampoline wakes:**
   - Standard 2-stage `CT1` chains wake `control` twice—once after Stage 1 to dispatch verification, and a second time after a clean verifier pass solely to call `release_chain`.
   - When the requester already holds the artifact to verify (e.g. a coordinator that wrote the candidate itself), using `handoff: control` forces a dummy "trampoline" Request to another member just to trigger `control` ([Paired SLIM-CTRL vs TRUST-VERBATIM](../findings/paired-slim-ctrl-vs-trust-verbatim.md)).

## Mitigations

- **Avoid unnecessary `control` runs on everyday paths:** [Verbatim Policy Delivery](verbatim-policy-delivery.md) (`CP1-V`) removes `control` from routine handoffs altogether (`0` runs, `0` tokens).
- **Diet the `control` runtime when opted in (`TS1` / `DM1`):** Expose only the 7 control tools across listing, search, and call time; strip user MCPs, skills, rules, and workspace context files (using an isolated clean profile and empty `cwd` on ACP harnesses, while suppressing stripped command-list publications); and prefer a cache-sharing lightweight `DM1` pair (minimal CLI harness or local/small model).

## Related

- [Verbatim Policy Delivery](verbatim-policy-delivery.md)
- [ACP control harness tax and diet](../findings/acp-control-harness-tax-and-diet.md)
- [3-harness observer-collapse benchmark](../findings/three-harness-observer-collapse-bench.md)
- [Zero-CoT System-1 binary gate benchmark](../findings/system1-classifier-gate-benchmark.md)
