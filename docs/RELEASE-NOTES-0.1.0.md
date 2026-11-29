# MCVault 0.1.0

The first release of MCVault: a Mac app for cataloguing, reviewing and organising video shot with
[MotionCam](https://www.motioncamapp.com/).

Your phone shoots cinema-grade footage; MCVault is where you sort it, judge it and hand it to your editor.

![MCVault's grid view, with a library of clips from one shooting day](https://raw.githubusercontent.com/surajsunnysumanth/MCVault/main/docs/screenshots/grid.png)

## What it does

- **One library for both capture modes.** RAW video (`.mcraw`) and DirectLog (`.mov`) side by side, each
  clip labelled with what it is, plus a Media filter to separate them.
- **Look through your footage.** List, grid and calendar views, a cover picture generated for every clip,
  and playback with sound and a scrubber.
- **Judge it.** Ratings, picks and rejects, colour labels, tags and notes, and search with filters for
  camera, lens, frame rate, resolution, tag, rating, flag, shooting day, media type and proxies. Save any
  combination as a view.
- **Get it into Resolve.** Proxies in two flavours — "ready to post" with the app's look baked in, or
  "matches the raw" so proxy and original can be toggled without the picture jumping — in ProRes 422,
  422 LT or 422 Proxy. RAW clips can be presented to Resolve as DNG sequences, and a single frame can be
  exported as a DNG still.
- **Keep it organised.** Moves that file a clip into its shooting-day folder automatically, duplicate
  detection across drives, Android phone offload over USB, and offline handling that keeps unplugged disks'
  clips listed rather than losing them.
- **`mcindex`**, a command-line tool over the same catalogue, for scripts and large batches.

- **The decoder installs itself.** RAW playback needs the free `mcraw4vulkan` engine; MCVault downloads it
  from the engine's own releases, checks it against the published SHA-256 sums, and unpacks it into its own
  folder — no administrator password, and Settings → Decoder engine tells you when a newer one exists.

## Installing

Download **MCVault-0.1.0.dmg**, open it, and drag MCVault into your Applications folder.

The first launch needs **right-click → Open** (or System Settings → Privacy & Security → *Open Anyway*):
MCVault is signed locally but not notarised, and that needs a paid Apple developer account. After that
first open it launches normally.

RAW clips need the free `mcraw4vulkan` decoder, which MCVault installs itself — Settings → Decoder engine,
no administrator password. DirectLog files play without it.

The full source is in this repository for anyone who would rather read it or build it themselves.

## Known limits

- macOS only. No Windows or Linux.
- Phone offload is Android only.
- DirectLog plays as recorded, in its flat log look; there is no colour-space conversion yet.
- Without the `mcraw4vulkan` engine, RAW clips are catalogued but cannot be played.
- Not notarised: the first launch needs right-click → Open.

## Credits

MCVault is MIT-licensed and independent. It is not affiliated with MotionCam or with
[mcraw4vulkan](https://github.com/nate808-gh/mcraw4vulkan) by **nate808-gh** (GPL-3.0), the separate decoder it
installs and calls. See `THIRD-PARTY-NOTICES.md` in the repository for the full attribution.

## Feedback

This is young software, built against a real library of several hundred clips. If something confuses you
or a step does not make sense, that is worth reporting — please open an issue.

## Checksum

`MCVault-0.1.0.dmg` (3.9M) — SHA-256 `fdcf4f8ec5063037a5cbdf78e85c387966be2723c552eb0c2fbb2be4a83d80a1`
