<!--
DRAFT, not released. The version number is a proposal; scripts/bundle-app.sh still says 0.8.0.
"One drive for all your clips" and live scrubbing of RAW clips need the changed mcraw4vulkan (`dng library`, `pipe --start-frame`).
The official 0.9.8 has neither. Before a release, either ship the changed decoder (GPLv3: publish its source and adjust
"Installing" below) or take out the parts marked [decoder]. Remove this comment and the marks either way.
-->
# MCVault 0.9.0

Film looks inside MCVault, scrubbing that follows your hand, and a faster way to get RAW clips into Resolve.

## Look and grade

- **Film looks.** With the [Spektrafilm](https://spektrafilm.114c.de) plug-in installed, Develop can put a clip on a film
  stock and print, with halation, grain and diffusion if you want them. The film shows in playback, on graded thumbnails
  and in exported movies. It is not carried into Resolve sends, proxies or DNG stills.
- **Standard, Look or Film for each clip.** The choice sits at the top of Develop, and each keeps its settings while you
  try another. Clips you have not touched still follow the library's look.
- **Log key in the expanded player.** Shows the flat recording without changing the clip.
- **Raw / Standard is now Bright areas: Soft / Clipped**, under Highlights, which is what it always changed.

## Playback

- **Live scrubbing.** [decoder] Drag the timeline and the picture follows, in the expanded player and in the panel on the
  right. Let go and the exact frame is there in about a quarter of a second, even far into a clip. DirectLog clips follow
  more slowly.

## DaVinci Resolve

- **MCRAW OFX.** MCVault finds the links and self-contained MOVs you make in MotionCam's own app and sends them to Resolve
  with the plug-in already in place, so nothing has to be mounted. Choose **Grade** (Color page) or **Stabilize, then
  grade** (Fusion page). Portrait clips keep their rotation. Tiles are tagged OFX LINK or OFX MOV, and a filter finds them.
- **One drive for all your clips.** [decoder] Mounting or sending DNG frames now uses a single drive instead of one for
  each clip, and is much quicker for large batches. Existing Resolve projects find their clips where they were.
- **Mount by project.** The Mounted window can mount or unmount everything a Resolve project or timeline needs, and clear
  what was left behind by a mount that died.
- **Sends show their progress.** Each step appears as it happens, then what arrived. A long send is no longer cut off
  while it is still working.

## Settings

- Three pages: General, App and plug-ins, and Storage.
- You choose how RAW clips usually open in Resolve. The Send window starts on that, and changing it there affects only
  that send.

## Good to know

- Halation, grain and diffusion are heavy. MCVault switches the player to half size when one is on; exports are always
  full size, and slower.
- The plug-ins are made by others and installed separately. Settings shows which are present and where to get them.
- An export stops and says why if its look or film plug-in is missing, rather than leaving the look out.

## Installing

Download **MCVault-0.9.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags, grades and saved views carry across. The mounted disk image is labelled
**MCVault 0.9.0**, and its `VERSION.txt` records the build and release tag.

MCVault is signed locally but not notarised, so macOS warns you the first time you open it. Close that message, then:

- **On macOS 15 or later**, go to System Settings → Privacy & Security, scroll down and choose **Open Anyway**.
- **On macOS 14**, right-click the app and choose **Open**.

After that it opens normally. RAW playback and grading RAW clips need the free `mcraw4vulkan` decoder, which Settings
installs for you. DirectLog `.mov` files play without it. Send to Resolve needs DaVinci Resolve Studio. Phones need
`adb` for Android (`brew install android-platform-tools`) or `libimobiledevice` for iPhone.

Requirements: Apple silicon, macOS 14 or later.
