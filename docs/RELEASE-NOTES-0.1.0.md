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

There is no notarised installer yet. You build the app from source:

```sh
git clone https://github.com/surajsunnysumanth/MCVault.git
cd MCVault
./scripts/bundle-app.sh
```

You will need a Mac with Apple silicon, macOS 14 or newer, Xcode or the Swift toolchain, and — for RAW
playback and proxy baking — the free [`mcraw4vulkan`](https://github.com/mirsadm/mcraw4vulkan) engine.
DirectLog files play without it.

## Known limits

- macOS only. No Windows or Linux.
- Phone offload is Android only.
- DirectLog plays as recorded, in its flat log look; there is no colour-space conversion yet.
- Without the `mcraw4vulkan` engine, RAW clips are catalogued but cannot be played.
- Unsigned and unnotarised: the app you build is ad-hoc signed for your own machine.

## Feedback

This is young software, built against a real library of several hundred clips. If something confuses you
or a step does not make sense, that is worth reporting — please open an issue.
