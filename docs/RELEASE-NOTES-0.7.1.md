# MCVault 0.7.1

A small update: a new icon, clearer Pick and Reject keys, and a fix for Send to Resolve.

- **A new app icon**, redrawn to match the look that arrived in 0.7.0.
- **The Pick and Reject keys now say Pick and Reject.** Before, Reject showed a cross next to its shortcut, X, which
  read as two crosses. The shortcuts are still `P` and `X`, and show when you point at a key.
- **Fixed:** Send to Resolve no longer warns that frame rates differ when every clip is the same rate.

New here? The [0.7.0 notes](https://github.com/surajsunnysumanth/MCVault/releases/tag/v0.7.0) cover the new look,
iPhone support, Blackmagic Camera footage and grading for log clips.

## Installing

Download **MCVault-0.7.1.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across. The mounted disk image is labelled
**MCVault 0.7.1**, and its `VERSION.txt` records the build and release tag.

MCVault is signed locally but not notarised, so macOS warns you the first time you open it. Close that message, then:

- **On macOS 15 or later**, go to System Settings → Privacy & Security, scroll down and choose **Open Anyway**.
- **On macOS 14**, right-click the app and choose **Open**.

After that it opens normally. RAW playback and grading RAW clips need the free `mcraw4vulkan` decoder, which Settings
installs for you. DirectLog `.mov` files play without it. Send to Resolve needs DaVinci Resolve Studio.

Requirements: Apple silicon, macOS 14 or later.
