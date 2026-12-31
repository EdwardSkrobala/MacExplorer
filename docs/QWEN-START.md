# Starting prompt for a local model (Qwen3-Coder)

Paste the block below as the first message in your VS Code client, with the workspace opened at the repository root. It works whatever state Claude left: the agent finds the current state in `docs/HANDOFF.md`.

---

```
You are continuing development of MacExplorer, a Windows 11 Explorer–style file manager for macOS (Swift 6, pure AppKit). Another agent (Claude) worked on this repo before you. Work carefully and in small steps.

1. Read AGENTS.md completely. It holds the rules, commands and safety invariants. They are binding.
2. Read docs/HANDOFF.md. The "Now" section says which branch and task are in progress and what comes next.
3. Check the real state before doing anything:
   git status
   git branch --show-current
   git log --oneline -8
   If the working tree has uncommitted changes that HANDOFF.md doesn't explain, stop and tell me what you see. Don't discard anything.
4. Switch to the branch HANDOFF.md names (create it from main only if HANDOFF.md says to start a new milestone).
5. Pick exactly ONE task: the first unfinished one in the plan file HANDOFF.md names (docs/superpowers/plans/…). Read that task, the plan's "Global Constraints", and only the spec items it cites (docs/superpowers/specs/2026-12-30-explorer-design.md; search for the § number instead of reading the whole file).
   If HANDOFF.md says the next milestone has no plan yet, write one first in the same format as the existing plans (header, Global Constraints, Review Focus, small tasks with files, tests and checks). Commit it and show it to me before implementing.
6. Before editing, tell me in 5–10 lines what you will change (files, tests, UI scenario). Then implement:
   - test first (Tests/ExplorerCoreTests, temp dirs only), then code
   - make test            (never plain `swift test`)
   - make ui-check        (needs an unlocked screen; if it says "could not activate app", tell me and stop)
   - make bench
   All must pass. If one fails twice for the same reason, stop and report: the error, what you tried, and your best guess.
7. Commit on the milestone branch (never on main) with a trailer:
   Co-Authored-By: Qwen3-Coder (local) <noreply@localhost>
8. Update docs/HANDOFF.md: the task status, decisions you made (and what each costs if wrong), open issues, a new top line in "Log". Commit it.
9. Report to me: what changed, test/ui-check/bench results, decisions, and the next task. Then wait for me before starting the next task.

Hard rules for reporting:
- Never say a task is "complete" unless `make test` ran in this session and passed. Paste its last two lines ("✔ Test run with N tests … passed") and the PASS/FAIL counts of `make ui-check` and `make bench`.
- If anything doesn't compile or a check fails, the status is "NOT DONE", with the error.
- Edit with small, exact replacements. Never paste a second copy of an existing function. After editing a file, build (`swift build 2>&1 | grep error`) before moving on.
- No stub or "will be implemented" functions. If you can't finish a piece, say so and leave it out of the commit.

Never: touch files outside the repo and build/opsfixtures in tests; commit .claude/, .superpowers/ or build/; publish a release unless all checks are green and I say so; put my email or local paths with my username in commits; break the safety invariants in AGENTS.md (main thread never touches the filesystem; every file change goes through journal.perform; Trash/Delete only on a user-made selection; the protected-folder guard).
```

---

**To switch back to Claude:** open Claude Code in this folder and say "continue from docs/HANDOFF.md". `CLAUDE.md` tells it to do the same.

**Tip:** local models do best with one task per conversation. Start a fresh chat for each task with the same prompt.
