# MCVault 0.3.2

A drive you plug in after the first run can now be added to the library.

## What was wrong

MCVault lists drives it has already catalogued. Refresh (⌘R) re-walks the volumes the catalogue knows, and it
did not look for new ones — so a disk full of footage plugged in after the library was set up stayed invisible.
Worse, 0.3.1 had no command to add one: "Choose a Folder…" existed only in the empty state, so anyone with a
library already built had no way in at all. That was a dead end, not a misunderstanding.

## What changed

- **File ▸ Catalogue a Drive or Folder… (⌘O)** opens the folder picker at any time.
- **A + beside the Locations header** opens the same picker, where you would look for it.
- **Attached drives that hold nothing in the library appear in the sidebar**, under Locations, marked
  *Not in the library · click to scan*. One click indexes that drive by name; it joins Locations with its clip
  count and leaves the list on its own when the scan finishes.
- **Stale entries in `/Volumes` are ignored.** A leftover mount point from an ejected disk is a plain folder,
  and the app now asks whether the path is a mounted volume instead of trusting its name.

## Checked against a real card

492 clips indexed — 306 RAW, 186 DirectLog — from 306 `.mcraw` and 194 readable `.mov` on the disk, with the
AppleDouble `._` files skipped. A stale `/Volumes` directory on the same machine was correctly ignored.

## Installing

Download **MCVault-0.3.2.dmg**, open it, drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it launches normally. RAW playback needs the free `mcraw4vulkan` decoder, which MCVault installs itself from
Settings → Decoder engine. DirectLog files play without it.
