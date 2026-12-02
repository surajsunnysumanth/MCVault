# MCVault 0.3.3

A drive can now leave the library, so a card you have emptied stops sitting in Locations for ever.

## Removing a drive

Right-click a drive under **Locations** and choose **Remove from Library…**. The confirmation counts what
goes — clips and size — and says the one thing that matters: **nothing on the disk is touched**. Only the
library's records for those clips go, with the ratings, tags and notes attached to them.

If the drive is still attached it stays listed as one to read, so bringing it back takes a click and a
re-index. If it is unplugged, reconnecting it offers the same.

The startup disk cannot be removed, and neither can anything while a scan, a move or a phone copy is running.

## Installing

Download **MCVault-0.3.3.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised. RAW playback
needs the free `mcraw4vulkan` decoder, which Settings → Decoder engine installs for you.

Requirements: Apple silicon, macOS 14 or later.
