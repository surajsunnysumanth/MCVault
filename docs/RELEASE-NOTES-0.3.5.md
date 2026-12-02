# MCVault 0.3.5

Unmounting a DNG sequence now tells you why it didn't happen, instead of doing nothing.

## When a sequence won't unmount

A mounted MotionCam clip is a disk image, and macOS will not remove a disk that another app still has open.
Editors almost always have one: DaVinci Resolve keeps a clip's frames and audio open for as long as it is in
a media pool, even once it has left the timeline. The unmount was being refused — the answer was simply never
shown.

- **The refusal is named.** Selecting a mounted clip and pressing Unmount now says which app is holding it:
  *"1 DNG sequence stayed mounted — DaVinci Resolve still has the frames open. Quit it, then unmount again."*
  Close the app it names — or remove those clips from the pool — and the next press works.
- **It no longer freezes.** Unmounting runs in the background, and the button reads **Unmounting…** while it
  does. A single sequence used to block the window for several seconds whether or not it succeeded.

## Also fixed

- **Unmounting one sequence can no longer unmount all of them.** A path that could not resolve which clip it
  was asked about used to fall back to dropping every mount; it now does nothing and says so.
- **A successful unmount confirms itself** — *"Unmounted 1 DNG sequence."* — so an empty result and a silent
  no-op are no longer the same thing.

## Installing

Download **MCVault-0.3.5.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it opens normally. RAW playback needs the free `mcraw4vulkan` decoder, which Settings → Decoder engine
installs for you. DirectLog `.mov` files play without it.

Requirements: Apple silicon, macOS 14 or later.
