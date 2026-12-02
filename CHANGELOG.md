# Changelog

## 0.3.4 — 2 December 2026

- **A scanning drive shows it in the sidebar.** The row in Locations carries a spinner in place of its icon
  and "Scanning · 42%" as its subtitle, instead of the only sign being the progress line at the bottom.
- **A drive scanned and found empty is remembered as empty** ("No clips on this drive", persisted across
  launches) rather than falling back to "Not in the library · click to scan", which read as "never tried" and
  invited the same click repeatedly. Clicking still rescans, since footage may since have been copied onto it.

## 0.3.3 — 2 December 2026

- **A drive can be removed from the library** (right-click under Locations → Remove from Library…). The sheet
  counts the clips and bytes that leave, and states that nothing on the disk is touched; only the catalogue's
  rows go. A drive that is still attached stays listed as one to scan, so re-adding it is a click. The boot
  volume is refused, and so is a removal during a scan, a move or an offload.
- `Catalog.forget(volume:)` removes exactly one drive's rows, dependants and posters, and reports how many
  clips left. Tested for the "only that volume" and idempotent cases.

## 0.3.2 — 30 November 2026

- **A newly attached drive can be added without an empty library.** File ▸ Catalogue a Drive or Folder… (⌘O)
  and a + on the Locations header both open the folder picker; until now it was reachable only from the empty
  state, so a disk plugged in after the first run had no way into the catalogue at all.
- **Drives attached but not catalogued are listed in the sidebar** with "Not in the library · click to scan",
  one click to index that drive by name. Stale `/Volumes` directories are excluded by asking whether the path
  is a mounted volume rather than by name.

## 0.3.1 — 30 November 2026

- A renamed location now reads the same everywhere: the browser's breadcrumb and the empty inspector's
  "Where the clips live" rows pass the volume name through `displayVolume`, so an alias set on a drive holds
  in the header and the chart as well as the sidebar.
- Screenshots regenerated from a demo library — one shooting day, three disks and a phone in the sidebar —
  with the snapshot harness gaining `--volume`, `--folder` and a phone fixture so a picture can be taken from
  where a person would have clicked.

## 0.3.0 — 30 November 2026

- Culling from the keyboard: `X` rejects the clip under the cursor and advances, `⇧X` picks, `U` clears the
  flag. Bare letters are handled by a local monitor that stands down while a text field has focus, so typing
  in the search box or a tag cannot reject anything. The cursor stops at the last row rather than wrapping,
  both browsers scroll it into view, and a flag filter is re-applied before the cursor moves on.
- Move a folder to the Trash, from the File menu or the folder's context menu, with a sheet that counts the
  clips and bytes inside it. Put Back Last Folder restores it and re-indexes its contents. A mounted volume's
  root is refused, judged by file-system identity rather than by a `/Volumes/` prefix.
- `Culling.nextIndex` and the key table live in the core with tests: advance, clamp, and the empty-view case.
- 249 tests.

## 0.2.0 — 29 November 2026

- DirectLog clips can be shown developed: ARRI Log C3 (AWG3) and Panasonic V-Log (V-Gamut) are converted to
  Rec.709, toggled in the player and the inspector. A straight technical conversion — no tone mapping and no
  creative look beyond it. Fixes HEVC clips that silently skipped it because the stream's container gamut
  outranked the file name.
- DirectLog previews play through the frame pipeline, so CineForm and APV clips show a picture instead of black.
- Rename a folder and the library follows: the clips inside keep their ratings, labels, tags, notes and cover
  pictures. A file keeps its extension when the new name has none, so it does not stop being a movie.
- Delete to the Trash, with **Put Back Last Deletion**. Culling from the thumbnail — pick, reject, clear — plus
  **Move N Rejected to Trash…** acting on the view you are looking at, with the confirmation sheet naming the
  view and the filters and saying that hidden clips are not touched.
- Permanent deletion, for when the space is the point: **Delete Selection Permanently…** and **Permanently
  Delete Last Trashed Batch…**. It asks you to type DELETE, rechecks that every file is the one you confirmed,
  only ever removes the files you picked (never the Mac's Trash), and says plainly that it cannot be undone.
  On the command line: `mcindex delete <id>… --permanent --confirm DELETE`.
- Phone browser: cover pictures are cached alongside the preview cache, clicking another thumbnail switches the
  preview without closing the first, and the preview lives in the inspector column.
- 243 tests.

## 0.1.0 — first release

A Mac app for cataloguing, reviewing and organising video shot with MotionCam.

- The decoder engine installs and updates from inside the app (Settings → Decoder engine): downloaded from
  the engine's own releases, checked against its published SHA-256 sums, unpacked into MCVault's folder with
  no administrator password.
- One library for both capture modes: RAW video (`.mcraw`) and DirectLog (`.mov`), each labelled with what
  it is, and a Media filter to separate them.
- List, grid and calendar views; a cover picture generated for every clip; playback with sound and a
  scrubber — RAW through the `mcraw4vulkan` engine, DirectLog through AVFoundation.
- Ratings, picks and rejects, colour labels, tags and notes; search and structured filters by camera, lens,
  frame rate, resolution, tag, rating, flag, shooting day, media type and proxies; saved views.
- Proxies in two flavours — "ready to post" with the app's look baked in, or "matches the raw" for
  proxy/original toggling in DaVinci Resolve — at ProRes 422, 422 LT or 422 Proxy, inheriting the clip's
  rotation and colour tags, published into a Resolve folder.
- RAW clips mountable as DNG sequences for Resolve, and single-frame DNG export.
- Moves that file each clip into its shooting-day folder (six- and eight-digit filename stamps), duplicate
  detection across drives, and graceful offline handling when a disk is unplugged.
- Android phone offload over USB, filed by date.
- `mcindex`, a headless CLI over the same catalogue: scan, stats, list, frames, duplicates, proxies,
  mounts, previews and measurements.
- A decoder that says why a container cannot be read instead of failing silently.
