# Port notes — deltas between the mockup and the app

Kept as the port proceeds. A delta is only acceptable if it is written down here with a reason.

## Spec errors found in the mockup (the app is right)

- **`Shot` column.** The mockup shows `— / —`, drawn from an inventory line that said Shot held
  scene/take. It does not: `LibraryModel.shot(_:)` formats the clip's shooting date and time
  (`27 Nov 08:55`). The app keeps its data; the mockup's column was wrong. The app widens the column
  to 94 pt to hold a time, taking the width from Lens and Device.
- **`TOKENS.css`** was round 2's file when the port began — missing `--brandLine`, `--artScrim`,
  `--artHighlight`, `--artLine` and the layout tokens, and carrying the old 224/304 pane widths. It
  was re-extracted from `design/mockup.html` before slice 2; `Theme.swift` matched the mockup
  already, so only the file changed.
- **Capture ledger: Scene / take and Serial.** The same error as the Shot column. The catalogue holds
  neither, so both rows could only ever read `—`. The mockup (screens 1 and 6) now gives those two rows
  to header fields the clip does have: **Aperture** (`f/3.4`) and **Audio** (`2 ch · 48 kHz`), with the
  real values for 261121_151521. The PNGs in `design/screens/` were not re-rendered and still show the
  old rows.
- **`.offb` on the art.** The offline badge on a tile and on a calendar day uses `--warning`. That works in
  dark, but in light `--warning` is `#715300`, which is nearly invisible on the `#102538` badge wash. The
  art looks the same in both appearances, so the app uses `--badgeInk` (`#f2b30e` in both, which is dark
  `--warning`). The small offline tile's amber volume line uses it too.
- **The 88 pt figure is the day's clip count.** The brief calls it "the 88 px day number". The mockup's
  markup sets `.big` to the count, with "clips" beside it. On 21 Nov there are 21 clips, so the two
  happen to match. The app shows the count; the date is in the eyebrow above it.
- **Selection rail.** The mockup originally drew a 2 px `--brandLine` inset rail on selected rows.
  The owner read it as a bracket; it is gone from the mockup and the app uses the filled
  `--selection` pill with a `--text` label.

## Deliberate deltas (design cannot supply the data)

- **Traffic-light dots** are not drawn in the app: the real window has a title bar. Drawing them
  would fake window controls.
- **Phone row's clip count arrives with the listing.** The count on the right is the phone's clip
  files once its folder has been listed (slice 6); until then the row shows only its storage line and
  the "new since" badge.
- **Drop target has no "Drop · move 3" label** — the drag callback does not know how many clips are
  being dragged. The row still shows the `--wash` fill and `--brandLine` edge while dragging.
- **Text metrics.** The mockup was drawn in Chrome; AppKit draws the same 11–12 pt text slightly
  wider (`4080×3060` is 68 pt against the mockup's 60). Columns and the identity subtitle are sized
  to the app's real text, not the mockup's.
- **Device names** show the raw model id (`sm-s938b`): there is no marketing-name lookup in the
  catalogue, and inventing one would be a data change.
- **No scroll bars** on the sidebar, the table or the inspector, as in the mockup. All three still scroll.
- **MotionCam lockup.** `brand/lockup-horizontal.png` is not in the repo or on the build machine. The
  app reads it from the bundle's Resources (`scripts/bundle-app.sh` and `scripts/snapshot.sh` copy
  `brand/lockup-horizontal.png` when it is present). Until it is added, the plate says "MotionCam" in
  plain text. That is a stand-in, not a redrawn mark.
- **⋯ on the preview strip** (26 pt, `.ib`). The old inspector's icon row also had: open in its own
  full-resolution window, export the frame as DNG, preview sound, and the CST/LOG look. The mockup's
  strip has no room for them, so they are in this menu. In bulk, the menu also has mcraw4vulkan.
- **The in-pane player is not drawn in the mockup.** While a clip is loaded, the preview card's hero
  becomes a 4:3 viewport at the card's width. Under it are the timeline, Play/Pause ⌘Y, Stop, CST/LOG,
  sound and the Highlights slider, which are the old inspector's transport.
- **Set states are not drawn in the mockup.** It draws only unset controls. In the app, set stars are
  filled in `--text` and a set label is filled. Pick and Reject take their status wash, edge and ink
  (`--ok…`, `--error…`). Clicking a set control again clears it, which replaces the old Clear/None
  links. Tags already on the clip show as `--wash` chips above Add tag…, and × removes one.
- **Bulk "Play preview", not "Play first".** ⌘Y plays the focused clip (the last one clicked), not the
  first, so the button says what it does.
- **The bulk File card keeps "Mount N as DNG sequences".** The old inspector mounted the whole selection.
  The caption drops "VAULT is highlighted as the drop target", because that described a drag in
  progress.
- **Mounted clips.** The mount button becomes Unmount, and the ledger gains "Mounted · DNG sequence ·
  Show in Finder". These replace the old unmount and reveal-mount icons.
- **No notes field in bulk**, as in the mockup. `setNotes` writes only the focused clip, which would
  contradict "applies to all N".
- **Offline.** The notice card above the inspector is not in the mockup. It uses `.bulkw`'s amber
  vocabulary on a card. The File status reads Offline in `--warning`, the poster gets the `--artScrim`
  and a drive glyph, and Play, mcraw4vulkan, Mount, Reveal and Move are drawn as `.btn.dis`. They stay
  clickable: as before, a click explains that the disk is not connected.
- **Header fields no longer shown in the inspector:** camera id, app version, capture mode, CFA,
  binning, sensor rotation, focus distance and the full path. The mockup's ledger does not have them.
  Frames and duration are in the hero line, and the path's folder is in the File ledger, with Reveal
  beside it.
- **File name wrapping.** AppKit wraps `261127_085538_VIDEO_117mm.mcraw` before `.mcraw`. The mockup's
  `break-all` wraps it after `VIDEO_`.

### Grid and calendar (slice 5)

- **Columns.** The mockup's 5 × 180 px tiles are 12 px wider than the card, so the last column runs past
  the 24 px margin. The app picks the column count whose width is closest to the slider's value, then
  stretches the tiles to fill the row. 180 pt gives five 177.6 pt tiles and 110 pt gives eight 108 pt
  tiles, matching screens 2 and 3. Below 150 pt a tile takes `.tiles.small`.
- **The tile's second line is cut at 180 pt.** AppKit sets "24.00 fps · 4080×3060 · TC 08:55:38" at 183 pt,
  and the tile has 162 pt inside its padding (Chrome fit it in 164). The line keeps the spec's 10 pt and
  cuts the end. The tile's tooltip has the whole caption, and from about 200 pt the line fits.
- **The Offline badge drops its word when the row is crowded.** In a 108 pt tile, a long duration
  ("11.0 s") or the selection check leaves no room for "Offline", so only the drive glyph shows. As in
  the mockup, the tile's art gets no scrim. The old grid dimmed the poster to 28%.
- **Landscape clips.** The posters say which clips are landscape, and most of the catalogue's
  `4080×3060` clips have not been rotated. So most tiles show the orientation glyph and drop the scrims,
  as `.tile.land` does.
- **Grid header.** The sort button (`.ghost` with ↓) sits beside the pager. Its label comes from the actual
  sort: "Shot, newest", where the mockup has "File, newest". Save view stays in the header in Grid and
  Calendar, although the mockup has it only on the list. Hiding it would mean a Grid or Calendar view
  could not be saved. The header's eyebrow and count stay as slice 3 built them. Screens 2 and 3 have
  "RAAJ › FOLDER", "24 clips · direct children" and "462 clips on 5 volumes". **Apply "117 mm tele"**
  (the filter row's saved-view link) is not built; saved views are applied from the sidebar. The filter
  row's label reads "Filter by" when no chip is set and "Refine" after chips, as the mockup does.
- **Picking a day.** A click sets the Day filter: the day gets the ring, the chip appears and the column
  becomes the day detail. A second click clears it. A double-click picks the day and opens Grid. This
  replaces the old drill-in day view, which showed the day's clips as a grid with a "‹ Calendar" link.
  **Show N in List** and **In Grid** now lead into the day, and the chip's × leads back out. The month
  counts every clip that passes the other filters, so picking one day does not empty the rest of the
  month. The model gained `dayScope`, `calendarMonth` and `pickDay(_:)`.
- **Month grid.** Days from the next month are drawn as `.day.out`, as in the mockup, and so are days from
  the previous month ("Oct 26"). A five-week month gets 136 pt rows. A six-week month divides the
  height between its rows. A shooting day's mosaic shows its first, middle and last clips.
- **Day detail beyond the mockup.** The mockup draws only a picked day. With no day picked, the column
  says how to pick one and lists the month's shooting days. The day's strip stops at four rows; a
  longer day ends in a "+N" cell. Clicking a poster opens that clip in Grid. "Also this month" lists 12
  days, then says how many more, and clicking a row picks that day. The Ratings line reads "None set"
  or "3 rated · 2 picks · 1 reject".
- **The phone contact sheet** (the phone in Grid) uses the library's tile. A phone clip has no header
  until it is pulled, so the caption gives the name, size and date. "New" and "On disk" are pills in
  the duration and lens positions. Around the tiles, the phone's header, action bar and frame are the
  phone-offload screen (slice 6), and they keep the old palette.
- **Verification flags.** `--snapshot` takes `--tile <pt>` (default 180, so that every run is the same),
  `--day <yyyy-MM-dd>` (default: the most recent shooting day) and `--offline <volume>`. The last one
  draws a mounted volume as unplugged; the catalogue's volumes were all mounted, so this is how the
  offline tile and day badge were checked. `scripts/snapshot.sh` passes these through `SNAPSHOT_ARGS`.

### The activity dock (slice 6)

- **No "Dragging 3 clips onto VAULT" pill** (screen 2). A drag in progress is AppKit's; the drop callback
  does not know how many clips are coming or that a drag has started, for the same reason as the missing
  "Drop · move 3" label. The dock shows the move once it runs, and the finished move afterwards.
- **The Posters bar fills per poster done.** A rotation reports nothing while it runs, so at "rotating
  1/1" the bar is empty. The mockup draws 40%, which no data supports.
- **No frame total on the phone** ("21 on phone · 23.18 GB", not "· 2,535 frames"). A phone clip has no
  header until it is pulled.
- **The Offload figure counts the file in flight** (6.49 of 11.23 GB at 7/12 with the eighth at 41%). The
  mockup's text says 6.09, the seven finished files, but its 57% bar is the 6.49 figure. The app
  keeps text and bar in step.
- **Digit grouping follows the system locale.** On an en-IN system the library's frames read
  "1,03,463"; the mockup was drawn with Western grouping.
- **Beyond the mockup:** a Mount pill while DNG sequences mount; Offload reads Copy for a Copy batch; a
  finished move that failed or was refused is an amber `--warningWash` pill instead of `--okWash`. The
  build stamp, which the old strip showed as text, is the totals' tooltip. The "Drill down on · …"
  remark shows only when at most one job is running and there is no warning, as on screens 2 and 3.
- **Undo move** shows only when the mover's undo log allows one, as the old menu item did.
- **Verification flags.** `--jobs refresh,posters,moved,notice` stages screen 1's two pills, a finished
  three-clip move onto VAULT with Move summary and Undo move, and the "Refresh: 27 clips indexed."
  notice. Only published state is set: nothing runs and nothing is written.

### Receipts (slice 6)

- **The card has three states; the mockup draws one.** While a batch runs it is screen 5's "In flight":
  Stop, the count and bytes, the bar, the file, then the receipt row ("Receipt · 7 removed from phone",
  "rewritten after every file", Reveal) and All receipts for the phone. After the batch it is
  "Last batch": the outcome line ("Filed under RAAJ", or what indexing found), failures in `--error`,
  "written" (or "not written: …" in `--error`) under the receipt, and Batch details for the per-file
  sheet. With no batch it is "Receipts": the phone's newest receipt as "Last · 2 removed from phone",
  its date, mode and folder, with Reveal; or, with none, a line saying every batch writes one.
- **Index after offload names the destination, not the day folder** ("runs the indexer on RAAJ", where
  the mockup says "RAAJ/20261121"). The indexer scans the destination root (`Scanner.scan(roots:
  [destination])`); naming the day folder would describe narrower work than happens.
- **Verification flags.** `--batch n:n` ends the staged batch the way a finished one ends, for "Last
  batch". `SNAPSHOT_RECEIPT=1 scripts/snapshot.sh` writes one earlier receipt into the scratch phone's
  receipts folder for the "Receipts" state.

## Behaviour that came with the design

- **Picks works.** It filters to flagged clips through the same setting as the Flag filter; All clips
  clears it. The model gained `showLibrary(picksOnly:)`, `showingLibrary` and `picksCount`.
- **Saved views always show.** They previously appeared only when a DNG sequence was mounted.
- **Fixed panes.** `HSplitView` was replaced by design-width panes (232 / browser / 348) whose gutters
  still resize them, because the split view ignored the ideal width and rendered the sidebar ~380 pt.
  That replacement broke resizing; see below.

### Window sizes (resize fix, 28 Nov 2026)

**Cause.** Replacing `HSplitView` with fixed-width panes left nothing in the window that could give
way. The sidebar and inspector held 232 and 348 whatever the window was. The browser card could not
shrink below its filter bar (nine fixed-size pills, ~700 pt), and the toolbar's controls added up to
more than a narrow title row. Below about 1500 pt the row's minimum width was wider than the window, so
SwiftUI centred an overflowing `HStack`. The sidebar was cut off on the left and the inspector and
search field on the right, and the table's File column collapsed to nothing. Only 1600 × 1000, the one
size the mockup was drawn and checked at, was right.

**Rules now.**

- **Panes yield, in one place.** `PaneLayout` (Views.swift) resolves the drawn widths from the window
  width and the remembered ones. The panes keep their widths while the card still gets the table's
  natural width (below). Past that, the inspector yields first (348 → 300), then the sidebar
  (232 → 180). Both return to their remembered widths when the window grows. A gutter drag starts from
  the drawn width, stays inside `PaneLayout.dragRange` (what fits, so the gutter tracks the pointer)
  and sets the remembered width. Widening the sidebar squeezes the inspector first; widening the
  inspector never squeezes the sidebar.
- **Nothing paints outside its pane.** The sidebar and inspector clip to their frames, plus 4 pt for the
  cards' shadows (`paneClip`), which is a third of the gutter. The browser card already clips to its
  rounded shape.
- **The table scrolls; it never drops a column.** Its natural width is the eight fixed columns plus
  the ⋯ column plus a 200 pt floor for File: 856 pt, or 880 pt as a card. Narrower than that, header and
  rows scroll sideways together in one horizontal scroller, so the right-hand columns stay reachable.
  At or above it the scroller is disabled and shows no bar, and the layout is the one it always had.
- **The browser header and filter bar wrap.** The filter pills flow onto a second row (`FlowRows`) when
  one row does not fit. The header (`HeaderRows`, also the phone header's) stays one row while the
  title gets 120 pt. Then the controls drop to a second row, right-aligned. Then the count joins them.
  Then each gets a row of its own.
- **Window.** The minimum is 1020 × 620 (`AppRoot.minimumSize`): both panes at their floors, the card
  at 504 with the table scrolling. The default is 1440 × 900, where the table has its natural width
  with the inspector at 300. macOS shrinks it to fit a smaller screen.
- **The toolbar gives way without clipping.** Every control is fixed-size. The search field takes up
  to the design's 300 and shrinks to a floor of 160. Then the toolbar steps through compact forms
  (`ViewThatFits`): Colour drops to its glyph; Refresh drops its ⌘R hint and, while busy, the word
  "Refreshing" (the dock pill says it); the view switch drops its words for glyphs (in tooltips), with
  the search floor at 120. Grid at 1020 needs the last step; List at 1020 needs only the first.
- **What else gives way below the design's widths.** Each falls back only when its design form does
  not fit. The inspector strip's rotate buttons drop their key hints, then mcraw4vulkan its own. The
  hero's "3.8 s · 92 frames · 958.4 MB" wraps instead of losing the size. The sidebar footer stacks
  its caption over Cache…. The dock drops each job's file name and bar, and the move links keep only
  their glyphs (tooltips keep all of them). Calendar days smaller than 100 × 96 show the date and
  count only; their tooltip carries the lenses and the offline volume. The search prompt ends in an
  ellipsis, not mid-letter.
- **Verified** with `scripts/snapshot.sh` at `--size` 1020×620, 1100×700, 1240×720, 1440×900 and
  1600×1000 for list and grid, dark and light. At 1020 × 620 it was also checked for calendar, phone,
  `--select 0`, and `--select 3 --jobs refresh,posters,moved,notice`. At 1600 × 1000 the renders are
  pixel-identical to the previous build's (list, grid, calendar, phone, `--select 0`, `--select 3`,
  `--tile 110`), so they match `design/screens/` exactly as before.
- **Still narrow, by design.** At 300 pt the bulk Capture ledger cuts long ranges in the middle, as its
  Lens row already did at 348. In the busiest dock (three jobs, the warning and both links at 1020) the
  totals and the warning truncate. The warning's tooltip carries it; the totals' tooltip is the build
  stamp, so they are cut until a job ends.

### The inspector with nothing selected (final audit)

Screen 3's column, built in the final audit because the audit found it missing: the app mark,
"Nothing selected", Select all ⌘A, Refresh ⌘R, and "Where the clips live", one `.vol` row per volume.

- **"⌘A selects all 478", not "all 40 on this page".** ⌘A selects the whole working view, as the list's
  footer says, so the line counts the working view. It says "rows" in List and "tiles" in Grid. With no
  clips in the view, the line says so and Select all is not drawn.
- **When it shows.** The model focuses the first clip on load, so the column shows only once Esc (or
  Deselect) has cleared the selection. Before this, the browser took the column's width.
- **Volume rows** are sorted by clip count, as in the mockup. Each bar is drawn against the largest
  volume. An unplugged volume gets the amber plate, an amber bar and "not connected". An empty one
  reads "empty · no MCRAW", the boot volume "internal" and the rest "external".
- **Verification flag.** `--select <n>` selects the first n clips as ⌘-clicks would (screen 2's bulk
  inspector); `--select 0` is Esc (screen 3).

## Open

- **`enum C` is not retired.** No view in the five screens uses it any more. `CacheSheet.swift` (the
  Cache… sheet), `MoveUI.swift` (the move destination and Move summary sheets) and `PlayerWindow.swift`
  (the full-resolution player) still do. None of the three is drawn in the mockup, so porting them
  would mean designing them here, which the brief rules out. They need a mockup pass first. Until then
  they keep the old dark palette in both appearances.
- Drop `brand/lockup-horizontal.png` into the repo to replace the plain-text plate.
- **Index after offload has no dock pill.** It runs after the batch ends, through `Scanner.scan`, not
  `refreshLibrary()`, so neither the Offload nor the Refresh pill covers it. The old strip did not show
  it either; the notice "Indexed N clip(s) from …" lands when it finishes. A pill would need a new
  published flag, a behaviour addition the brief's job list (Refresh, Posters, Offload, Move) does not ask for.
- The PNGs in `design/screens/` were not re-rendered after the mockup's corrections (the Shot column,
  the Capture rows). They still show the old values.

## Acceptance (final audit, 27 Nov 2026)

`swift build` clean; `swift test` 161 tests, 0 failures; `scripts/move-selftest.sh` 32/32,
`offload-selftest.sh` 11/11, `phone-browser-selftest.sh` 61/61, `tokens-selftest.sh` 155 checked, 0
failures. Dark and light snapshots of all five views (`scripts/snapshot.sh`), plus each target screen's
staged state:

| Target | Staged with |
|---|---|
| 1 list, dark / 6 list, light | `--jobs refresh,posters` |
| 2 grid, folder, 3 selected | `--jobs moved,notice --select 3` |
| 3 grid, nothing selected | `--tile 110 --jobs notice --select 0 --offline VAULT` |
| 4 calendar | `--day 2026-11-21` |
| 5 phone offload | `--batch 12:7 --destination /Volumes/RAAJ --jobs moved` (and `--batch 12:12`, `SNAPSHOT_RECEIPT=1`) |

Every remaining difference is either listed above or is the live catalogue's data. That covers 478
clips on three volumes, not the mockup's 462 on five; no LB-2TB or SEAGATESSD; 22 clips on 21 Nov; 16
mounted DNG sequences in the sidebar; no saved view yet; and no folder picked in the staged grid, so
its header reads "All clips".

Each row of `design/FEATURE-COVERAGE.md` is reachable from a visible control in the app. "Pixels" means
the control is in a snapshot. "Tests" means the behaviour behind it is covered by `swift test` or a
selftest. Clicks, drags and keystrokes can only be confirmed in the running app, which these checks
never launch.

| # | Control in the app | Checked by |
|---|---|---|
| N1 | Toolbar Refresh ⌘R with its busy state; dock Refresh pill with count, file and bar | pixels (s1); menu ⌘R wired |
| N2 | Destination card: "Filed by shooting day", folder preview, the rules | pixels (s5); `DateFolderTests`, `OffloadDateFoldersTests`, offload selftest |
| N3 | Sidebar identity row; browser empty state; inspector "Nothing selected" | pixels (sidebar, s3) |
| N4 | Capture card's "Captured with" plate | pixels: plain-text stand-in until the lockup PNG is added (Open) |
| 1 | Sidebar All clips / Picks with counts, selection pill | pixels |
| 2 | Sidebar Locations, count per volume | pixels |
| 3 | Amber "Not connected · readable" row; offline list row, tile, day badge; dock warning | pixels (`--offline VAULT`) |
| 4 | Folder tree with Σ subtotals, expand/collapse | pixels; `LocationTreeTests` |
| 5 | Direct attached phone row; phone screen | pixels (scripted phone); phone-browser selftest |
| 6 | List / Grid / Calendar switch | pixels |
| 7 | Drill down switch, On/Off | pixels |
| 8 | Tile-size slider (Grid) | pixels (180, 110) |
| 9 | Search field | pixels |
| 10 | Column header sort arrow | pixels |
| 11 | ⌘/⇧-click, ⌘A, Esc; "N selected" in the dock; bulk inspector | pixels (`--select 3`, `--select 0`); `SelectionStateTests`; menu ⌘A/Esc wired |
| 12 | Pager "1–16 of 478" | pixels |
| 13 | Eight add pills (Device, Lens, Frame rate, Resolution, Tag, Rating, Flag, Day) and chips | pixels (Day chip in s4; Tag dims with no tags in the catalogue) |
| 14 | Clear filters | pixels (s4) |
| 15 | Save view; sidebar Saved views | pixels (button; the list reads "none yet" in this catalogue); `CurationTests` (saved views) |
| 16 | Nine columns with real data | pixels |
| 17 | 27×36 poster per row | pixels |
| 18 | Drag grip on the selected row; drop styling on sidebar rows | pixels (grip); move selftest |
| 19 | ⋯ on every row | pixels |
| 20 | 3:4 tiles, landscape letterboxed | pixels |
| 21 | Selection ring and check, multi-select | pixels (s2) |
| 22 | Month with per-day counts and mosaics; day detail | pixels (s4) |
| 23 | 88 pt day count, once | pixels (s4) |
| 24 | Play disc and Play preview ⌘Y | pixels; menu ⌘Y wired; `PlaybackGateTests` |
| 25 | Five stars | pixels (setters not unit-tested; `ClipMoverTests` covers annotations surviving a move) |
| 26 | Six labels | pixels (as row 25) |
| 27 | Pick / Reject | pixels (as row 25) |
| 28 | Add tag…, Add a note… | pixels; `CurationTests` (tags) |
| 29 | Capture ledger | pixels |
| 30 | Mount / Unmount DNG sequence | pixels; `MountRegistryTests` |
| 31 | Reveal | pixels |
| 32 | Move to volume… ⇧⌘M | pixels; menu ⇧⌘M wired; move selftest |
| 33 | "3 clips selected", bulk Review/Capture/File | pixels (s2) |
| 34 | Breadcrumb; "12 of 21 selected" | pixels (s5) |
| 35 | Copy / Offload with "Destructive" | pixels |
| 36 | Verify with MD5 switch | pixels; offload selftest |
| 37 | In flight card with Stop; dock Offload pill with Stop | pixels (s5) |
| 38 | Receipt row with Reveal; All receipts for the phone; the three card states | pixels (s5, lastbatch, receipts); `PhoneOffloadTests` |
| 39 | Index after offload switch | pixels |
| 40 | Rotate ⌘[ ⌘] in the inspector strip | pixels; menu wired; `ImageRotationTests` |
| 41 | mcraw4vulkan ⌘E | pixels; menu wired |
| 42 | Dock Undo move | pixels (`--jobs moved`); move selftest |
| 43 | Dock Move summary | pixels (`--jobs moved`) |
| 44 | Sidebar footer Cache… ⌘, | pixels; menu ⌘, wired; `CacheStoreTests` |
| 45 | Dock totals: clips, bytes, frames | pixels |
| 46 | Dock pills: Refresh, Posters, Mount, Offload/Copy, Move | pixels (Refresh, Posters, Offload, Move) |
| 47 | Dock warning / notice | pixels (warning in s3, notice in s2) |
