# Handoff — current state

Read this first in every session, whichever agent you are. Update it at the end of a task or session and commit it. Newest entry at the top of "Log".

## Now
- **v0.7.0 released 2027-01-01** (dual pane, Quick Look, Get Info core; gate review by Fable, fixes I1–I5 done). `main` = v0.7.0. Cask updated.
- Work continues on branch `m5b-panes-info-search` (re-created from main after the merge).
- Verified at release: `make test` 398+6 pass; `make ui-check` 67/67; `make bench` 6/7 — idle memory ~80 MB, which v0.6.0 also measures on this Mac now (environmental; heap-dominated). Budget decision still open: reboot and re-measure, or re-baseline.
- **Next: Task 4 (Get Info panel, ⌘I)** from the M5b plan, using the core APIs FileHasher / ExtendedAttributes / PermissionInfo and `FileOperation.setXattr/removeXattr`. All disk work off the main thread. UI task: needs `make ui-check` and scenario `92-get-info.json`. Hand-test before Task 4: Quick Look with two windows open (close the non-owning window, hand the preview between windows).
- Tasks 6–7 (admin password) are security-sensitive: use Claude for them or for their review.

## Open issues carried forward
- ⌘Q mid-copy: Stop and Quit cancels and waits for cleanup, at most 3 s (e3d4883); scenario 61 asserts no `.partial` is left. A process that is killed (SIGTERM, crash, power loss), or cleanup longer than 3 s, can still leave `.macexplorer-<uuid>.partial`; a sweep on next launch would cover that if wanted.

- **ui-check environment traps seen on 2026-12-31:** a screen lock mid-run makes every later scenario fail with "could not activate app" (re-run after unlock; `CGSSessionScreenIsLocked` via `CGSessionCopyCurrentDictionary` tells the truth); a leftover MacExplorer instance from a manual launch makes scenarios that `open` the app activate the wrong instance — `pkill -x Explorer` before a ui-check run.
- **Idle memory bench 80–88 MB (budget < 60): environmental.** 2027-01-01: tag v0.6.0 rebuilt and benched alternately with the branch read 82/88 MB vs 87/81 MB (it was 45–48 MB when released). Footprint is mostly MALLOC_SMALL heap (57 MB dirty, 43% fragmentation), not frameworks. Not re-checked after a reboot. Decide before v0.7.0 whether to re-baseline the budget.
- Dual pane: the workspace file is now version 2; v0.6.0 will not read it (starts fresh if downgraded). Recently closed tabs' second pane does not follow a volume rename. Divider drag and drag between panes have no UI scenario; try them by hand.
- Tabs: minimum width 60 pt; tabs that don't fit are hidden with no overflow menu yet (reach them with ⌃Tab / ⌘1–9). Add an overflow menu.
- M5a review Minors and the hand-test list: `docs/superpowers/notes/m5a-final-review.md`.

- `FolderViewStore.save()` writes on the main thread on window close (M4b review I2). Move it off the main thread.
- Table spring-loading can chain under a resting pointer (M4a I2). Needs a "pointer moved since it fired" guard.
- Cyrillic names in legacy-Windows zips extract garbled (contents intact).
- Full lists: `docs/superpowers/notes/m*-carryover.md`.

### M5b gate minors (deferred)

From the M5b Tasks 1–3 gate review, unchanged (M3, M4 and the undo-test bullet of M9 are fixed).

**M1. xattr undo identity is taken after the write.** `FileOperationEngine.swift:1190`, `:1211` → `RecordedStep.init`. If the item is swapped between the write and the record, undo guards the wrong item; if it vanishes, identity is nil and undo is unchecked by design ("nil is not checked"). Take `FileIdentity(at: path)` before the write and fail if it is nil.

**M2. No policy for which attributes or items the xattr operations accept.** `FileOperationEngine.swift:1175–1215`. No protection-guard call, and any name is accepted, including `com.apple.quarantine` (removing it disables the Gatekeeper prompt), `com.apple.FinderInfo` and `com.apple.ResourceFork`. Decide in Task 4 before any UI reaches it; at least refuse other users' items the way the guard does.

**M5. `octal` is not padded.** `PermissionInfo.swift:49`. Mode 0o044 gives "44", mode 0 gives "0". Use at least three digits (four when a special bit is set). No test covers a leading-zero mode, setgid, sticky, or `hasACL`.

**M6. `ExtendedAttributes.names` throws if an attribute is added between the two calls** (ERANGE), and `value` likewise if it grows. `ExtendedAttributes.swift:11–18`, `:28–41`. Retry once with the new size.

**M7. `splitState` builds the views of a split tab that has never been shown.** `TabContent.swift:213`. `view.ratio` forces the lazy split view, both pane views and both tables' `loadView` for a background tab on the first save after launch. Keep `ratio` in `TabContent` (updated from `onRatioChange`) and read that.

**M8. A v2 workspace file is rejected by 0.x builds that only read version 1**, so a downgrade starts with an empty workspace. Acceptable; say so in the release notes. Also, one unknown `orientation` string fails the whole file rather than just that split.

**M9. Tests that assert less than they say.**
- No engine test that `setXattr` on a symlink leaves the target untouched (the read side has one).
- `FileHasherTests.folderThrows` accepts any error; no cancellation test, no symlink/FIFO test, no memory test (see I1).
- `SplitStateTests.fileWithoutSplitStillLoads` builds its "v1" file from the v2 encoder with the number swapped. It is a fair stand-in today; a literal v1 fixture captured from 0.4 would not drift.

**M10. Scenario 50 edit.** `UITests/scenarios/50-trash-undo.json:11`. The second Space was added because Space now opens Quick Look on the automatically selected folder. The scenario still proves ⌫ does not trash an app-made selection, but its original point — Space reaching the table must not make the selection the user's — is no longer exercised (Space no longer reaches the table when one row is selected). Not hiding a bug; worth a comment in the scenario, and a check that the panel is closed before ⌫.

**M11. Scenario gaps for dual pane.** `UITests/scenarios/90-dual-pane.json` covers copy + undo only. Not covered: Move to Other Pane (and its refusal on an app-made selection), ⌫ after F6, the split surviving a relaunch, I5's header click. Scenario 91 counts windows through `osascript`, which is a different mechanism from the rest of the suite and needs Automation permission on a fresh machine.

## Log

- 2027-01-01 — README: features grouped by area, new screenshots of a made-up folder (`make readme-shots`; pictures are taken by window id, never by screen region, which once caught another app). Seen while capturing: with dual pane, hiding the sidebar left a thin vertical line across the left pane where the sidebar edge was (not fixed, worth checking by hand).

- 2026-12-31 — Task 3 step 4 (setXattr/removeXattr with undo) done by Cline (492244d); Task 3 ticked in the plan. `FileOperation.setXattr(URL, name:, value:)` / `removeXattr(URL, name:)` + `UndoStep.restoreXattr(URL, name:, previous: Data?)` appended (never reordered); engine copies the setTags/restoreTags paths incl. the dev+inode identity check — `restoreXattr` takes the strict branch, so undo refuses a swapped file (see decision above); `ExtendedAttributes.write`/`remove` (internal, XATTR_NOFOLLOW) are the only writers; title "Extended Attribute". 5 tests (set→undo absent & "old", remove→undo, redo, swapped-file refusal). Gate: make test 394+6 pass; bench 6/7 (idle memory environmental); ui-check skipped (core-only). Next: Task 4 (Get Info panel) — first UI task, needs ui-check.

- 2026-12-31 — Task 3 step 3 (PermissionInfo read-only) done by Cline (b3fae06): `Sources/ExplorerCore/PermissionInfo.swift` + 5 tests (0o644 rows/strings, 0o600 everyone none, 0o755 folder, direct-init 0o4755 → "rwsr-xr-x"/"4755", owner == NSUserName()). `mode` keeps the special bits (st_mode & 0o7777 is 12 bits), so `octal` is just `String(mode, radix: 8)`. Gate: make test 389+6 pass; bench 6/7 (idle memory environmental); ui-check skipped per the brief. Next: step 4, setXattr/removeXattr with undo.

- 2026-12-31 — Task 3 step 2 (ExtendedAttributes read side) done by Cline (51299dd): `Sources/ExplorerCore/ExtendedAttributes.swift` + 6 tests (set/read-back, missing → nil, wherefroms two lines, user-tag colour suffix stripped, symlink NOFOLLOW proof, hex fallback). No write functions yet — those come with step 4 through the engine. Gate: make test 384+6 pass; bench 6/7 (idle memory environmental); ui-check skipped per the brief. Next: step 3, PermissionInfo read only.

- 2026-12-31 — Task 3 step 1 (FileHasher) done by Cline (5f8fcc8): `Sources/ExplorerCore/FileHasher.swift` + 5 tests (known "abc" vectors, empty file, 3 MiB streamed file with progress, single-algorithm dict, folder throws). One test-data bug caught by the progress assertion (256-byte pattern repeated 3× is 768 bytes, not 3 MiB — now 12,288×). Gate: make test 378+6 pass; bench 6/7 (idle memory environmental); ui-check skipped per the brief (core-only). Next: step 2, ExtendedAttributes read side.

- 2026-12-31 — Qwen4 finished M5b Task 2 (Quick Look): the panel opened but closed again at once (the opening Space's key-up hit the panel delegate) and arrows were never forwarded (the bare-key check counted the numeric-pad/fn bits real arrow keys carry); both fixed in `BrowserWindowController.previewPanel(_:handle:)`. Scenario 91 passes; 50-trash-undo and 61-quit-while-busy adjusted for the new Space binding and staging-file cleanup. Gate: make test 430+6, ui-check 67/67, bench 6/7 (idle memory environmental). Next: Task 3.

- 2026-12-31 — Claude verified M5b Task 1 (88f2a5f): 373+6 tests pass, ui-check 66/66 (agent run), bench passes except idle memory (environmental, see Open issues). The Qwen task 1 attempt didn't compile; it's kept on branch qwen/m5b-task1-attempt. Next: Task 2 (Quick Look).

- 2026-12-31 — M5b Task 1 done by Claude Sonnet (88f2a5f). An earlier Qwen attempt did not compile; it is kept on `qwen/m5b-task1-attempt` and the task was redone from the plan. Next: Task 2 Quick Look.

- 2026-12-31 — M5b plan written by Claude for the local agent. Next: Task 1.

- 2026-12-31 — M5a must-fix done (c567618); v0.6.0 released by Claude. Next: M5b plan.

- 2026-12-31 — M5a review must-fixes done (c567618). Next: release v0.6.0.

- 2026-12-31 — M5a Task 2 done (5cdc893). Next: gate review → fixes → v0.6.0.

- 2026-12-31 — Added `AGENTS.md` (shared rules) and pointers for Continue/Cline/Roo/Kilo, so the user can switch between Claude Code and a local Qwen3-Coder. v0.5.0 released. M5a Task 1 merged, Task 2 running.
