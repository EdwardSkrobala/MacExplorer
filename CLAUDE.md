# MacExplorer — Claude Code rules

**Shared project rules live in `AGENTS.md`** (toolchain, layout, safety invariants, workflow, release). Read it first; this file adds only what is specific to Claude Code. The same repo is also developed with a local model (Qwen3-Coder via a VS Code client), so:
- Start each session from `docs/HANDOFF.md`, and update and commit it at the end of each task or session. The `.superpowers/sdd/` ledgers are local scratch the other agent can't rely on.
- Don't assume earlier work was done by Claude. Verify with `git log` and the checks in `AGENTS.md`.

## Model routing (mandatory)

| Role | Model | Used for |
|------|-------|----------|
| Analytics | `fable` | Spec analysis, research, architecture trade-offs, design/builder checks, code review, root-cause debugging |
| Orchestration | `opus` | Main session: talking to the user, planning, splitting work, dispatching agents, integrating results, final verification |
| Execution | `sonnet` | Writing code and tests, scaffolding, refactors, running builds/tests, mechanical edits |

- Always pass `model` explicitly when spawning an Agent; follow the table above.
- The orchestrator does not write feature code itself beyond trivial (<20 line) fixes; it delegates to a `sonnet` agent.
- Escalate a `sonnet` task to `fable` only after it fails twice on the same problem.

## Token economy

- Brief agents narrowly: goal, files to touch, acceptance check, what's already ruled out. Point at files instead of pasting them.
- Ask agents for short reports (what changed, test result, open issues) — no file dumps.
- One agent per independent task; run independent agents in parallel in one message. Don't spawn agents for lookups doable in 1–3 tool calls.
- Read files by range (offset/limit, grep) rather than whole when only part is needed. Don't re-read files just edited.
- Don't re-derive decisions already recorded in `docs/` specs/plans; reference them.

## Toolchain notes

See `AGENTS.md` (always `make test`, never plain `swift test`).
