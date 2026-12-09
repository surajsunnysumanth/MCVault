# MCVault 0.5.0

A new way to look through your footage, Apple Log looks you can preview without baking them in, and the
phone's own camera roll beside MotionCam — with all of it ready to send to Resolve.

## The Aperture interface

MCVault now opens as a quiet, graphite contact sheet built around the footage rather than the controls.

- **A real grid** that keeps each clip's shape, with list and calendar beside it.
- **The signal is MotionCam blue**, carried by the selected clip, the playhead and Send to Resolve, so selection and the one primary action read as one system.
- **An inspector that follows the work**: tools sit under the picture, review and organise above the
  metadata, and Send stays where it is reachable.
- **Bulk work stays on one panel** instead of opening a different window for every action.
- **Sheets, not stray windows**, for sending, mounting and the expanded player. Closing the expanded player
  stops its sound.
- **Scrubbing is smoother** once a clip has been played through, and a DNG still now confirms where it went.

## Looks, in preview only

- **Import `.cube` LUTs built for Apple Log** into MCVault's own Look Library, then choose one from the
  toolbar's look control or the expanded player.
- **The look is preview only.** Posters, thumbnails, proxies and Resolve handoffs keep the standard look, so
  a look you are auditioning is never baked into the footage.
- **A copy stays on this Mac.** Looks are not bundled with MCVault and are never sent to Resolve.
- Non-Apple-Log LUTs are refused rather than guessed at.

## The phone page

- **Both MotionCam folders** are listed as one source: DCIM/MotionCam and Documents/MotionCam.
- **Copy progress says what is happening** — percentage, speed, bytes written and time left — with a Stop
  that lets the file in flight finish and then halts the batch.
- **The stock camera is now part of the gallery.** Turn on *Stock camera (DCIM/Camera)* for a phone and its
  videos and stills appear beside MotionCam, with the same selection, previews, list and grid. They are
  marked **STOCK** and never passed off as recordings.
- **Stock camera media is Copy only.** The phone is never changed, Offload is refused, and copies follow the
  same shooting-day folders as everything else.
- **Stock camera video and stills can be sent to Resolve**, alongside RAW, MLV and DirectLog in one batch.
  A still is placed on the timeline as a still, not as a DNG frame.

## Also

- Phone previews render and play MCRAW through the raw decoder, and can be filled in from a cached preview.
- The library treats stock-camera video and stills as their own media kind, with the owning app recorded,
  and the Media filter can narrow to either.

## Installing

Download **MCVault-0.5.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across. The mounted disk image is labelled
**MCVault 0.5.0**, and its `VERSION.txt` records the build and release tag, so a copy kept on an old drive is
never a guess.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it opens normally. RAW playback needs the free `mcraw4vulkan` decoder, which Settings → Decoder engine
installs for you. DirectLog `.mov` files play without it. MLV clips do not need a decoder for cataloguing; the
bundled reader prepares them for Resolve.

Requirements: Apple silicon, macOS 14 or later.
