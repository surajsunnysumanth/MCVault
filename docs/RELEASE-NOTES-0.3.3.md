# MCVault 0.3.3

A drive can now leave the library, so an emptied card stops sitting in Locations for ever.

## What it does

Right-click a drive under **Locations** and choose **Remove from Library…**. The sheet counts what goes —
clips, size — and says the one thing that matters: **nothing on the disk is touched**. Only the catalogue's
rows go, with the ratings, tags and notes attached to them.

If the drive is still attached, it stays visible under Locations as a drive to scan, so bringing it back is
one click and a re-index. If it is unplugged, connecting it again offers the same thing. The boot volume
cannot be removed, and a removal is refused while a scan, a move or an offload is running.

## Why it was needed

After moving footage off a card, the card kept its row in Locations with whatever clips the catalogue still
held for it — and there was no command to take it out. The library grew a list of disks nobody owned any more.

## Checked

- A drive with 38 clips and 35.21 GB: 620 rows → 582, the drive gone from Locations, the other two volumes
  untouched, every file on the disk still where it was.
- A second pass over a drive that is no longer in the catalogue removes nothing.
- 250 tests pass, 2 skipped — including a new one for "a volume removal takes only that volume's rows".

## Installing

Download **MCVault-0.3.3.dmg**, open it, drag MCVault into Applications. Replacing an older copy is all an
update needs; your library, ratings, flags and saved views carry across.

First launch needs **right-click → Open** (signed locally, not notarised). RAW playback needs the
`mcraw4vulkan` decoder, which Settings → Decoder engine installs for you.
