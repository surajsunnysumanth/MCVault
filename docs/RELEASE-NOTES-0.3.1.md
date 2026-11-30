# MCVault 0.3.1

A small one: one fix, and new pictures of what the app looks like.

![MCVault's grid view, showing one shooting day with the inspector open beside it](https://raw.githubusercontent.com/surajsunnysumanth/MCVault/main/docs/screenshots/grid.png)

## What changed

- **A renamed location now reads the same everywhere.** If you name a drive in the app, the browser's
  breadcrumb and the inspector's "Where the clips live" rows use that name too, instead of falling back to the
  raw volume name in two places.
- **New screenshots**, from a demo library: one shooting day, three disks and a phone in the sidebar, so you
  can see the shape of the window before you download anything. Nothing of anyone's footage is in them.

Culling from the keyboard (`X` reject, `⇧X` pick, `U` clear) and folder deletion arrived in 0.3.0; see
[that release](https://github.com/surajsunnysumanth/MCVault/releases/tag/v0.3.0) for the detail.

## Installing

Download **MCVault-0.3.1.dmg**, open it, drag MCVault into Applications — replacing an older copy is all an
update needs, and your library, ratings, flags and saved views carry across.

The first launch needs **right-click → Open** (or System Settings → Privacy & Security → *Open Anyway*):
MCVault is signed locally but not notarised. After that first open it launches normally.

RAW clips need the free `mcraw4vulkan` decoder, which MCVault installs itself — Settings → Decoder engine.
DirectLog files play without it.

## Checksum

`MCVault-0.3.1.dmg` — SHA-256 `47df7c0e322e7b35b8b82c188ffede4f03cd7b05419030149929e43cc4526564`
