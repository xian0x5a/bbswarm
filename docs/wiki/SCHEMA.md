# Research Wiki Schema

`docs/wiki/` is an agent-maintained research wiki following Karpathy's [LLM Wiki](https://gist.github.com/karpathy/442a6bf555914893e9891c11519de94f) pattern: raw sources stay immutable, and agents compile empirical results, host observations, formal insights, and literature into interlinked markdown pages so protocol knowledge compounds instead of being rediscovered across sessions.

This wiki is a reference, not a tutorial: explain concepts in conversation when asked, and file only the distilled claims, mechanisms, verdicts, and conditions the wiki lacks.

## Layout

All paths below are relative to `docs/wiki/`:

- `index.md`: hub linking each catalog and this schema.
- `concepts.md`: catalog of concept pages, one line each, grouped as **Protocol & system concepts** and **Evaluation & method concepts**: `- [Title](concepts/<slug>.md) — one-line summary`. Read with `ideas.md` before answering a research question.
- `findings.md`: catalog of our own empirical and formal results, one conclusion per line: `- [Conclusion](findings/<slug>.md) — conditions`. Conclusions only; evidence lives on the finding page.
- `ideas.md`: catalog of every design or research idea judged by a discussion, council, benchmark, or host experiment, one line each, grouped by status (`Pursued`, `Waiting`, `Set aside`, `Rejected`): `- [Idea](<page>.md) — <basis>: <reason>. Reopen when: <condition>.` Basis is `evidence`, `formal`, `method`, `judgment`, or `preference`; a pursued line names its spec section, PR, or issue in place of a reopen condition.
- `assumptions.md`: catalog of claims the protocol relies on without being able to settle them yet, one line each: `- [Claim](assumptions/<slug>.md) — conditions`.
- `log.md`: append-only record of every operation that changed the wiki.
- `concepts/<slug>.md`: one page per recurring mechanism, multi-agent dynamic, protocol pattern, or evaluation method.
- `findings/<slug>.md`: one page per empirical or formal finding: question, setup/conditions (host, model, effort, workload, budget, sample size), method, result, limits, and how to reproduce or where the raw artifact lives (without committing raw logs or machine-local paths).
- `assumptions/<slug>.md`: one page per assumption: the claim and its conditions, why current evidence/models cannot settle it, what leans toward it, cost if wrong, and observable failure signal or exit. Relying pages link to it via backlinks; do not duplicate a backlink list inside the page.
- `sources/<slug>.md`: one summary per external source (paper, post, protocol, system). Sources have no catalog; reach them via concept pages and check duplicates by grepping `origin`.
- `raw/`: immutable user-collected source material (`raw/assets/` for source images). Read it; never edit it. PDFs are gitignored, so their source page must carry an `origin` URL.
- `assets/`: our own diagrams and charts illustrating wiki pages.

## Page rules

- **Obsidian-compatible markdown**: use relative markdown links (`[Control split](../concepts/control-split.md)`), plain-text headings and link text, and LaTeX math (`$...$` inline, `$$...$$` display).
- **Public-repo hygiene**: write portable paths only (never `/home/...` or host-private repo internals). Summarize empirical metrics and conditions cleanly; raw transcripts, traces, and unredacted host benchmarks stay in external artifacts.
- **Claim discipline**:
  - Every empirical or behavioral claim links at least one of: a finding page, a source page, or an assumption page. Claims backed only by external sources are explicitly marked untested on our implementations.
  - Record exact conditions next to every empirical claim (host/runtime, model and reasoning effort, problem/workload, sample size, whether controlled or single-run observation). Never over-generalize a single-run observation into a universal protocol law.
  - When two runs, hosts, or sources disagree, keep both claims with their conditions and leave the contradiction visible until a controlled finding settles it.
- **Source frontmatter**: source pages open with YAML frontmatter containing `origin` (URL), `raw` (path under `raw/`, if any), and `ingested` (`YYYY-MM-DD`).
- **Visuals**: visuals illustrate claims already stated in markdown. Embed via relative links (`![Diagram](../assets/name.svg)`). Give every SVG root explicit `width`, `height` matching `viewBox`, and `font-family="sans-serif"`.

## Operations

### Ingest — adding an external source

1. Read the source (save URL content as markdown under `raw/` first when practical; view referenced images).
2. Write `sources/<slug>.md` with YAML frontmatter, claims, evidence/method, and limits.
3. Update every relevant concept page (creating new ones if needed) and add any new concept pages to `concepts.md`.
4. Append a `log.md` entry. Done when every non-trivial claim in the source page is linked from its concept page and indexed.

### Query — answering a research question

1. Read `concepts.md`, `findings.md`, and `ideas.md`, then the relevant pages. Answer with links to the pages relied on. If the question revisits an entry in `ideas.md`, start from its existing verdict and check whether anything meets its reopen condition.
2. When the answer synthesizes a new conclusion or mechanism the wiki lacks, file or update the concept page, update `concepts.md` / `ideas.md`, and append a `log.md` entry.

### Finding — recording an empirical, host, or formal result

1. Write `findings/<slug>.md` with: Question, Conditions & Setup, Method, Result, Protocol Implications (if any), and Limits.
2. Add its single-line conclusion + conditions to `findings.md`.
3. Link the finding from every concept page whose claims it supports, refines, or contradicts (creating a concept page if the mechanism is recurring and absent).
4. Update `ideas.md` for any idea this finding pursues, settles, or reopens, and update `assumptions.md` if it tests a recorded assumption.
5. Append a `log.md` entry. Done when catalogs, concept backlinks, idea/assumption statuses, and `log.md` are all updated.

### Assumption — recording an untested premise

1. Confirm why current experiments or TLA+ models cannot settle the claim yet. If a cheap test can settle it, record it as an open hypothesis on its concept page or in `ideas.md` instead.
2. Write `assumptions/<slug>.md` with every required field (including cost if wrong and failure signal/exit) and add its one-line entry to `assumptions.md`.
3. Link it from every concept or idea page that depends on it and append a `log.md` entry.

### Lint — auditing the wiki

Check and fix:
- Broken relative links or orphan pages (pages with no inbound links from catalogs or peers).
- Catalog drift (pages missing from `concepts.md`, `findings.md`, or `assumptions.md`; catalog lines pointing to missing pages; stale `Pursued` entries in `ideas.md` already settled in `docs/protocol.md`).
- Unresolved contradictions missing conditions, or claims superseded by newer findings or protocol revisions.
- Private-path or raw-dump leaks (local filesystem paths, unredacted internal host details).
- Assumptions that have become testable or ideas whose reopen conditions are now met.

Append a `log.md` entry and report candidate experiments for untested claims.

## Log entries

```markdown
## [YYYY-MM-DD] <setup|ingest|query|finding|assumption|lint> | <title>

Pages: <comma-separated paths relative to docs/wiki/>
```
