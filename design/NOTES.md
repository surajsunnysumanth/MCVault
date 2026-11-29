# MCVault round 3 — notes (mockup.html, six screens at 1600×1000)
**Three structural decisions.** 1) The panes float as cards on the navy field. The toolbar sits on the field in the title row, with no strip. The browser is one card whose header states the query as a title ("All clips · 33 of 462 match"), and the filter bar reads as a sentence of chips with the other six filters one click away. 2) The status bar becomes a glass **activity dock** across browser + inspector: totals | each job as a pill with its own bar (Stop and Undo inline) | one notice. Every menu-only action got a visible home: the poster-rotate and mcraw4vulkan strip in the inspector, Cache… in the sidebar footer, Move summary and Undo in the dock. 3) The inspector is a column of verdict-first cards: preview + actions, Review (Pick and Reject as real buttons), Capture with attribution, File. The same column becomes the **offload plan** in phone mode (mode, date-folder destination, checks, in flight, receipts) and the **day detail** in Calendar.

**Tokens.** The palette is unchanged. Added tokens: `--brandLine` (dark `#00c4ff`; light `#0085b3` measures 4.16:1 on card, 3.59 on selection, 3.64 on field, 3.88 on page. The suggested `#0091c4` measured only 3.08 on the light selection, so it fails there), `--artScrim #030b13c7`, `--fillHighlight`, `--artLine`, and the layout tokens `--pageGutter 12`, `--dockHeight 40`, `--rowHeight 42`, `--phoneRow 30`, `--tableHead 30`. Re-set for the new arrangement: `--sidebar-width` 224→232 and `--inspector-width` 304→348. All rules, selection edges, rings and progress fills use `--brandLine`. `--brand` stays for large shapes only.
**Measured contrast.** Body text worst case is 5.02 (light `--tertiary` on `--selection`). The others: dark tertiary on selection 5.31, light tertiary on field 5.10, artMeta on the worst-case scrim over a white poster 6.75, warning on its wash 7.75 dark / 6.45 light, white on `--fill` 6.49, ok on okWash 8.70 / 6.26, error on card 6.47 / 7.09. Boundaries: brandLine dark 8.32 card / 5.72 selection, light figures above. `--controlEdge` (checkboxes, switches, add-filter dashes) dark 4.77 card / 4.10 field, light 4.39 card / 3.79 selection / 3.85 field. Hairlines are separators, not boundaries. White on `#fc0e2f` (4.01) is never used.

**Coverage map** (screen numbers: 1 list dark · 2 grid · 3 library-grid · 4 calendar · 5 phone-offload · 6 list light)
- N1 → toolbar **Refresh ⌘R** (idle on 2–5; "Refreshing 18/27" on 1/6) + dock job "Refresh 18/27 · 261121_134019_VIDEO_117mm.mcraw" (1/6) + notice "Refresh: 27 clips indexed." (2, 3)
- N2 → 5: Destination card, badge "Filed by shooting day", folder preview RAAJ/20261121/ "new · 7 of 12 filed", four rule lines (260622_… → 20260622/; project folder keeps collecting, 20260221 - Immersive Experience; two projects → plain date; no date → phone path); sidebar RAAJ "Receiving · 20261121"
- N3 → `brand/AppIcon.png` in the sidebar identity row (all six) and the empty state in the library-grid inspector (3)
- N4 → Capture card "Captured with" + `lockup-horizontal.png` on the `--attributionField` plate with clear space (1, 2, 6)
- 1 → sidebar LIBRARY: All clips 462 (selected on 1, 3, 4, 6) and Picks
- 2 → sidebar LOCATIONS: RAAJ 452, VAULT 8, Macintosh HD 2, SEAGATESSD empty, LB-2TB 61
- 3 → LB-2TB amber row "Not connected · readable"; list row 261114_191618 with the poster glyph + "LB-2TB · Offline · can't play or move"; offline tile (3); 14 Nov (4)
- 4 → FOLDERS · RAAJ tree: RAAJ expanded, subtotal "Σ 452", 12 nested folders with counts; phone tree Internal storage Σ 21 › DCIM › MotionCam (5)
- 5 → sidebar DIRECT ATTACHED "Galaxy S25 Ultra · USB · sm-s938b · 21" + screen 5
- 6 → toolbar segmented List / Grid / Calendar, active thumb marked (List 1/5/6, Grid 2/3, Calendar 4)
- 7 → toolbar **Drill down** switch with the word On/Off (On 1/3/4/6, Off 2/5) + dock drill-down state (2, 3)
- 8 → toolbar tile-size slider with value (180 pt on 2, 110 pt on 3)
- 9 → toolbar search field "Search file, lens, device, folder"
- 10 → File column header in accent with ↓ + table footer "Sorted by File, newest first"; sort button in the grid header
- 11 → dock "1 selected" / "3 selected" / "12 selected"; ⌘A / Esc in the table footer; Select all ⌘A in the empty state; Select all / Deselect (5)
- 12 → pager "1–16 of 33" (1/6), "1–15 of 24" (2), "1–40 of 60" (3)
- 13 → chips "Device · Galaxy S25 Ultra", "Lens · 117 mm" plus "+ Frame rate / Resolution / Tag / Rating / Flag / Day" add pills; "Day · Sat 21 Nov 2026" chip (4)
- 14 → "Clear filters" at the end of the filter bar (1, 4, 6)
- 15 → "Save view" button in the browser header (1/6); SAVED VIEWS "117 mm tele" in the sidebar; "Apply '117 mm tele'" (2, 3)
- 16 → nine-column table File · Shot · Duration · fps · Resolution · ISO · Shutter · Lens · Device with the real rows (1/6)
- 17 → 27×36 poster in every File cell
- 18 → drag grip on the selected row; VAULT drawn as a drop target "Drop · move 3" (2); dock "Dragging 3 clips onto VAULT"; footer hint
- 19 → ⋯ button at the end of every row (accented on the selected row)
- 20 → 260801_183904 and 260801_183851 letterboxed in 3:4 tiles with an orientation glyph, no caption (2); more on 3
- 21 → three tiles with ring + checkmark (2)
- 22 → calendar: counts on 14 / 17 / 21 Nov, 21 selected with ring, day-detail card (4)
- 23 → 88 px "21" in the day detail, used once (4)
- 24 → play disc on the inspector preview + "Play preview ⌘Y" (1/6); "Play first" (2)
- 25 → five empty stars, "No rating" (1/6, bulk on 2)
- 26 → six hollow label rings, red to purple, "no label"
- 27 → "Pick · keep" (flag) and "Reject · drop" (cross), separate buttons with word + glyph
- 28 → "Add tag…" and "Add a note…" fields; no invented tags
- 29 → Capture ledger: date, sensor buffer, fps, ISO, shutter, lens, scene/take, device + raw `sm-s938b`, serial
- 30 → File card "Mount DNG sequence"
- 31 → File card "Reveal" (also bulk on 2)
- 32 → File card "Move to volume… ⇧⌘M"; "Move 3 to volume…" (2)
- 33 → bulk inspector on 2: "3 clips selected", stacked posters, amber "applies to all 3" warning, bulk review and file actions
- 34 → breadcrumb Internal storage › DCIM › MotionCam + "12 of 21 selected · 11.23 GB" + row checkboxes (5)
- 35 → Mode card Copy / Offload; Offload in red with "Destructive" and "Deletes from phone" (5)
- 36 → "Verify with MD5" switch (5)
- 37 → In-flight card "7 of 12 offloaded", bar, current file, Stop; dock Offload job + Stop; per-row states (5)
- 38 → receipt row "7 removed from phone · rewritten after every file" + Reveal + "All receipts for Galaxy S25 Ultra" (5)
- 39 → "Index after offload" switch (5)
- 40 → inspector strip ⟲ ⌘[ / ⟳ ⌘] (1/6); rotate buttons on the bulk hero (2); dock "Posters rotating 1/1"
- 41 → inspector strip "mcraw4vulkan ⌘E" (1/6)
- 42 → dock "Undo move" next to the finished "Move 3 clips → VAULT" job (5)
- 43 → dock "Move summary" entry point (5)
- 44 → sidebar footer "Cache… ⌘," (all six)
- 45 → dock totals: "33 clips · 49.60 GB · 6,210 frames" (1/6), "60 clips · 84.30 GB · 11,503 frames" (3, 4), and so on
- 46 → dock jobs: Refresh + Posters (1/6), Offload + Move (5)
- 47 → dock notices: LB-2TB amber (1, 4, 6), "Refresh: 27 clips indexed." (2, 3)

**Deliberately not done.** I did not draw the context menu, the Move-summary sheet or the Cache sheet open; their entry points are visible. Counts DATA.md doesn't hold are em dashes: nine folders, Picks, the phone serial. I didn't read reference/round2 or any Swift, and built no screenshot harness. The light list (6) uses the identical markup to (1). mockup.html was written by a generator script kept outside the workspace; the deliverable itself is static.

**Amendment (owner feedback).** The 2 px cyan rail on selected rows (`box-shadow: inset 2px 0 0
var(--brandLine)` on `.nav.sel`, `.tn.sel`, `.tr.sel`, `.ftree .hot`) is gone. The owner read it as a
bracket. Selection is now the `--selection` wash alone, plus `--text` on the selected row's label and
icon in the sidebar. Removed from the table row too, for consistency: a filled row is the standard
macOS selection cue and it was the only other place the rail appeared. `--brandLine` still carries
progress fills, focus rings and card rules (15 uses), so it remains the boundary colour.
