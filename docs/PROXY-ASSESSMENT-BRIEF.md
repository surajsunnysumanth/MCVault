# Assessment brief — proxy workflow for MCVault (read, critique, do not change code)

You are assessing a proposed design, not implementing it. Do not edit any file. Read this brief, then
give your assessment. Facts below are measured on the owner's machine today unless marked otherwise.

## The app

MCVault is a Swift SwiftPM DAM for MotionCam `.mcraw` clip files, three targets: `MCRAWCore` (SQLite
catalogue, no UI), `mcindex` (CLI verbs, the headless verification surface) and `MCVaultApp` (SwiftUI).
Catalogue at `~/.mcvault/prototype.db` (SQLite), posters at `~/.mcvault/thumbs/<clipId>.jpg`, cache root
separable via `~/.mcvault/cache.json`. 161 unit tests; four shell selftests. The app is a reader: it
never indexes in the window — `refreshLibrary()` calls the core `Scanner`. Clips carry a content
fingerprint (`firstTs | frameCount | fileSize | hash(containerJSON)`) that survives renames and copies.
Curation (rating, flag, label, tags, notes, rotation) lives on the clip row; a move updates
path/volume/size/mtime in place so annotations stay attached. There is a `MountRegistry` (core) that
mounts clips as virtual DNG sequences by driving the third-party CLI `mcraw4vulkan`, and a
`ClipMover` with a one-batch-deep undo journal.

Constraints that are not negotiable:

- **Never launch a GUI app.** The owner runs a tiling window manager. All verification is headless:
  `swift test`, `mcindex <verb>`, and an offscreen `MCVaultApp --snapshot --view <v> [--appearance] [--size WxH]`.
- Every rule about timing/geometry/filtering gets a unit test; anything the app and CLI both need lives
  in the core, not in a view.
- No new third-party dependencies.

## The goal (owner's words, condensed)

1. Generate Resolve-droppable proxies **alongside the MCRAW**, with a toggle for whether moves/copies
   carry them, and possibly as a preview/playback choice when present.
2. **Create aliases to the proxies alongside the mounted DNGs so Resolve picks them up natively.**

## Measured facts — mcraw4vulkan 0.9.6

`mcraw4vulkan pipe --export-proxy FILE.mcraw` (also `--export`, `--export-422`, and `*-folder`
variants):

- Writes **ProRes Proxy, full resolution** (not downscaled): 4080×3060, yuv422p10le, TV range,
  BT.2020 NCL, Apple Log untouched, plus PCM s16le 48 kHz stereo. Encoded by VideoToolbox
  (`prores_videotoolbox`, ~17.9 encode fps: 5.9 s wall for a 3.73 s clip).
- Measured on one 3.73 s clip (source 794 MiB): proxy 91 MB at 196 Mbit/s; `--export-422` 311 MB at
  670 Mbit/s; `--export` (4444) 786 MB at 1.69 Gbit/s.
- **Output directory is fixed, not a parameter**: proxies always land in `~/mcraw4vulkan/exported_proxies/`
  and the higher-quality exports in `~/mcraw4vulkan/exported_movies/`. There is no output-path flag.
- Name is `<stem>_prores_proxy_bt2020_applelog.mov` plus a `.json` sidecar (source basename, source byte
  size, frame count, `fps_num`/`fps_den`, geometry, colour policy ids, `display_ready: false`,
  `automatic_editor_recognition: false`, `prores_is_lossy: true`).
- **fps is per-clip and slightly odd**: this clip is `12122/505` = 24.00396. Another measured 23.994.
- **No timecode track** in the output.
- `--export-proxy-folder FOLDER` is **non-recursive** (a folder containing only subfolders exports
  nothing) and **skips clips whose proxy already exists** (existence check only, not fingerprint).
- Existing on disk: 89 proxies, 24 GB.

## Measured facts — the mount

`mcraw4vulkan dng <clip>` mounts a **read-only** FSKit volume per clip at
`~/mcraw4vulkan/<stem>__<hash>/` containing `<stem>_000000.dng … <stem>_000184.dng` (185 frames,
16 MB each, upright) and `<stem>.wav`. Verified: `touch` inside returns `Read-only file system`.
The **parent** `~/mcraw4vulkan/` is writable. mcraw4vulkan exposes no option for mountpoint or
writability. The mount is a foreground server process per clip; terminating it wedges the mount.

## Measured facts — DaVinci Resolve 21.1.0 (free), from the bundled manual, ch. 8, pp. 208–213

External proxies must satisfy all four, verbatim:

> – Proxy files must have identical timecode to the source file.
> – Proxy files must have the same file name as the source file (excluding extensions).
> – Proxy files must have the same frame rate as the source file.
> – The format and codec used for proxy files must be supported in DaVinci Resolve.

Linking is a manual `Right-click → Link Proxy Media`, choosing a file **or a directory for multiple
clips**; Resolve then shows `Proxy` and `Proxy Media Path` columns and a proxy icon. Resolve's own
proxies are stored under the *Proxy generation location* in "subfolders by original source clip
location". The manual says nothing explicit about proxies for **image sequences**; a Media Pool image
sequence clip is named by Resolve at import (candidate names: the first frame's stem or the folder name —
unverified which). The installed Resolve is the free version, so external scripting is unavailable
(`resolve_probe` reports `live_control_available: false`); the owner's window manager forbids launching
it to test. The naming and fps questions therefore have to be answered by the owner manually, or
designed around.

## The proposed design (critique this)

1. **Generate** in a queue, one clip at a time (VideoToolbox saturates): run
   `mcraw4vulkan pipe --export-proxy <abs path>`, parse stderr for progress, then **adopt** the produced
   MOV+JSON out of the fixed folder into `~/.mcvault/proxies/<clipId>/`, recording
   `proxy_path / proxy_state / proxy_bytes / proxy_generated_at` on the clip row. Skip only when the
   **source fingerprint** is unchanged (mcraw4vulkan's own skip is existence-only, so it would serve a
   stale proxy for a re-recorded clip).
2. **Name for Resolve** in the proxy folder: keep the real file, add two relative symlinks,
   `<stem>.mov` and `<stem>_000000.mov`, covering both plausible sequence naming conventions.
3. **Aliases beside the DNGs without writing into the mount**: a handoff folder per clip at
   `~/.mcvault/handoff/<stem>__<hash>/` containing symlinks to all 185 DNG frames, the `.wav`, and the
   proxy under the matching name, so Resolve imports that folder as the sequence and the proxy is
   literally alongside it. Rebuilt on mount; marked stale on unmount.
4. **Moves/copies toggle**: proxies live in our store, so a move does not drag ~91 MB along; a
   preference decides carry vs regenerate. Finder moves reconciled by fingerprint, as annotations are.
5. **Preview**: "play the proxy when present" skips the 72 MB/frame pipe readback and the ~2 s audio
   wait; the proxy is Apple Log/BT.2020 so the app's existing look applies. Phase 2.
6. Surfaces: a Proxy card in the inspector, a dock pill for the job (the dock already runs one pill per
   job type), a `Proxy` filter/badge like the existing `Mounted` one, and a `mcindex proxy` verb family
   (`generate`, `status`, `clean`, `link`) so everything is verifiable headlessly.

## What I want from you

1. **Is this the right mechanism**, given the four Resolve criteria and the read-only mount? If a
   simpler or more robust route exists, name it concretely.
2. **The naming/fps problem.** With the facts above, what is the most likely name Resolve assigns a DNG
   sequence clip, and how should the app hedge? What breaks if the proxy is 24.00396 and the project is
   24.000 or 23.976, and is there a safe way to conform the proxy's rate without re-encoding?
3. **What is missing or wrong** in the six points — ordering, failure modes, catalogue/schema changes,
   what happens when the source moves, when the mount is unmounted, when a clip is re-recorded, when
   two clips share a stem, when the disk is unplugged mid-job.
4. **Sequencing**: what should be built first so the owner can validate it in Resolve in one sitting,
   with the least work that can be thrown away.

Rules: assessment only, no code changes, no file writes. Be specific and concise — under 700 words,
headed sections, no code blocks longer than a few lines. Say plainly when a claim above is wrong or
unproven.
