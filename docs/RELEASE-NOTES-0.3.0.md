# MCVault 0.3.0

Culling, from the keyboard. And the one file operation that was still missing: deleting a folder.

![MCVault's grid view, with a library of clips from one shooting day](https://raw.githubusercontent.com/surajsunnysumanth/MCVault/main/docs/screenshots/grid.png)

## What's new

- **Cull with your hands on the keyboard.** `X` rejects the clip under the cursor and moves to the next one,
  `⇧X` picks, `U` clears the flag. With a **Picks** or **Rejects** filter on, the view updates underneath you
  as you go, and both the grid and the list keep the cursor in view.
- **The keys cannot fire while you type.** They are handled by a local event monitor that stands down the
  moment a text field has focus, so naming a clip, typing a tag or searching for a day never rejects anything.
  They also stand aside for sheets, the phone page, and a batch in flight.
- **The cursor does not wrap.** Reaching the end of a shoot stops there rather than jumping back to the top,
  which is exactly the mistake a fast pass makes.
- **Move a whole folder to the Trash.** From the File menu or the folder's context menu. The sheet counts what
  goes with it — "4 clips inside it leave the library, 1.05 GB" — because this is the one file operation that
  takes more than it names. **Put Back Last Folder** restores the folder and re-indexes its contents.
- **A mounted volume's root is refused**, judged by comparing file-system identity with the parent rather than
  by looking for a `/Volumes/` prefix: a disk is a disk wherever it is mounted.

## Installing

Download **MCVault-0.3.0.dmg**, open it, and drag MCVault into your Applications folder — replacing an older
copy is all an update needs. Your library, ratings, flags and saved views carry across.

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
- Deleting a folder is offered for folders below a volume root; the volume itself is not.

## Credits

MCVault is MIT-licensed and independent. It is not affiliated with MotionCam or with
[mcraw4vulkan](https://github.com/nate808-gh/mcraw4vulkan) by **nate808-gh** (GPL-3.0), the separate decoder
it installs and calls. See `THIRD-PARTY-NOTICES.md` in the repository for the full attribution.

## Feedback

The most useful thing you can do is say how it behaves with your footage: what helped, what confused you,
and what you reached for and could not find. Please open an issue.

## Checksum

`MCVault-0.3.0.dmg` (4.2M) — SHA-256 `4e5b9f1cef573864482bb3be7cfab4e80076b82e7021184c3f04fe1db00265ca`
