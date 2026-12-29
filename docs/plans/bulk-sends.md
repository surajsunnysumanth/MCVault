# Sending many clips without slowing the Mac down

29 December 2026. A send of 194 MCRAW clips to Resolve took the whole Mac with it: a load average of 110–180,
73% of the CPU in the kernel, and the clips arriving in Resolve at roughly ten a minute. Bulk work is what
MCVault is for, so this has to scale.

## What was measured

During that send (the owner's own app, observed only, nothing touched):

- 194 `mcraw4vulkan dng` servers, one per clip, all children of MCVault, plus 194 macFUSE extensions.
- The servers used about 5.9 cores together; the macFUSE extensions about 0.05. The drive was reading only
  10–15 MB/s, so the disk was not the limit.
- A 3-second sample of one idle server: its main thread waits for its own unmount by calling
  `MacFuseSession::is_mounted` → `mount_identity` → `getmntinfo_r_np` → `getfsstat` in a loop, with a short
  sleep between calls. About 70% of that thread's samples are inside `getfsstat`. The other threads (the FUSE
  loop, the DNG cache, the Ctrl-C handler) are asleep.

`getfsstat` copies out every mounted filesystem. With N servers, each polls a list that grows with N, so the
total kernel work grows with N²: unnoticeable at 10 clips, crippling at 200. This is an engine bug. MCVault
cannot fix it from outside, and the engine serves exactly one file per mount (`mcraw4vulkan dng FILE.mcraw`;
see the update at the end: a shared root is possible), so the DNG route always means one server per clip.

## Options

### 1. Report it to the engine (small, outward-facing)

An issue for nate808-gh/mcraw4vulkan with the stack above. Fixes on their side: wait on the FUSE session
ending instead of polling, or check the one mount point (`statfs` on it, or a kqueue `VQ_UNMOUNT` event)
instead of listing every mount, or poll far less often. Any of these makes 200 mounts cost about what 1 does.
Needs the owner's go-ahead before anything is posted.

### 2. Guard the DNG route in MCVault (small, ours)

Until the engine is fixed:

- Tell the user before a large DNG send (say over 40 clips) that it will slow the Mac while Resolve has the
  project open, and offer the alternatives below.
- Unmount a send's clips when the user is done with it (an "Unmount send" action, and on quit), so the cost
  does not linger. Resolve needs the mounts for as long as it plays those clips, so they cannot simply be
  dropped after import.
- Optionally mount in batches as Resolve imports. That spreads the start-up cost but not the steady cost,
  so it is worth less than it looks.

### 3. A new route: MCRAW Link + the MCRAW OFX plug-in (larger, removes mounts entirely)

`~/Downloads/Archives/MCRAW-OFX-0.61.00-macos-arm64` (MCRAW OFX 0.61.00, Apple silicon; it describes itself as
an independent integration, and its decoder is the MotionCam decoder under Apache 2.0) does it differently:

- For each `VIDEO.mcraw` it writes a small `VIDEO_MCRAW_LINK.mov` beside it: ordinary video for timing and
  playback (an info card, or a low/medium/high proxy), optional audio, and a private top-level `uuid` box
  (`MCRAW-LINK-META1`, magic `MCRAWL01`, version 1, then JSON with `rawPath`, `rawFileName`,
  `rawFileSizeBytes`, `frameCount`, `fps`, `width`, `height`, `cfa`, black and white levels, and a
  `clipId` of `mcl1:` + a hash of the size and samples from the start and end). The format is documented in
  `docs/MCRAW_LINK_CARRIER.md` in that package.
- An OFX plug-in (`/Library/OFX/Plugins/MCRAWLoader.ofx.bundle`) is added to the clip in Resolve. It reads the
  link box, binds to the `.mcraw`, and decodes the RAW on Resolve's GPU: exposure, white balance, highlight
  recovery, DCP profiles, AgX or Rec.709 output. Exports always decode at full resolution.

What this would mean for MCVault:

- No FUSE, no servers, no DNG files: a send is N small MOVs that Resolve imports as normal media. MCVault
  already makes proxies and knows every field the box needs (frame count, rate, size, CFA, levels), so it can
  write link MOVs itself from the documented format, with no part of MCRAW OFX bundled or run by MCVault.
- The plug-in must be on the clip. Resolve's scripting API has no call to add an OFX effect to a clip, but
  `Graph.ApplyGradeFromDRX` applies a saved still. A still holding one node with MCRAW OFX on it, applied to
  each clip by `mcvault_send.py`, should do it. To verify in a scratch project: that the still keeps the
  plug-in and that each clip's plug-in binds to its own link box, not the one the still was made from.
- The user installs the plug-in themselves (it needs an administrator password, and the build is signed but
  not notarised). MCVault can detect it in `/Library/OFX/Plugins` and offer this route only when it is there.
- Colour: the plug-in does the RAW development, so MCVault's own grade would not carry over the way it does
  with DNGs. Whether to map exposure and white balance onto the plug-in's parameters is a later question.

## Recommendation

Do 1 and 2 now: they are small, and 2 protects users whatever happens upstream. Prototype 3 next as a second
send route ("Link + OFX") beside DNG: write a link MOV for one demo clip, check that MCRAW OFX accepts it, then
test the DRX step in a scratch Resolve project. If both hold, make it the default for large sends once the
plug-in is installed.

## Update, evening of 29 December: one mount for every clip

A 42-clip send on top of 194 live mounts ran the Mac out of memory (64 GB plus about 28 GB of swap). A clip's
decoder and GPU device are created on its first read and kept until it is unmounted, so memory grows with every
clip Resolve has ever touched.

The engine still has shared-root code (`shared_root.rs`), used only by its Windows adapter. Branch
`proto/library-root` of the fork adds `LibraryRoot`: one mount, one folder per clip with the same names as today,
clips opened on first use, and the least recently used closed beyond a limit.

Measured on 102 demo clips through the filesystem layer, no mount, CPU decoder, no lens correction, files warm:

| | At most 8 open | All kept open |
|---|---|---|
| List all clips | 6 ms, 7 MB | 3 ms, 7 MB |
| List and size all 14,434 files | 1.1 s, 78 MB | 1.1 s, 206 MB |
| Read one frame of each | 2.9 s, 459 MB | 2.1 s, 3,721 MB |
| Reopen a closed clip and read a frame | 13 ms | - |

The first cold pass over the drive took 30 s. A reopened clip returned the same bytes, and so did a single-clip
filesystem. The macOS adapter handles one request at a time per mount.

Then as a real mount (same 102 clips, at most 8 open, CPU decoder, 55 s): one entry in the mount table; 14,434
files listed in 2.0 s; a frame of each clip read in 4.6 s, median 42 ms, peak 443 MB; one clip read in order at
46 frames/s, 843 MB; four clips at once 49 frames/s in total, 1,443 MB. It unmounted by itself, removed its
folder, and the Mac never swapped. Four clips sharing 49 frames/s is about 12 each, short of real time. Not
tested: the GPU decoder, lens correction, Resolve.

Built the same evening: `dng library --list FILE --mountpoint FOLDER` in the engine (branch `proto/library-root`,
uncommitted) and `LibraryMount.swift` in MCVault, used when the engine's bundle carries the
`mcvault-library-mount` marker. `MCVAULT_TEST_NAME` and `MCVAULT_BUNDLED_ENGINE` make `bundle-app.sh` build a test
app with that engine inside.

Checked on a real mount through MCVault's code: 10 clips in 0.8 s, 92 more added live in 0.5 s, one removed and
brought back, refused while a file was open with all 102 kept, then unmounted in 0.4 s with the folder removed.
On the GPU with lens correction, 14 clips, at most 8 open: a frame from a closed clip 100-150 ms, from an open one
45-70 ms; one clip in order 38 frames/s; four at once 35 frames/s in total; 2.7 GB after a frame of each, 4.4 GB
at most. Not tested: Resolve. Requests are served one at a time, so stacked clips and multicam are the weak point.

The first real session with Resolve reached 17 GB with 159 clips on the drive: Resolve keeps the WAV of every clip in
a project open, and clips with an open file were never closed. The engine no longer makes that exception. With a sound
file held open on all of 40 demo clips, 8 stayed open and memory stayed at 435 MB (CPU decoder). To confirm in Resolve.

The OFX route: MCRAW OFX 0.61 is now installed here. Resolve 21.1 scripting still cannot add an OFX to a clip;
`TimelineItem.CopyGrades` or `Graph.ApplyGradeFromDRX` might spread one that was added by hand. Whether each copy
then reads its own clip's RAW is the open question. The official app's links on this Mac are 11-118 MB each.

The plug-in keeps the RAW path in a saved parameter (`mcrawPath`), so a copied grade could carry the first clip's path
to every other clip. That has to be tested before anything is built on it. Its Accessibility helper lowers playback
quality while playing; without it, playback always renders at full quality.
