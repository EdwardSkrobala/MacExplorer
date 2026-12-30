# Explorer (Windows 11–style file manager for macOS)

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

- Command Line Tools only (no Xcode). Always run tests via `make test` — it adds the -F/rpath flags Swift Testing needs; plain `swift test` fails.
