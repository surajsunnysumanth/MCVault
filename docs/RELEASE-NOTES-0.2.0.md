# MCVault 0.2.0

Culling, and the file-level editing a real shoot needs: delete, put back, rename a folder, and — when the
space is the point — delete for good.

![MCVault's grid view, with a library of clips from one shooting day](https://raw.githubusercontent.com/surajsunnysumanth/MCVault/main/docs/screenshots/grid.png)

## What's new

- **DirectLog clips can be shown developed.** A switch turns ARRI Log C3 (AWG3) and Panasonic V-Log
  (V-Gamut) into a normal-looking Rec.709 picture, in the player and the inspector. It is the same transform
  as the matching Resolve CST, done as maths — no tone mapping, no creative look beyond it, so what you see
  is what Resolve will show. This also fixes HEVC recordings that silently skipped the transform because the
  stream's container gamut outranked the file name.
- **DirectLog previews now play through the frame pipeline**, which is why CineForm and APV clips show a
  picture instead of a black rectangle.
- **Rename a folder and the library follows.** The clips inside keep their ratings, colour labels, tags,
  notes and cover pictures, and a file keeps its extension when the new name has none — a recording renamed
  to `courtyard take 1` does not stop being a movie.
- **Cull a shoot.** Pick, reject and clear from the thumbnail's context menu, then **Move N Rejected to
  Trash…** acts on the view you are looking at, with the count in the menu and no select-all step. The
  confirmation sheet names the view and the filters and says, in as many words, that the clips the filter
  hides are not touched.
- **Delete, then change your mind.** Deletion goes to the Trash, never `unlink`, and **Put Back Last
  Deletion** restores the batch with its ratings, labels and tags.
- **Permanent deletion, for when the space is the point.** *Delete Selection Permanently…* and *Permanently
  Delete Last Trashed Batch…*. Both require typing `DELETE`, recheck that each file is the one you confirmed
  before removing it, and only ever touch the files you picked — never the Mac's Trash, never anything a
  filter is hiding. The batch that can be purged is the last one trashed in this session, and the sheet says
  so. On the command line: `mcindex delete <id>… --permanent --confirm DELETE`.
- **The phone page** caches a cover picture for every clip alongside the preview cache, switches the preview
  when you click another thumbnail (no closing the first), and puts the preview in the inspector column
  where the rest of a clip's description lives.

## Installing

Download **MCVault-0.2.0.dmg**, open it, and drag MCVault into your Applications folder — replacing an older
copy is all an update needs. Your library, ratings and saved views are untouched by an update.

The first launch needs **right-click → Open** (or System Settings → Privacy & Security → *Open Anyway*):
MCVault is signed locally but not notarised, and notarisation needs a paid Apple developer account. After
that first open it launches normally.

RAW clips need the free `mcraw4vulkan` decoder, which MCVault installs itself — Settings → Decoder engine,
no administrator password. DirectLog files play without it.

## Known limits

- macOS only, Apple silicon. No Windows or Linux.
- Phone offload is Android only.
- The DirectLog transform is a technical conversion, not a grade: no tone mapping, and no look beyond Rec.709.
- Without the `mcraw4vulkan` engine, RAW clips are catalogued and described but cannot be played.
- Not notarised: the first launch needs right-click → Open. Permanently deleted files cannot be recovered.
- Deleting a whole folder from the sidebar is not offered yet; delete the clips in it.

## Credits

MCVault is MIT-licensed and independent. It is not affiliated with MotionCam or with
[mcraw4vulkan](https://github.com/nate808-gh/mcraw4vulkan) by **nate808-gh** (GPL-3.0), the separate decoder
it installs and calls. See `THIRD-PARTY-NOTICES.md` in the repository for the full attribution.

## Feedback

The most useful thing you can do is say how it behaves with your footage: what helped, what confused you,
and what you reached for and could not find. Please open an issue.

## Checksum

`MCVault-0.2.0.dmg` (4.1M) — SHA-256 `b423481c9f2bc9ee931c0429901b8ce3882696da39845370d31698d76387198c`
