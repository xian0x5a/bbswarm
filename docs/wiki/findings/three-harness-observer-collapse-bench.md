# 3-Harness Controlled Benchmark on `03-v2-observer-collapse`

## Question

How does `bbswarm` (with same-model `control`) compare against host-native subagent delegation (`delegate_task`) and provider-native `/swarm` on solution accuracy, probe efficiency, wall clock, and full end-to-end token cost under identical model, effort, and stripped-context controls?

## Conditions & Setup

- **Workload:** Stateful deterministic black-box discovery problem (`03-v2-observer-collapse`, 20-probe budget, max length 8, pure stdlib `simulate(events)`, graded on 100 holdout cases + 400 fuzz cases + 15 twin-identifiability checks).
- **Model & Effort:** Identical frontier coding model at `medium` reasoning effort across every root, delegated child, `/swarm` worker, `bbswarm` worker, and `bbswarm` `control` run (audited 100% pure across all 15 conversations / 358 steps). Single-agent reference ran the same model family at `high` effort.
- **Host & Isolation:** T3 Code-based reference host wrapping an ACP coding-agent harness; stripped `HOME`, zero global/repo `AGENTS.md` or `GEMINI.md`, zero user skills/MCP servers, zero benchmark-repo access.
- **Sample size:** `n = 1` per arm (`delegate_task` ran solo; native `/swarm` and `bbswarm` ran concurrently during the tail of arm 1, making their wall-clock times conservative).

## Method

Each arm received the same core task specification and 20-probe HTTP oracle, differing only in orchestration mechanism: (1) host-native `delegate_task`, (2) provider-native `/swarm`, (3) `bbswarm` shared swarm with `sealed: true` independent analysts and `handoff: control` routing an ephemeral verifier. Every on-disk conversation transcript was summed (`unmapped_brain_dirs = []`) and cross-checked against host SQLite usage records.

## Result

| Metric | Single-Agent Ref (`high`) | Arm 1: Native Delegation | Arm 2: Native `/swarm` | Arm 3: `bbswarm` + `control` |
| --- | :---: | :---: | :---: | :---: |
| Holdout + Fuzz | `10/100` (`exact=False`) | `100/100` + `400/400` | `100/100` + `400/400` | `100/100` + `400/400` |
| Twin Identifiability (C2a) | — | `15/15` (`0g` debt) | `15/15` (`0g` debt) | `15/15` (`0g` debt) |
| Probes / G-Cost / G-Score | `20` / — / `5.0` | `20` / `301` / `62.4` | `18` / `256` / `65.3` | **`18` / `233` / `67.0`** |
| AST Simplicity (`ref/model`) | `0.0` | **`1.617`** (`206`) | `1.160` (`287`) | `1.144` (`291`) |
| Wall Clock (Submit / Idle) | `156.9s` | `990.8s` / `1006.8s` | **`734.7s` / `742.7s`** | `800.8s` / `816.8s` |
| LLM Steps | — | **`106`** | `127` | `125` |
| Fresh Input Tokens | `39,962` | **`496,602`** | `561,990` | `597,192` |
| Cache Read Tokens | `64,504` | `8,752,590` | `10,006,755` | **`8,040,599`** |
| Output Tokens (incl. thinking) | `39,943` | `296,313` | `288,327` | **`259,528`** |
| Grand Total (`All In + Out`) | `144,409` | `9,545,505` | `10,857,072` | **`8,897,319`** |
| Weighted Cost (`1 : 0.1 : 6`) | `286k` | `3,150k` | `3,293k` (`+4.5%`) | **`2,958k` (`-6.1%` / `-10.2%`)** |
| Weighted Cost (`1 : 0.25 : 4`) | `216k` | `3,870k` | `4,217k` (`+9.0%`) | **`3,645k` (`-5.8%` / `-13.6%`)** |

Additional forensic findings:
- **Host-DB accounting blind spot:** Host SQLite `turnTokenUsage` matched transcripts to the exact token for Arms 1 and 3, but recorded only the root coordinator (`1.12M` in / `10.7k` out) for Arm 2, missing **`89.7%`** of native `/swarm`'s actual worker consumption (`9.45M` in / `277.6k` out).
- **`control` cold-start tax:** Arm 3 spent `52,911` fresh tokens across two `control` runs (`27,922` in `12.2s`; `24,989` in `7.6s`) plus `25,778` on the user starter thread, accounting for the entire fresh-input gap versus Arm 1.
- **Stand-by ceremony & `CT1` trampoline:** Coordinator used a 2-step stand-by brief (`#2/#3 -> #5`) to send a `sealed: true` Request, and sent a dummy `handoff: control` Request (`#9`) to both analysts (followed by panic Note `#10` `"Do NOT spend probes on #9"`) solely to wake `control`.
- **Tool-prefix friction:** 2 steps initially called unprefixed `bbswarm_*` names before retrying with the harness prefix (see [MCP tool-prefix instruction mismatch](mcp-tool-prefix-instruction-mismatch.md)).

## Protocol Implications

- Confirms multi-agent `sealed: true` hypothesis separation + independent verification lifts accuracy dramatically over single-agent `high` (`10/100 -> 100/100`) while `bbswarm` beats both alternatives on total tokens, output tokens, and weighted cost even under an unoptimized same-model `control` setup.
- Motivated investigating `control` cold-start overhead ([ACP control harness tax and diet](acp-control-harness-tax-and-diet.md)), verbatim Policy delivery ([Paired SLIM-CTRL vs TRUST-VERBATIM](paired-slim-ctrl-vs-trust-verbatim.md)), and atomic multi-member `spawn`.

## Limits

Single problem and `n = 1` per arm; subsequent runs ([Paired SLIM-CTRL vs TRUST-VERBATIM](paired-slim-ctrl-vs-trust-verbatim.md)) showed solve rate on this problem at `medium` effort has substantial variance (`~50%` per run).
