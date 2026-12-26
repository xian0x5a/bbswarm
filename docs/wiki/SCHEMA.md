# Research Wiki Schema

`docs/wiki/` is an agent-maintained, agent-read research wiki following Karpathy's [LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) pattern: raw sources stay immutable, and agents compile empirical results, host observations, formal insights, and literature into interlinked markdown pages so protocol knowledge compounds across sessions. It is a reference, not a tutorial: explain concepts in conversation when asked, and file only the distilled claims, mechanisms, verdicts, and conditions the wiki lacks.

## Layout

Paths are relative to `docs/wiki/`:

- `index.md`: hub linking each catalog and this schema.
- `concepts.md`: catalog of concept pages, one line each, grouped as **Protocol & system concepts** and **Evaluation & method concepts**: `- [Title](concepts/<slug>.md) — one-line summary`.
- `findings.md`: catalog of empirical and formal results, one conclusion per line: `- [Conclusion](findings/<slug>.md) — conditions`. Conclusions only; evidence lives on the finding page.
- `ideas.md`: catalog of judged design or research ideas, one line each, grouped by status (`Pursued`, `Waiting`, `Set aside`, `Rejected`): `- [Idea](<page>.md) — <basis>: <reason>. Reopen when: <condition>.` Basis is `evidence`, `formal`, `method`, `judgment`, or `preference`; a pursued line names its spec section, PR, or issue in place of a reopen condition.
- `assumptions.md`: catalog of unsettled claims the protocol relies on, one line each: `- [Claim](assumptions/<slug>.md) — conditions`.
- `log.md`: append-only record of every operation that changed the wiki.
- `concepts/<slug>.md`: one page per recurring mechanism, multi-agent dynamic, protocol pattern, or evaluation method.
- `findings/<slug>.md`: one page per empirical or formal finding: question, conditions & setup (host, model, effort, workload, budget, sample size), method, result, protocol implications (if any), limits, and reproduction or external artifact reference.
- `assumptions/<slug>.md`: one page per assumption: claim and conditions, why current evidence or models cannot settle it, what leans toward it, cost if wrong, and failure signal or exit. Relying pages link to it; keep no backlink list inside the page.
- `sources/<slug>.md`: one summary per external source. No catalog; reach via concept pages and check duplicates by grepping `origin`.
- `raw/`: immutable user-collected source material. Read it; never edit it. PDFs are gitignored, so their source page must carry an `origin` URL.

## Page rules

- **Agent-first markdown**: write concise, structured text with relative markdown links (`[Control split](../concepts/control-split.md)`) so agents can open paths directly. Skip decorative diagrams and SVGs; keep claims in text and tables.
- **Public-repo hygiene**: use portable paths only—never local machine paths or private host internals. Keep raw transcripts, traces, and JSON dumps in external artifacts.
- **Claim discipline**:
  - Every empirical or behavioral claim links a finding page, source page, or assumption page. Claims backed only by external sources stay marked untested on our implementations.
  - Record exact conditions beside every empirical claim (host/runtime, model and effort, workload, sample size, controlled vs single-run). Do not generalize a single-run observation into a protocol law.
  - When runs, hosts, or sources disagree, keep both claims with their conditions until a controlled finding settles the split.
- **Source frontmatter**: source pages open with YAML frontmatter: `origin` (URL), `raw` (path under `raw/`, if any), `ingested` (`YYYY-MM-DD`).

## Operations

### Ingest — adding an external source

1. Read the source (save URL content as markdown under `raw/` first when practical).
2. Write `sources/<slug>.md` with frontmatter, claims, evidence/method, and limits.
3. Update relevant concept pages (creating new ones if needed) and add new ones to `concepts.md`.
4. Append a `log.md` entry. Done when every non-trivial claim in the source page is linked from its concept page and indexed.

### Query — answering a research question

1. Read `concepts.md`, `findings.md`, and `ideas.md`, then the relevant pages. Answer with links to relied-on pages; when revisiting an `ideas.md` entry, start from its verdict and check its reopen condition.
2. When the answer synthesizes a new conclusion or mechanism the wiki lacks, file or update the concept page, update `concepts.md` / `ideas.md`, and append a `log.md` entry.

### Finding — recording an empirical, host, or formal result

1. Write `findings/<slug>.md` with Question, Conditions & Setup, Method, Result, Protocol Implications (if any), and Limits.
2. Add its single-line conclusion and conditions to `findings.md`.
3. Link the finding from every concept page whose claims it supports, refines, or contradicts (creating a concept page if the mechanism is recurring and absent).
4. Update `ideas.md` for any idea settled, pursued, or reopened, and `assumptions.md` if it tests an assumption.
5. Append a `log.md` entry. Done when catalogs, concept links, statuses, and `log.md` are all updated.

### Assumption — recording an untested premise

1. Confirm why current experiments or TLA+ models cannot settle the claim yet; if a cheap test can settle it, record it on a concept page or in `ideas.md` instead.
2. Write `assumptions/<slug>.md` with all required fields (including cost if wrong and failure signal/exit) and add its line to `assumptions.md`.
3. Link it from every relying page and append a `log.md` entry.

### Lint — auditing the wiki

Check and fix: broken relative links, orphan pages, catalog drift (missing entries, dead links, stale `Pursued` items already settled in `docs/protocol.md`), unresolved contradictions missing conditions, superseded claims, private-path or raw-dump leaks, and assumptions or ideas whose exit or reopen conditions are met. Append a `log.md` entry and report testable candidate experiments.

## Log entries

```markdown
## [YYYY-MM-DD] <setup|ingest|query|finding|assumption|lint> | <title>

Pages: <comma-separated paths relative to docs/wiki/>
```
