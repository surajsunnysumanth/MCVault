# MCVault 0.3.5

Opening a drive that isn't in your library now tells you what MCVault knows about it — and reads the disk only
when you ask.

## A drive you haven't added yet

Selecting a drive under Locations used to start reading the whole card straight away, with no way to say no.
It now opens a page:

- **This disk hasn't been scanned yet** — with a Refresh button that reads it for MotionCam clips and adds
  what it finds.
- **No footage was found on this disk** — so a scan that came back empty looks different from one that never
  ran. Refresh stays available, for footage copied onto it since.
- **MCVault could not read this disk** — when the drive answers with something unreadable. The reason is
  shown, and a disk that fails to read is never remembered as an empty one.

Reading a disk moves nothing and changes no file. If nothing is found, nothing is added to the library.

## Also in this release

- **A drive being read shows it in the sidebar**: a spinner in place of its icon, with its progress
  underneath.
- **A drive that was read and held nothing stays marked as empty** between launches, so it is not mistaken
  for one that has never been tried.

## Installing

Download **MCVault-0.3.5.dmg**, open it, and drag MCVault into Applications. Replacing an older copy is all an
update needs: your library, ratings, flags and saved views carry across.

The first launch needs **right-click → Open** — MCVault is signed locally but not notarised — and after that
it opens normally. RAW playback needs the free `mcraw4vulkan` decoder, which Settings → Decoder engine
installs for you. DirectLog `.mov` files play without it.

Requirements: Apple silicon, macOS 14 or later.
