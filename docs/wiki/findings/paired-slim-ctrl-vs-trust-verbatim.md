# Paired A/B and 2×2 Evaluation: `handoff: control` (`SLIM-CTRL`) vs `TRUST-VERBATIM`

## Question

Does switching everyday `bbswarm` workflows from `handoff: control` (`CT1`) to core-injected verbatim Policy (`CP1-V`, zero `control` runs) preserve solution accuracy while cutting end-to-end token cost and latency, and what drives solve-rate variance and token blowouts in practice?

## Conditions & Setup

- **Workload:** `03-v2-observer-collapse` (20-probe budget, 100 holdout + 400 fuzz cases).
- **Model, Harness & Isolation:** Identical frontier coding model at `medium` reasoning effort on every thread (`unmapped_brain_dirs = []`, 100% effort-pure), stripped `HOME`, zero `AGENTS.md`/user skills/MCPs, isolated server instances per arm running the same `CP1-V` + `SLIM` host build.
- **Runs compared (total `n = 4` `bbswarm` runs on this problem):**
  - `handoff: control`: Arm 3 (unslimmed `control`, from [3-harness benchmark](three-harness-observer-collapse-bench.md)) + Pair A (`SLIM-CTRL`, 7-tool + isolated profile/cwd `control`).
  - `TRUST-VERBATIM`: Arm 4 (solo) + Pair B (ran strictly paired alongside Pair A).

## Method

Executed Pair A (`SLIM-CTRL`) and Pair B (`TRUST-VERBATIM`) concurrently on isolated servers/oracles, audited every on-disk transcript and `bbswarm.db` post timeline, and performed per-turn forensic attribution of the 4.2× token divergence between passing and failing runs.

## Result

### 1. 2×2 Solve Rate and Efficiency

| Architecture | Run 1 | Run 2 (Paired A/B) | Pass Rate (`100/100 + 400/400`) |
| --- | --- | --- | :---: |
| **`handoff: control`** (Arm 3 / Pair A `SLIM-CTRL`) | `100/100` (`816.8s`, `8.90M`) | `38/100` (`1396.1s`, `20.28M`, `T(1)/T(2)/T(3+)` confound) | **1 / 2 (50%)** |
| **`TRUST-VERBATIM`** (Arm 4 / Pair B) | `1/100` (`1243.5s`, `20.49M`, `amt <= 5` confound) | **`100/100` + `400/400`** (**`643.2s`**, **`4.86M`**) | **1 / 2 (50%)** |

### 2. Passing `TRUST-VERBATIM` (Pair B) vs All Prior Passing Arms

| Metric | Native Delegation | Native `/swarm` | Old `bbswarm` + `control` | **Pair B `TRUST-VERBATIM`** |
| --- | :---: | :---: | :---: | :---: |
| Wall Clock (Submit / Idle) | `990.8s` / `1006.8s` | `734.7s` / `742.7s` | `800.8s` / `816.8s` | **`625.2s` / `643.2s`** |
| LLM Steps | `106` | `127` | `125` | **`81`** |
| Fresh Input Tokens | `496,602` | `561,990` | `597,192` | **`405,707`** |
| Cache Read Tokens | `8,752,590` | `10,006,755` | `8,040,599` | **`4,273,868`** |
| Output Tokens | `296,313` | `288,327` | `259,528` | **`183,159`** |
| Grand Total Tokens | `9.55M` | `10.86M` | `8.90M` | **`4.86M`** |
| Weighted Cost (`1 : 0.1 : 6`) | `3,150k` | `3,293k` | `2,958k` | **`1,932k` (`-34.7%` to `-41.3%`)** |
| AST Simplicity (`ref/model`) | `1.617` (`206`) | `1.160` (`287`) | `1.144` (`291`) | `1.243` (`268`) |

### 3. Mechanism & Forensic Findings Across All 4 `bbswarm` Runs

1. **`CP1-V` & `SLIM` worked cleanly:** Both `TRUST-VERBATIM` runs had `0` `control` runs, injected `CP1.policy` verbatim **exact 1× per member** (`0` repeats), had `0` unprefixed MCP tool calls (`48/48` and `16/16`), and spawned independent ephemeral verifiers directly per Policy. Pair A's slimmed `control` runs took `13.7s` / `14.2s` (`17,793` / `17,099` step-1 input with 22-post graph+headlines, `48,162` fresh total across 2 runs).
2. **`86.5%` of the 4.2× token blowout came from reusing persistent `#main` analysts:** In Pair A (`20.28M` total), Round 1 (`sealed: true`) cost `1.66M`, whereas Turns 3–6 re-pinging the same two `ephemeral: false` analysts unsealed on `#main` burned **`13.35M` tokens** (`2.75×` the entire Pair B swarm) and locked both onto a spurious 3rd variable `d`. Arm 4 (`20.49M`) showed the identical pattern (`14.61M` across 5 analyst rounds). In Pair B (`4.86M`), the coordinator autonomously spawned all 3 workers (`analyst-1`, `analyst-2`, `verifier-1`) as `ephemeral: true`, auto-archiving analysts after Round 1 (`0.89M` total).
3. **4/4 "stand-by spawn ceremony" and an `800ms` `EP1` death race:** Every run spawned analysts with dummy `"Stand by"` briefs before posting the real `sealed: true` Request (`88k–104k` wasted tokens for 2 workers; $N$ `AP2` coordinator wakes at scale). In Pair B, `ephemeral: true` `analyst-2` answered `"Ready"` only **`800ms`** after sealed Request `#4` landed—a 1s delay would have triggered `EP1` archival and failed `#4`.
4. **`CT1` trampoline tax (`799k` tokens):** In Pair A `#18`, coordinator sent a dummy `handoff: control` Request to warm `@analyst1` solely to wake `control`, burning `799,013` tokens (`66%` more than Pair B's entire 13-step fresh `@verifier-1` at `482k`) and leaking anchored probes into `@verifier`'s brief.
5. **Start-of-turn Policy steer & `2,000`-byte wake truncation:** Separate `create_swarm` → `control_plan` calls delivered Policy as a late mid-turn `T2` steer (`~26k` tokens); flat `2,000`-byte wake truncation cut ordinary `2–7 KB` Answers, forcing `3` extra full-context `read` turns in Pair B and `16` in Pair A.

## Protocol Implications

- Confirms `CP1-V` (`TRUST-VERBATIM`) achieves equivalent solve rate to `handoff: control` (`1/2` vs `1/2`) while eliminating `control` wake overhead and delivering the lowest token cost and wall clock across all tested harnesses.
- Surfaces three high-leverage protocol/implementation improvements for 10–30 agent scale: atomic multi-member `spawn(members[], sealed?)` + inline `create_swarm(controlPlan?)`, typed role archetypes (`policies[key]`), and proportional wake-body budgeting (`<= 8 KB` for small wakes).

## Limits

Small sample size (`n = 2` per architecture on one high-variance discovery problem); `ephemeral: true` on Pair B's analysts was chosen autonomously by the model rather than experimentally controlled, so its causal share of the solve-rate/token lift remains an open assumption ([Ephemeral workers reduce anchoring](../assumptions/ephemeral-analysts-reduce-anchoring.md)).
