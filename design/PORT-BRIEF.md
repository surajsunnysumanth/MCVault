# MCVault — port brief (phase two)

You drew `design/mockup.html`; this is you implementing it. The mockup is the spec, the six PNGs in
`design/screens/` are the targets, and `design/TOKENS.css` is the palette. Nothing gets re-designed
here: if something is wrong once it is on real pixels, fix `design/mockup.html` first, say so, and
carry the change down. One source of truth.

## Ground rules

- **Never launch the GUI.** The owner runs a tiling window manager; a stolen focus derails their
  session. Verify with `--snapshot` only. Never `open MCVault.app`, never `NSApp.activate` in a
  verification path.
- **Every slice ends green**: `swift build`, `swift test` (currently 161 tests, no failures), and one
  `--snapshot` per affected view compared against the matching PNG in `design/screens/`.
- **Behaviour does not change.** This is a visual port. If a control in the mockup needs a model
  accessor that does not exist, add the smallest one — but do not change filtering, moving, offload,
  indexing or catalogue logic.
- **Commit per slice**, one sentence each, and state in the message which slice it is.
- `enum C` in `Views.swift` is the old palette. It gets retired slice by slice, not in one sweep:
  each slice migrates the views it owns, and `C` disappears when the last view stops using it.

## Slice 0 — make the screens verifiable (do this first)

`MCVaultApp --snapshot` today renders one hand-built sidebar mock-up, not the app. Without a
renderer for the real screens, every later slice is unverifiable, so fix that first.

- Extend the snapshot path so `--snapshot <out.png> --view <list|grid|calendar|phone|sidebar>
  --appearance <dark|light>` renders the **real** `LibraryView` (with a real `LibraryModel` on the
  real catalogue) at 1600×1000, writes a PNG and exits before any window is ordered on screen.
  An offscreen `NSWindow`/`NSHostingView` that is never `orderFront`ed and never activates the app is
  acceptable; an on-screen window is not.
- Keep the existing `--snapshot` behaviour for the sidebar if the new code path can share it;
  otherwise leave the old one alone and add the new views beside it.
- Gate: all five views render at 1600×1000, dark and light, and the PNGs show the **current**
  (pre-port) design faithfully — that is the "before" reference, so a later slice can be diffed
  against it.

## Slice 1 — the palette

- New `Sources/MCVaultApp/Theme.swift`: every token in `design/TOKENS.css`, both appearances, as
  `dynamic(light:dark:)` pairs, grouped exactly like `design/KistaTheme.swift` (`Accent`, `Surface`,
  `Text`, `Status`, `Field`, `Glass`, `Module`, `Control`, plus `Radius`, `Type`, `Space`, `Motion`).
  Names match the CSS custom properties so the two files can be read side by side.
- Include `--brandLine` (`#00C4FF` dark, `#0085B3` light) — it is the boundary colour for rules,
  selection edges and focus rings.
- Remove `.preferredColorScheme(.dark)` from the `WindowGroup` so the app follows the system
  appearance; the light appearance now exists.
- Do not migrate any view yet. `enum C` stays until its slice.
- Gate: builds, tests green, `--appearance light` snapshot shows the light appearance resolving
  (the views will still be old colours — that is expected; what is being proved is that the
  appearance plumbing works).

## Slices 2–6

Same shape each time: migrate the views the slice owns, then gate.

2. **Sidebar** — identity row with `brand/AppIcon.png`, library, saved views, volumes with counts and
   the disconnected state, phone section, folder tree with subtotals, footer (with Cache…), and the
   selection treatment: filled `--selection` pill, accent label, **no left rail**.
3. **List** — title-row toolbar (view switch, drill down, tile size, colour, search, Refresh),
   filter chips + refine row + Save view, the nine-column table on its card, sort indicator, paging,
   selection and drag-to-move.
4. **Inspector** — preview card with Play, Review (stars, six labels, Pick/Reject, tags, notes),
   Capture with the MotionCam lockup, File (Mount DNG, Reveal, Move), bulk mode, offline notice.
5. **Grid and calendar** — 3:4 tiles with letterboxing and tile-size control, selection ring, offline
   tile; month counts, day detail and the 88 px day number.
6. **Phone offload + the activity dock** — phone tree, Copy/Offload, MD5 and index-after, the
   date-folder destination card, progress with Stop, receipts; and the status bar as the dock with
   one pill per job (Refresh, Posters, Offload, Move) plus Undo and the notice.

## Acceptance at the end

- Every row of `design/FEATURE-COVERAGE.md` still works in the app.
- `swift test` green; `scripts/*-selftest.sh` still pass.
- Dark and light snapshots of all five views compared against `design/screens/`, with the deltas
  that remain justified one by one in a short `design/PORT-NOTES.md`.
