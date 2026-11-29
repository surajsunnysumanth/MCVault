# Feature coverage — every capability, and the control that must carry it

The failure this file exists to prevent: a redesign that looks good and quietly drops controls the
app already has. Every row below is a real, shipped capability. Each one must be **reachable from a
visible control in the mockup** — not only from a menu, not only in a hover state, and not "implied".

Fill in the last column in `NOTES.md` when you are done. If a row ends up with no control, the design
is incomplete, whatever it looks like.

## The four that arrived after the previous mockup

| # | Capability | Today | Must appear as |
|---|---|---|---|
| N1 | **Refresh library** — re-index every mounted volume, no relaunch | Toolbar button + `⌘R`, progress in the status bar | A toolbar control, and one screen showing it in flight (`27 clips indexed` / `done/total · filename`) |
| N2 | **Date-folder ingest** — `260622_x.mcraw` → `20260622/`, existing project folder for that day reused | Default behaviour of the offload batch | The offload screen's destination must show the rule (a destination line, folder preview, or the dated folder in the sidebar) |
| N3 | **App mark** — reel-and-magnifier artwork | `brand/AppIcon.png` in the sidebar header and the empty state | Sidebar header, and the empty state, unmodified |
| N4 | **MotionCam attribution** | "Captured with MotionCam" in the inspector's Capture block | Same, using `brand/lockup-horizontal.png` unmodified on clear space |

## Browsing and selection

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 1 | All clips / Picks | Sidebar LIBRARY section, with counts | Sidebar entry, selected state visible |
| 2 | Volume list with clip counts | Sidebar LOCATIONS | Sidebar entry per volume with count |
| 3 | Disconnected volume, still legible | Sidebar row marked *not connected*; clips readable but unplayable | Sidebar row **and** one clip row in that state |
| 4 | Folder tree, rollup counts | Sidebar FOLDERS, expand/collapse | Tree with a nested node and a subtotal |
| 5 | Phones as sources | Sidebar DIRECT-ATTACHED section | Sidebar entry, plus the phone screen |
| 6 | View modes: List / Grid / Calendar | Toolbar segmented control | All three, with the active one marked |
| 7 | Drill down (descendants vs direct children) | Toolbar toggle | A toggle with on/off legible state |
| 8 | Tile size | Toolbar slider, Grid only | Slider or equivalent, Grid screens |
| 9 | Search | Toolbar field | Visible field |
| 10 | Sort by column, direction | Clicking a column header | Active-sort indicator on a column |
| 11 | Multi-select, select all, deselect | ⌘/⇧ click, `⌘A`, `Esc` | Selection count visible; bulk inspector shown |
| 12 | Paging of the working view | `1–11 of 60` | Present, not omitted |

## Filters

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 13 | Eight filters: Device, Lens, Frame rate, Resolution, Tag, Rating, Flag, Day | Filter bar | Active filters as chips **and** the way to add another |
| 14 | Clear filters | Filter bar | Visible |
| 15 | Save view / apply saved view | Save view + saved-views list | Visible, and one saved view in the list |

## The table

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 16 | Nine columns: File, Shot, Duration, fps, Resolution, ISO, Shutter, Lens, Device | Dense table | All nine, legible, with the real data |
| 17 | Poster thumbnail per row | File cell | Present |
| 18 | Drag to move onto a volume or folder | Rows are drop targets / sources | At least the affordance (a drag handle or drop-target styling on a volume) |
| 19 | Row context menu | Right-click | Not required to be open in a still, but the row must show it exists |

## Grid and calendar

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 20 | 3:4 tiles, landscape letterboxed not cropped | Grid | One letterboxed landscape tile among portraits |
| 21 | Selection ring + multi-select | Grid | Selected tile(s) |
| 22 | Month with per-day clip counts, day detail | Calendar | Counts on shooting days, one day selected with its detail |
| 23 | Largest number on the calendar | 88 px display size | Present once |

## Inspector

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 24 | Play / in-app preview | Inspector | A play affordance on the preview |
| 25 | Rating, 0–5 stars | Inspector Review | Visible, unset in the real data |
| 26 | Six colour labels | Inspector Review | Six affordances, unset |
| 27 | Pick / Reject flags, separate from stars | Inspector Review | Both, distinguishable |
| 28 | Tags and notes | Inspector Review | The *affordance* (add tag), not invented tags |
| 29 | Capture metadata ledger | Inspector Capture | The real fields |
| 30 | Mount DNG sequence | Inspector File | Visible |
| 31 | Reveal in Finder | Inspector File | Visible |
| 32 | Move to volume… | Inspector File | Visible |
| 33 | Bulk inspector | Multi-select | `N clips selected` + bulk actions |

## Offload

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 34 | Phone folder navigation + multi-select | Centre pane | Path/breadcrumb + selected count |
| 35 | Copy vs Offload | Mode control | Both, with the destructive one marked |
| 36 | MD5 verification | Toggle | Visible |
| 37 | Progress + Stop | Status/progress area | In flight, with stop |
| 38 | Receipt written per batch, revealable | Receipts | Mentioned or listed, not silently dropped |
| 39 | Index after offload | Toggle | Visible |

## Missed most often — currently only in menus

These exist as `⌘`-shortcuts or menu items today. A redesign that leaves them there is a design
regression: give each a visible home, or show the context menu that carries it.

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 40 | Rotate poster left / right | `⌘[` / `⌘]` | A visible action (inspector or row context menu) |
| 41 | Open clip in mcraw4vulkan | `⌘E` | Visible action |
| 42 | Undo last move | Menu | Visible where a move summary would be |
| 43 | Move summary sheet | After a batch | Its entry point, or the sheet itself on the offload/move screen |
| 44 | Cache management (measure / purge / relocate) | `⌘,` sheet | Visible entry point |

## Status bar

| # | Capability | Today | Must appear as |
|---|---|---|---|
| 45 | Clip count, bytes, frames | Status bar | Present with real totals |
| 46 | In-flight progress: offload, move, poster rotation, refresh | Status bar | At least refresh and one other |
| 47 | Problems / notices | Status bar | One example message |
