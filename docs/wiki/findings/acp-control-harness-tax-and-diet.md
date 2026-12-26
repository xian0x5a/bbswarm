# ACP Control Harness Cold-Start Tax, Profile/CWD Slimming, and Minimal-CLI Contrast

## Question

How much of a stateless `control` run's ~25k–28k fresh-input cost comes from `bbswarm` protocol state vs coding-agent harness overhead, how much can profile/`cwd`/MCP slimming reclaim on an ACP harness, and what does the true stateless payload look like on a minimal CLI harness with cross-session KV caching?

## Conditions & Setup

1. **Controlled 6-arm ACP cold-start probe:** ACP coding-agent harness (`v1.6.4`), frontier coding model at `low` reasoning effort, zero MCP servers attached, fixed prompt `"Reply with exactly: OK"`, isolated temporary profile copies with OAuth token only.
2. **Live end-to-end slim `control` verification:** Reference T3 Code-based host implementing `TS1` 7-tool `control` MCP diet, isolated sibling `bbswarm-control-profile` (symlinking only runtime state/auth, zero `AGENTS.md`/`GEMINI.md`/`config/`), scoped empty temp `cwd`, `clientFileReads: false`, omitted PR-linking append, and a 15 KB decoy `AGENTS.md` placed in the workspace.
3. **Minimal RPC CLI contrast (`pi`-class harness):** Local 15B-A2.5B MoE OpenAI-compatible model (CPU-only, 64k context, non-thinking mode), `--no-builtin-tools --no-mcp --no-skills --no-prompt-templates --no-extensions --no-context-files`, 2-stage live `CT1` swarm run.

## Method

Measured exact step-1 `input_tokens`, `cache_read_tokens`, `output_tokens`, and wall-clock latency from provider transcripts across all configurations, plus checked whether the 15 KB workspace decoy `AGENTS.md` appeared anywhere in the live `control` transcript.

## Result

### 1. ACP Harness Cold-Start Decomposition (Zero MCP Servers)

| Arm | Configuration | Step-1 `input_tokens` | `cache_read` | Attribution |
| --- | --- | ---: | ---: | --- |
| Full baseline | Real repo `cwd` + full user profile (`AGENTS.md`/`GEMINI.md`/`config/`) | `21,910` | `0` | Baseline before MCP tool schemas |
| Repo only | Real repo `cwd` + clean profile (stripped user rules/skills/MCP) | `16,809` | `0` | Stripping user profile saves **`5,101` tokens** |
| Clean + empty `cwd` (real `HOME`) | Empty `cwd` + clean profile (real `HOME` untouched) | `11,581` | `0` | Stripping repo `AGENTS.md`/skills saves **`5,228` tokens** (`-47.1%` total) |
| Clean + `--include-default-customizations=false` | Same as above with flag off | `11,587` | `0` | Flag saves **`0` tokens** |
| Two fresh sessions in 1 process | Consecutive `session/new` calls in same ACP process | `11,588` → `11,588` | `0` → `0` | **0% cross-session prefix cache**; `~11.6k` built-in floor is binary-hardcoded |

### 2. Live End-to-End Slim `control` Run (With 15 KB Decoy Workspace `AGENTS.md` + 7-Tool MCP)

- Completed in **`2.8s`** (`1` step), **`14,970` fresh input tokens**, `0` cache read, `326` output tokens, **`decoy_leaked = False`** (down ~50%+ from real-repo `~28k–35k` unslimmed runs).
- Under a heavy 22-post swarm (`Pair A` in [Paired SLIM-CTRL vs TRUST-VERBATIM](paired-slim-ctrl-vs-trust-verbatim.md)), slimmed `control` step-1 input was `17,793` / `17,099` (down ~5k/run vs unslimmed Arm 3 even in a stripped benchmark repo).

### 3. Minimal RPC CLI Harness Contrast (`pi`-class + Local 15B MoE)

- Warm `control` Run #2: `10.1s`, `8,865` input tokens with **`7,939` cached (`89.6%` cross-session KV cache hit)** and only **`926` fresh dynamic tokens**, `138` output tokens (1-shot `release_chain`).
- Cold Run #1 (`14` tools pre-diet) initially misfired `bbswarm_post` without `pings` (rejected by core) before self-correcting to `bbswarm_spawn(continueChain=...)`, demonstrating small-model sensitivity to unused MCP tool schemas.

## Protocol Implications

- Proves statelessness itself is cheap (`~926` fresh dynamic tokens); the perceived high fixed cost of stateless `control` was harness tax (`~11.6k`–`22k` cold coding prompt with 0% cross-session cache on ACP) plus 15-tool schema bloat.
- Directly backs the `TS1` / `DM1` 7-tool `control` MCP diet and isolated clean profile + empty `cwd` adapter pattern in `docs/protocol.md` (`P10` `DA3`), as well as making `CP1-V` trust-based execution the zero-control default for subscription CLI harnesses.

## Limits

ACP floor (`~11.6k`) and 0% cross-session cache behavior are specific to the tested ACP harness runtime version; other harnesses (e.g. Claude Code preset caching or minimal RPC CLIs) exhibit substantially higher cross-session prefix cache reuse.
