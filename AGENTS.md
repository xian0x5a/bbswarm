# bbswarm

Public protocol repository for bbswarm: the normative specification ([docs/protocol.md](docs/protocol.md)), its TLA+ formal verification ([model/README.md](model/README.md)), and its supporting research wiki ([docs/wiki/index.md](docs/wiki/index.md)). No core or host implementation code lives here.

## Boundaries

- **Public repo hygiene**: commit distilled, host-agnostic or publicly shareable protocol knowledge only. Keep raw experiment logs, transcripts, JSON dumps, local machine paths, and private host internals outside this repository.
- **Spec vs wiki**: [docs/protocol.md](docs/protocol.md) is the normative spec (`P1`–`P10`, `FM1`) and `model/` verifies its invariants. Wiki operations leave `docs/protocol.md` and `model/` untouched unless a protocol change is explicitly requested. When a finding motivates a spec change, record the finding in `docs/wiki/` and keep the protocol wording concise.

## Context pointers

- **Research wiki** — when recording an empirical finding (e.g. from a host implementation or benchmark), ingesting an external source, answering a research question, logging an assumption, judging a design idea, or linting the wiki: read [docs/wiki/SCHEMA.md](docs/wiki/SCHEMA.md) first, then check [docs/wiki/concepts.md](docs/wiki/concepts.md), [docs/wiki/findings.md](docs/wiki/findings.md), and [docs/wiki/ideas.md](docs/wiki/ideas.md).
- **Formal model** — when checking or changing TLA+ invariants, configs, or teeth-check mutants: read [model/README.md](model/README.md).
