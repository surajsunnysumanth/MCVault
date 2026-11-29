# MCVault

A Mac app for cataloguing, reviewing and organising video shot with MotionCam.

Your phone shoots cinema-grade footage, and this is where you sort it, judge it, and get it into your
editor.

MotionCam is a phone app that records video straight from the camera sensor, before the phone applies
its own sharpening, smoothing and compression. The pictures are remarkable, but the files are large,
the names are just numbers, and an ordinary Mac video player often cannot open them at all. MCVault is
for filmmakers, content creators and curious beginners who have started shooting this way and now have
a drive full of clips they cannot easily look through. It turns that drive into a library you can
browse, rate and search, and it helps you hand the good takes to DaVinci Resolve, the free editing and
colour-grading program many MotionCam shooters use.

## Two ways to shoot, one library

MotionCam can record in two ways, and MCVault understands both.

**RAW video (`.mcraw` files)** keeps the untouched data from the sensor for every frame, much like a
digital negative for each picture. It gives you the most freedom to change colour and brightness later,
which editors call grading. The trade-offs are very large files, and a picture that needs to be
"developed", the way a negative is, before it looks normal.

**DirectLog (`.mov` files)** is developed inside the phone while you record. MotionCam saves a flat,
washed-out looking picture called "log", which holds on to far more detail in bright skies and dark
shadows than the phone's normal video, ready for you to add colour back in your editor. It is already an
ordinary movie file, so it is smaller and plays straight away. What you give up is the chance to
re-develop the image from scratch later.

Both kinds sit side by side in the same library, and MCVault labels each clip so you always know which
is which.

## What you can do

**Look through your footage**

- Browse a whole drive as a list, a grid of thumbnails, or a calendar of the days you shot.
- Get a cover picture made automatically for every clip, so a folder of numbered files becomes
  something you can actually look at.
- Play clips in the app with sound and a scrubber (the bar you drag to move through a clip).

**Judge and sort it**

- Rate clips, mark picks and rejects, and add colour labels, tags and notes.
- Search and filter by camera, lens, frame rate, resolution, tag, rating, pick or reject, shooting day,
  RAW or DirectLog, and whether a proxy exists. Save any combination as a view to come back to.
- Find duplicate recordings, even when the copies are on different drives.

**Keep it organised**

- Move clips into folders, with an optional rule that files each one under the day it was shot.
- Copy clips off an Android phone over a USB cable, filed by date as they come off.
- Unplug a drive without losing track: its clips stay in the library, marked as offline, rather than
  disappearing.
- Use `mcindex`, a command-line tool that does the same cataloguing without the app, for scripts and
  large batches.

## How it fits your edit

RAW files are heavy to edit with, so MCVault can bake a proxy, a smaller stand-in copy of a clip, in two
flavours: "ready to post", with the app's own look already applied, or "matches the raw", made so that
Resolve can switch between proxy and original without the picture jumping. Proxies can be kept next to
your footage or in MCVault's own folder. When you want to grade the original sensor data, MCVault can
present a RAW clip as a DNG sequence, a series of standard raw photo files, one per frame, which Resolve
opens directly; you can also export a single frame as a DNG still. DirectLog files are ordinary movies,
so they go into Resolve as they are.

## Getting started

You will need:

- A Mac with Apple silicon (an M-series chip), running macOS 14 or newer.
- MotionCam on an Android phone or an iPhone to shoot the footage.
- The free `mcraw4vulkan` playback engine, installed separately, to play RAW clips and make proxies
  from them. DirectLog files play without it.
- Apple's developer tools for Swift, because MCVault is currently built from its source code.

There is no ready-made installer yet, so you build the app yourself. From a copy of this repository,
run:

```sh
cd MCVault
./scripts/bundle-app.sh
```

The script builds MCVault and installs it in your Applications folder. If you would rather keep the
built app in the project's `build` folder, add `--no-install` to the second command.

## What it does not do yet

- There is no signed, ready-to-download installer; for now you build it from source.
- It runs on macOS only, not Windows or Linux.
- Copying clips straight off a phone works with Android phones only.
- DirectLog clips play as recorded, in their flat log look. There is no colour conversion yet to show
  them as a finished, normal-looking picture.
- Without the separate `mcraw4vulkan` engine, RAW clips are still catalogued and described, but they
  cannot be played.

## Feedback, licence and credits

MCVault is young, and the most useful thing you can do is tell us how it works with your footage: what
helped, what confused you, and what you reached for and could not find. Please open an issue.

Licence: _to be added._

Credits: _to be added._ MotionCam is a separate app made by its own developers; MCVault is an
independent tool for organising the footage it records.
