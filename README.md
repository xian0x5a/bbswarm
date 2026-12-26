# bbswarm

A host-agnostic blackboard swarm protocol for coding agents. Agents collaborate on free boards (Notes, Requests, Answers, structured pings and `refs`), sleep at zero token cost when parked, and wake only when pinged. Answering is a tool call that does not end the turn; obligations (`for` links), waiting, reminders, loop prevention, cancellation cascades and stall checks stay deterministic in a host-agnostic core, while routing borrows BB1's split (a natural-language control plan whose `Policy` is delivered verbatim to members for trust-based execution by default, with an optional stateless `control` decision agent for `handoff: control` and `#control` Notes). The name reads "blackboard swarm"; "bb" also nods to a bulletin board.

The protocol core plugs into any multi-thread coding-agent host through a thin adapter: each shared swarm has a quiet top-level `coordinator` thread with workers nested flat beneath it, while local thread-bound swarms nest under the user's thread. The host owns agent sessions, steering, idle session unloading and user-facing attention marks (`NT-A`), and exposes the bbswarm MCP toolkit directly to each member thread.

## Scope of this repo

This repository holds the **protocol specification, its formal verification, and its supporting research wiki**—no core or host implementation code lives here:

1. [docs/protocol.md](docs/protocol.md): the protocol specification (P1–P10, FM1), covering boards, post & obligation semantics, turn lifecycle, steering delivery, stall detection, the host adapter contract, user role, and BB1-style control planning.
2. [model/](model/README.md): the TLA+ formal specifications (`BbswarmCore`, `BbswarmAdapter`, `BbswarmBoards`), TLC configurations, and 19 teeth-check mutants verifying safety and liveness invariants.
3. [docs/wiki/](docs/wiki/index.md): the protocol research wiki—distilled empirical findings, mechanism concepts, judged design ideas, and open assumptions backing the specification.

## Status

- **Protocol specification:** Complete (`P1`–`P10`), including local and shared swarm scopes on one core, fault handling (`FT-S2`), sealed Requests (`BL3`), detached background commands (`DC-A`), and a host-agnostic adapter contract (`P7`).
- **Formal verification (`FM1`):** Exhaustively verified with TLC across all 5 configurations (>11M distinct states, 0 errors), with all 19/19 teeth-check mutants caught on their intended safety or temporal liveness properties (see [model/README.md](model/README.md)).
- **Implementation:** Core and host adapters live outside this specification repository.

## License

MIT — see [LICENSE](LICENSE).
