# MCVault 0.4.0

Magic Lantern MLV recordings now sit in the same library as MotionCam footage, and Send to Resolve handles
every format MCVault catalogues.

## MLV in the library

MCVault catalogs `.mlv` recordings alongside RAW and DirectLog clips. They get the same browser, search,
rating, tags and saved views, and the grid labels them **MLV** so the format is never a guess.

- **Mount as a DNG sequence.** An MLV clip can be presented to Resolve as standard DNG frames, from the
  inspector or the context menu. The mount lives under one stable folder, so Resolve can keep a favourite
  pointing at it between sessions.
- **MCVault develops its own DNGs.** It does not borrow another app's mount, because those developments are
  visibly warmer. The neutral development is what Resolve receives.
- **Anamorphic frames are desqueezed** using the sampling recorded in the clip, both in the poster and in the
  Resolve handoff.
- **There is no in-app MLV player.** MLV is prepared for Resolve rather than played in MCVault; pressing Play
  says so, instead of failing silently.

## One send for every format

**Send to Resolve** now works for every clip kind, not only MLV.

- RAW and MLV go across as DNG sequences; DirectLog goes across as the `.mov` it already is.
- Send into the project Resolve already has open, or create a new one. MCVault never launches Resolve or
  switches the project you are working in.
- Rotation and anamorphic desqueeze are applied per clip, including mixed selections.
- Camera audio is linked to its picture and trimmed to the same length, so it stays in sync.

## Dates, posters and filing

- **MLV clips have a date**, taken from the file, so they join the date sorts and the calendar instead of
  falling to the bottom with no date.
- **MLV posters are desqueezed**, so an anamorphic frame is a normal picture rather than a narrow strip.
- **Moving or copying an MLV files it under its shooting day**, like the other formats, rather than leaving it
  loose beside the dated folders.
- A stale MLV mount can no longer feed an old waveform to a new send.

## Copy, and a library that matches the disk

- **Copy sits beside Move.** Make a verified duplicate and leave the original where it is; ratings, labels,
  tags, notes and rotation travel with it. Undo removes the copy while it is still untouched.
- **Clips deleted in Finder stop being counted.** The library reconciles with the disk when it opens, says
  how many clips are gone, and can forget them without touching the files.
- **A clip the decoder reads short is labelled** with a warning triangle and a Decode row in the inspector,
  rather than being mistaken for an offline disk.
- **A refused unmount is a sheet**, naming the app that is holding the frames instead of hiding the reason
  behind a volume warning.

## Fixed

- MCRAW clips sent to Resolve could arrive upside down. Rotation now matches Resolve's direction.
- Linked MLV audio could sit at the start of the timeline instead of under its picture; it now starts with
  the clip.

## Installing

Download **MCVault-0.4.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it opens normally. RAW playback needs the free `mcraw4vulkan` decoder, which Settings → Decoder engine
installs for you. DirectLog `.mov` files play without it. MLV clips do not need a decoder for cataloguing; the
bundled reader prepares them for Resolve.

Requirements: Apple silicon, macOS 14 or later.
