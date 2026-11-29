# MCVault

A Mac app for sorting, reviewing and organising video shot with MotionCam.

Your phone can shoot cinema-grade footage; MCVault is where you sort it, judge it and get it into your editor. It is for filmmakers, content creators and curious beginners using MotionCam, the phone app that records RAW video — the sensor's original image data instead of the phone's processed picture. When a drive fills up with recordings, MCVault helps you see what you have, choose what is worth keeping and prepare it for an edit.

## Two ways to shoot, one library

**RAW video (`.mcraw`)** keeps each frame as sensor data, like a digital negative for every moment of a recording. It gives you the most freedom for colour grading, the process of adjusting a picture's colour and brightness. The trade-off is larger files and a picture that needs developing before it looks normal. Keeping that original data lets you return to how the image is developed later.

**DirectLog (`.mov`)** takes another route: MotionCam develops and encodes the picture while you record, saving it as an ordinary movie file. Its log picture, a deliberately flat-looking image that preserves detail for later adjustments, keeps far more highlight and shadow detail than the phone's normal video. The files are smaller and play instantly, but you give up the ability to re-develop the original sensor data later.

Both belong in the same MCVault library. Each clip is labelled so you can tell which kind you are looking at without having to remember its file extension.

## What you can do

- **See your footage.** Browse a whole drive as a list, a grid of thumbnails or a calendar of shooting days. MCVault automatically makes a cover picture for every clip, turning a folder of numbers into something you can recognise. Play clips in the app with sound and a scrubber for moving through the recording. RAW playback uses the separate free decoder engine described below; DirectLog plays directly.
- **Make your selections.** Rate clips, mark picks and rejects, and add colour labels, tags and notes. Keep your judgement beside the recording, whether you are making a first pass or returning to a selection later.
- **Find the right clip.** Search and filter by camera, lens, frame rate, resolution, tag, rating, pick or reject, shooting day, media type and whether a proxy exists — a proxy is a smaller stand-in file for the original recording. Save a combination of filters as a view to use again.
- **Prepare smaller files.** Make proxies in two flavours: “ready to post”, with the app's own look baked into the picture, or “matches the raw”, prepared so switching between the proxy and original in DaVinci Resolve does not make the picture jump. Store them beside the footage or in the app's folder.
- **Organise your recordings.** Move clips into folders, including automatically filing each into its shooting day. Find duplicate recordings across drives. Offload clips from an Android phone over a USB cable and file them by date as they come off. If a drive is unplugged, its clips stay listed and marked offline rather than vanishing.
- **Handle batches.** Use `mcindex`, the command-line tool, to do the same cataloguing without opening the app, for scripts and large batches of footage.

## How it fits your edit

Use smaller proxy files for your edit in DaVinci Resolve, choosing the “matches the raw” flavour when you intend to switch back to the original picture. MCVault can mount a RAW clip as a DNG sequence — a set of digital-negative image files, one per frame — that Resolve reads so you can grade the original frames. You can also export a single frame as a DNG still image. Move recordings into folders, or file them by shooting day, to organise the footage you are taking into the edit.

## Getting started

You need a Mac with Apple silicon running macOS 14 or newer, plus MotionCam on an Android phone or iPhone to capture footage. Phone offload in MCVault currently supports Android.

For RAW playback and proxy creation, install the free `mcraw4vulkan` engine, the separate software that turns the recorded sensor data into pictures. DirectLog files play without it.

MCVault is source-only for now: there is no notarised installer, meaning an installer checked by Apple for distribution. From the repository folder, run these two commands:

```sh
swift build -c release
./scripts/bundle-app.sh
```

The shell script builds the app bundle and installs it into Applications. You can then open MCVault to browse and organise your footage.

## What it does not do yet

- There is no signed, notarised installer; you build the app yourself.
- It runs on macOS only, with no Windows or Linux version.
- Phone offload supports Android only.
- DirectLog plays as recorded, without colour-space conversion — the adjustment needed to display its flat picture with a normal-looking appearance.
- Without the separate decoder engine, RAW clips are catalogued and described but cannot be played.

**Licence and credits:** Licence information is to be added here. Credits include MotionCam and the free `mcraw4vulkan` decoder engine.

Feedback is welcome, especially where a first-time user needs a clearer explanation or a step feels difficult to follow.
