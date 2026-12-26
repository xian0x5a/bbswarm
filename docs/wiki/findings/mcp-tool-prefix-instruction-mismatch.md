# Provider MCP Tool-Prefix Mismatch in Member and Control Instructions

## Question

Does writing bare `bbswarm_*` tool names in host-injected member and `control` instructions cause wasted retries on harnesses that namespace MCP tools with a server prefix (e.g. `mcp_t3-code_bbswarm_*` or `mcp__t3-code__bbswarm_*`)?

## Conditions & Setup

- **Harness:** T3 Code-based reference host running an ACP coding-agent harness (prefix `mcp_t3-code_`), Claude Code (`mcp__t3-code__`), Pi (`mcp__t3-code__`), and Codex (bare `""`).
- **Evidence:** Before-fix 3-harness benchmark ([3-harness benchmark](three-harness-observer-collapse-bench.md), Arm 3) vs after-fix live verification and subsequent benchmark runs ([Paired SLIM-CTRL vs TRUST-VERBATIM](paired-slim-ctrl-vs-trust-verbatim.md)).

## Method

Parameterized member and `control` instruction templates by the adapter's exact `toolPrefix` (wiring each provider's actual tool prefix) and audited every `bbswarm_*` tool call in subsequent live transcripts for unprefixed attempts.

## Result

- **Before fix (bare `bbswarm_*` in instructions):** `2` wasted unprefixed tool calls in Arm 3 (step 1 of `control#1` calling `bbswarm_read`, step 7 of `coordinator` calling `bbswarm_spawn`), each forcing a retry step.
- **After fix (exact provider prefix injected):** **`0` unprefixed retries** across **`114/114`** live `bbswarm_*` tool calls (`7/7` smoke test + `48/48` Arm 4 + `43/43` Pair A + `16/16` Pair B).

## Protocol Implications

Host adapters (`P7`) should always render tool names in member and `control` system instructions using the exact runtime prefix the underlying provider exposes, rather than hardcoding bare protocol names.

## Limits

Measured live on the ACP (`mcp_t3-code_`) harness; Claude Code (`mcp__t3-code__`) and Pi (`mcp__t3-code__`) prefix wiring was verified via adapter unit tests rather than full benchmark runs.
