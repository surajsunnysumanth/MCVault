# MCVault 0.3.4

Two things the sidebar was not telling you: that a drive was scanning, and that a drive had already been
scanned and found empty.

## Scanning, where you clicked

The only sign a scan was running was the progress line at the bottom of the window. Now the drive's own row
in Locations carries it: a spinner where the icon was, and "Scanning · 42%" underneath, updating as the scan
goes. The bottom bar stays as it was.

## A drive that was scanned and holds nothing

It used to fall straight back to "Not in the library · click to scan", which looks exactly like a drive
nobody had tried — so the same click could be made over and over. It now reads **"No clips on this drive"**
and is remembered as empty across launches. Clicking it still rescans, because footage may have been copied
onto it since; the difference is that the row says what happened last time.

## Checked

Both states were rendered offscreen from the snapshot harness (`SNAPSHOT_SCANNING`, `SNAPSHOT_EMPTY`) and the
sidebar read back: "Scanning · 42%" with a spinner on STORAGE, "No clips on this drive" on WINDOWS beside two
rows still offering a scan. 250 tests pass, 2 skipped.

## Installing

Download **MCVault-0.3.4.dmg**, open it, drag MCVault into Applications. Replacing an older copy is all an
update needs; your library, ratings, flags and saved views carry across.

First launch needs **right-click → Open** (signed locally, not notarised). RAW playback needs the
`mcraw4vulkan` decoder, which Settings → Decoder engine installs for you.
