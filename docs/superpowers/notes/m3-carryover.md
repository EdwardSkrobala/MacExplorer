# M3 carry-over (rulings and deferred items)

## Rulings made during M3
## Rulings
- Ruling: concurrent operations allowed (Finder runs copies in parallel) — cost: two ops on the same items race; T5 UI may serialize per-destination later.
- Ruling: ErrorResolver gets applyToAll like conflicts (plan T5 sheet requires it) — fold into T1 fix round.
- T1 review: spec ✅ except error resolver; 0C/3I/12m (task-1-review.md). I1 error applyToAll; I2 partial package removal + undo trashes only copy; I3 verify size-only. Ruling: fold minors — cancelled partial folder → Trash (not in created); emptied merge sources rmdir'd (empty only). Round 1 → implementer resumed, FIX_BASE 7e1304a
- Ruling (T2): failed undo → pop the group, report failed steps, push nothing to redo (no partially-undone groups on the stack) — cost: user can't retry that undo; files stay where they are (no loss).
- T2 review: spec ✅; 0C/4I/11m. Rulings: I1 redo narrowed to record's items else undo-only; I2 undo/redo disabled while any op in flight; I3 guard steps.remove; I4 trash emptied merge source on trash-capable volumes (supersedes T1 rmdir ruling there), rmdir+recreate-with-attributes only on trashless. Round 1 → implementer resumed, FIX_BASE 2e03ae6
- T3 review: spec ✅; 0C/2I/9m. Rulings: I1 dependency-ordered renames, park one per cycle, visible temp '<name>.renaming-<hex>', check outside targets first; I2 undo of renames skips missing/occupied items, reverts rest, redo narrowed; warnings .startsWithDot/.trailingSpaceOrDot non-blocking; batch forward Skip stays all-or-none (UI labels it Cancel). Round 1 → implementer resumed, FIX_BASE d47e32c
- User budget flag (2026-12-31): $122.87/$200 used, resets Jan 1. Ruling: economy mode until reset — T5+T6 batched into one implementer + one Fable review; T7 one review; scoped re-reviews of small fix rounds done by sonnet (not fable); full fable review kept at T9 gate — cost: less independent scrutiny per fix.
- Ruling (⌫ safety): Move to Trash / Delete Permanently act only on a user-made selection (SelectionOrigin user); a programmatic auto-selection (after navigation/restore) makes ⌫ beep and do nothing. Plus guard must refuse: volume roots, "/", top-level system dirs (/Applications,/System,/Library,/Users,/usr,/bin,/sbin,/private,/opt,/Volumes), the home folder itself and its standard top-level folders (Desktop, Documents, Downloads, Library…), items not owned by the user unless confirmed — cost: a beep when user expects deletion of the auto-selected row.
- User: parallelize. Ruling: T7 split — T7a core (ArchiveService, Templates, mergeInto already in engine) runs NOW in an isolated worktree (sonnet) parallel to T4 review/fix; T7b app wiring (menus, scenarios 58/59) after T5+T6. T5+T6 batched after T4 fix (shared app files). — cost: merge of worktree branch.
- T4 review: CHANGES REQUIRED 1C/3I/9m. C-1 ⌥↑ from ~ auto-selects home in /Users, ⌫ would trash home via copy fallback (not tried). Fix round 1 → implementer resumed with rulings (a)(b)(c) + dev/inode comparison + trash helper verifying rename-only. FIX_BASE 3597151
- T7a review: spec ✅ safety ✅; 0C/2I/9m. I1 legacy-codepage zips fail (bsdtar Illegal byte sequence); I2 no symlink-then-file test. Ruling: retry with ditto -x -k + post-extract containment pass; staging hard-delete of own .partial accepted — engine scratch, not user data — cost: none. Fix round 1 → aa0462c (worktree).
- Parallel wave: T4 rereview → fable (a8ca542, data safety justifies fable over economy); T5+T6 → sonnet on m3 branch BASE 100d47d (adfa5b1); T8 → sonnet isolated worktree, no ui-check/bench (a0f488b); T7a fix round 1 → aa0462c worktree. Ruling: only one agent drives the screen at a time — T8 ui-check/bench run by controller after merge.
- T4 rereview 1 (fable): C-1/I-1/I-2/I-3 FIXED; no new C/I; minors N-1..N-6 deferred to T9 gate. Ruling: N-1 (arrow key on last row marks auto-selection as user's) accepted — a deliberate key press on the table, engine guard still protects home/standard folders — cost: one extra ⌫ path for the folder just left (lands in Trash, undoable).
- T5+T6: 356584d (261+6, ui 35/35, bench ok). Ruling: unchanged batch rows grey, Rename disabled only if all unchanged — Replace Text with partial matches must work — cost: none. T7a merged into m3 (clean).
- T5+6 review (fable): spec ✅, 0C/1I/7m. I1 hidden/minimized app auto-skips conflict / auto-cancels on error. Ruling: unhide+requestUserAttention then sheet; app-modal alert if no window. Economy ruling: fix round 1 combined with T7b on same implementer (adfa5b1); T7b review doubles as scoped re-review of I1 — cost: larger review diff. BASE for 7b review: 1396e64
- T8 review (fable): spec ✅, 0C/1I/7m. I1 (pre-existing, untouched code): user selection restored by URL keeps its user flag after outside rename+recreate/replace. Ruling: selection is by name on purpose — matches Finder/Explorer, atomic saves replace inodes on every save so identity-checking would drop the selection constantly; worst case the same-named file goes to Trash (undoable) — cost: rare surprise if another app swaps a file between selecting and ⌫. Minors → T9 gate.
- T7b review (fable): spec ✅ (pending ui-check), I1(T5-6) fixed; 0C/1I/11m. I1 AppDelegate:51 closing window/⌘Q mid-op quits silently. Ruling: app stays running when last window closes (spec §10), ⌘Q with ops running asks 'Stop N operations and quit?'; also fix Merge Into menu validation + sticky Replace across item kinds (now user-reachable). ui-check at 4029f89: 34 PASS / 5 FAIL — rerun capturing details.
- T7b fix round 2: 6b8192c (298+6, ui 41/41 ×2, bench ok). Ruling (economy): scoped re-review of 4029f89..6b8192c folded into T9 fable gate with explicit pointer — cost: findings surface one step later.
- User: $50 left — finish M3 within it. Ruling: after the gate review, ONE sonnet fix wave limited to must-fix items; controller verifies by make test + ui-check + bench (no separate re-review agent); then sign-off. No M4 start or release without asking — cost: fix wave not independently re-reviewed.

## Carry-over from the final review

## Minor (new in this review)
## Carry-over table

| Item | Source | Milestone |
|---|---|---|
| Refuse protected sources up front in `.move` too (children go, `rmdir` fails) | this review, I-2 | M4, before cut/paste and drag & drop |
| One operation at a time per destination folder; exFAT has no exclusive rename | m-4, Task 1 m5, ledger ruling | M4 |
| Undo steps carry dev+inode and refuse on mismatch | Task 2 m2 | M4 |
| Replace trashed before `EXDEV` is found; restore it | Task 1 m4 | M4 |
| Collapsed steps can drop a `restoreFromTrash` on a case collision | Task 1 m6 | M4 |
| `EEXIST` at commit should ask the conflict question again | Task 1 m7 | M4 |
| Same-folder detection through a symlinked parent | Task 1 m8 | M4 |
| Volumes without a Trash: offer "delete immediately"; Replace and undo there | Task 1, Task 2 new m1 | M4 |
| ⌫ after the user's own rename or duplicate | m-5 | M4 |
| Hold ⌘Z walks the whole journal (`undo` not once per press) | Task 4 M-8 | M4 |
| Arrow key on the last row marks an app selection as the user's | Task 4 N-1 (ruled) | M4, revisit with the context menu |
| Built-in New ▸ Text Document when the template is gone | Task 7b m7 | M4 (context menu) |
| Batch rename: Rename enabled with empty text; leading-space warning; date format field | Task 5-6 m4, Task 3 N4, m-8 | M4 |
| Sticky Replace for package against file; Merge sheet default | m-6, m-7 | M4 |
| Error and undo wording; undo titles with item names; name the item in the delete sheet | Task 2 m9 and m10, m-9, m-10 | M4 |
| Progress fraction regresses on move turned merge; skipped items end below 100 % | Task 1 m1 | M4 |
| A cancelled undo drops its remaining steps; permanent delete leaves redo standing; redo re-derives auto names | Task 2 m1, m6, m8 | M4 |
| One Trash entry per emptied subfolder; Empty Trash breaks merge undo | Task 2 new m3 | M4 |
| Orphan `._` files on exFAT/FAT | m-3 | M4 |
| Rename editor not moved on column or window resize | Task 4 M-9 | M4 |
| `onBusyChange` and the progress panel assume one window | this review | M5 |
| Container of a protected link target can be trashed; iCloud Drive root not in the guard list | Task 4 N-4, this review | M5 |
| Selection restored by name after an outside replace | Task 8 I1 (ruled) | M5 |
| Zip names outside CP437 and UTF-8; archives with absolute symlinks refused whole | Tasks 7a, 7b | M6 |
| Leftover `.macexplorer-*.partial` after a crash or force quit | Task 7a M4 | M6 |
| `isVolumeRoot` cost per folder in a permanent delete; pre-flight walks of large packages; executor without a cap | Task 4 N-5, Task 1 | M6 (performance pass) |
| FolderWatcher and BrowserState minors m1-m7 | Task 8 | M6 (performance pass) |
| Tests: 2 GB file, cross-volume merge cancel, case-sensitive volume, stuck temp name, cancelled undo | Tasks 1-3 | M4 test debt |
| `lowercased()` against APFS folding; temp-name collision; hard-link case rename | Task 3 N2, N3, N6 | Not planned (fail-safe) |

Closed since they were deferred: Task 4 M-1 (menu keys under a sheet), Task 5-6 m1, m2 and m7, Task 7b m1, m2, m4, m5, m9 and m11, Task 2 m4 (`measure` no longer throws anything but a cancel), Task 1 exFAT item count (m-3).


## Hand-test list

1. **External drive (exFAT or APFS):** Merge Into from an internal folder into a folder on the drive, with an `.app` and a file over 2 GB inside. Cancel half-way and check each file is in exactly one place; then run it to the end and ⌘Z.
2. **Trash on the external drive:** ⌫ on a file there, then ⌘Z. Trigger a Replace conflict there.
3. **iCloud Drive:** ⌫ and ⌘Z on a file; Duplicate a file that is not downloaded; F2 rename.
4. **Network share, if available:** ⌫ (expect a clear "can't be moved to the Trash" error), Delete Permanently, Duplicate, a case-only rename.
5. **Stray ⌫:** go Up or Back and press ⌫ at once (expect a beep). Select `Documents` in the home folder and press ⌫ (expect a refusal).
6. **Delete Permanently by keyboard:** Return and Escape must both cancel. With Keyboard navigation on, Space must not delete (after fix 3).
7. **Quit and close:** ⌘Q during a large Duplicate, both Cancel and Stop and Quit. Close the window mid-operation and answer a conflict with no window. After fix 1: no window, ⌘Q, then a pending error.
8. **Merge Into:** two folders with Swap, then ⌘Z; one folder with the panel. After fix 2: merging `Documents` is refused with nothing moved.
9. **Batch rename:** three or more files, including swapped names (a↔b) and a case-only change; ⌘Z.
10. **Archives:** Compress a folder to Zip and to 7z, Extract both, ⌘Z. Try a password-protected zip and a zip made on Windows with non-ASCII names.
