# M4a carry-over (rulings and deferred items)

## Rulings
- Ruling: M4 split into M4a (this plan) and M4b (sizes, per-folder view, scroll/selection memory, badges, keep-awake, check boxes, tags) — budget — cost: M4 features arrive in two releases.
- Ruling: economy mode — T1 (core, worktree) ‖ T2 (app) in parallel; one fable review per task; scoped re-reviews by sonnet; full fable at gate; publish automatically after gate.
- User: $156.47/$200 used (resets Jan 1). Ruling: tight mode — no per-task fable reviews for T1/T2/T3; ONE fable review at the gate covers the whole branch; controller verifies each task with make test/ui-check. Stop at a clean committed point if budget runs out; resume after reset — cost: defects found later, larger single fix wave.
- T1: done 9f2a6ac on worktree-agent-a1cc196b998839cc7 (309+6). Merge after T2 commits. Ruling: moving other users' items refused (copy still works) — consistent with Trash owner rule — cost: /Users/Shared moves need Finder. Flag for gate: undo refuses after an app's atomic save (new inode) — e.g. rename, edit+save, ⌘Z rename refused; gate review to decide whether rename undo should match by name for files.
- T2: cbf3268 (307+6, ui 47/47, bench ok). Rulings (implementer, accepted): copied still-selected folder pastes into current folder; Copy Path quoted, ⌥ variant bare; move-paste clears pasteboard at start. T1 merged ec27aa4: 317+6 PASS. T3 → ad36383 (same implementer).
- Gate review (fable): READY AFTER FIXES, 1C/2I/8m. Must-fix: C1 breadcrumb spring cascade; I1 relax inode check for regular-file renameBack/moveBack (ruling decided by reviewer, accepted); rider M1 paste atomic read. I2 table spring chaining → M4b. Fix wave → ad36383. FIX_BASE 31cd5e7

## From the final review
## Carry-overs to M4b+

- I2 spring-loader "moved since it fired" guard for table and sidebar.
- M2, M3, M4, M7, M8.
- 68b (app → Finder synthetic drop) flaky ~1 in 3: quarantine or retry-with-fresh-Finder-window; root cause open.
- Not covered by scenarios: sidebar drop as move, breadcrumb drop without spring-loading, ⌥/⌘ drag modifiers, cross-volume and read-only-volume drops, protected folder drag in the real app (unit test only).
- Ruling stays: moving other users' items is refused (copy works).
- A drag out to Finder is performed by Finder and is not in the app's undo journal (undo it in Finder).

## Hand-test list (10 minutes, on throwaway folders)

1. Deep folder (bar shows the overflow button): drag a file, rest on a middle breadcrumb for 3 s → bar opens that folder once and stops; drop in the table → file is in that folder; ⌘Z puts it back.
2. Rename a .txt, edit and save it in TextEdit, ⌘Z in the app → old name back. Same after moving it to another folder.
3. ⌘X a file in the app (row dims), ⌘C another file in Finder, back in the app → row un-dims; ⌘V copies Finder's file, the cut file has not moved.
4. ⌘X a folder, open it, ⌘V → refused, nothing moved. Drag a folder onto itself / into its own subfolder → no drop badge.
5. Drag `~/Documents` (row in home) onto another folder → refused with a message, nothing moved.
6. Rename a file inline, ⌘C/⌘X/⌘V and ⌘A in the name field → text only. Same in the address bar (⌘L).
7. App → Finder drag (move within the volume) and Finder → app drag; with ⌥ (copy). Drag from a USB stick or a read-only DMG → copy badge, copy made.
8. Sidebar: drop a file ON a favourite → moved there, ⌘Z; drop a folder between favourites → pinned, not moved.
9. Open Terminal Here from the File menu, the background menu, a folder's menu and a breadcrumb's menu; set `defaults write <bundle id> terminalApp com.example.none` → alert, not silence.
10. Right-click: selected item keeps a multi-selection it is part of; Copy Path / ⌥ Copy as Pathname; Share; Services at the bottom.
