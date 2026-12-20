# MCVault 0.7.0

A new look for the whole app, iPhone support, Blackmagic Camera footage, and grading for log clips as well as RAW.

## A new look

- **Keys, screens and dot displays**, in dark only. Each drive and phone has its own colour, which follows its
  clips through the sidebar, the grid and the details. Right-click a location to change its colour.
- **See which clips have a second copy** and which are the only one, and filter to either.
- **Point at a key to see its name and shortcut**, and why it cannot be used when it is dark.
- **The large viewer** has a dot timecode and ruler, and zooms up to 400%. Double-click a slider to reset it.
- Settings moved to the top right.

## iPhone

- **An iPhone appears beside Android phones**, on a cable or the same Wi-Fi network. Browse, preview and copy
  MotionCam and Blackmagic Camera clips, filed by shooting day.
- **Its own photos and videos too**, if you turn on the camera roll in the phone page's options. This needs the
  cable, with the iPhone unlocked.
- **Offload** copies each file, reads it twice, and deletes it from the iPhone only when both readings match. Live
  Photos and edited photos are copied but stay on the iPhone.
- iPhone support needs free tools, installed once with `brew install libimobiledevice`.

## Reviewing on the phone

- **The phone page works like the library**: the same grid, list, filters and arrow keys, with videos or photos only.
- **Pick and reject before you copy** with `P`, `X` and `U`, then copy the picks or delete the rejects. Copied
  clips keep their marks.
- **Delete from Phone** drops bad takes without copying them first. MCVault asks first and says which files are not
  in your library. There is no undo.
- **Offload works for the phone's own camera roll**. Each file is deleted only after its copy is verified.

## Blackmagic Camera footage

- Clips shot with Blackmagic's phone app are found on a connected phone and in your folders, and listed with
  their ISO, shutter, lens, device and colour. Samsung Log and Apple Log clips can be graded and exported.

## Develop

- **Grade DirectLog clips like RAW**: ARRI LogC3 and LogC4, Panasonic V-Log, Sony S-Log3 and Apple Log get the
  same sliders, Looks, copy and paste, and movie export.
- **Auto and a grey picker** set the white balance or exposure for you, and you can adjust from there.
- **Auto for many clips at once** with `⇧⌘U`. One Undo puts them all back.

## Also

- **Send to Resolve brings your review with it**: picks and rejects as flags, labels as clip colours, tags and
  ratings as keywords, and notes as comments. Anything already set in Resolve is kept.
- **Fixed:** marking a clip out of a Picks or Rejects filter no longer skips the next clip.
- **Fixed:** MotionCam clips recorded as CineForm now get thumbnails.
- **Fixed:** the DirectLog timeline no longer runs past the last frame when the sound is longer than the picture.
- **Fixed:** Stop in the large viewer goes back to the first frame.

## Installing

Download **MCVault-0.7.0.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across. The mounted disk image is labelled
**MCVault 0.7.0**, and its `VERSION.txt` records the build and release tag.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it opens normally. RAW playback and grading RAW clips need the free `mcraw4vulkan` decoder, which Settings
installs for you. DirectLog `.mov` files play without it.

Requirements: Apple silicon, macOS 14 or later.
