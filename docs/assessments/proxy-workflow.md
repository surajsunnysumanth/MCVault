# Proxy workflow — two independent assessments

Recorded 28 Nov 2026. Both read `docs/PROXY-ASSESSMENT-BRIEF.md` first and were told to assess only, no
code changes. Claude (Opus) and ChatGPT (Codex, gpt-6-astra) worked independently.

## Claude — assessment

# Proxy brief: peer assessment

## 1. Mechanism

Generate, check, then adopt is the right core. Points 2 and 3 rest on an assumption the brief never checks. Resolve does not find proxies by looking next to the media (the sidecar even says `automatic_editor_recognition: false`). **Link Proxy Media → directory** matches by name wherever the directory is. So "alongside the DNGs" doesn't help linking.

The handoff folder is still worth building, for a reason the brief doesn't give: **a path that stays the same**. Resolve stores the path of every DNG it imports. If the `__<hash>` in the mount name changes on remount or after a move, every clip goes offline in Resolve. So:

- Name the folder after the clip's identity, not the mount: `handoff/<key>/`. The brief's `<stem>__<hash>` name repeats the problem.
- Re-point the symlinks when a mount is discovered, not only when we mount. `MountRegistry` works from the filesystem, and the owner also mounts from the CLI.

There is a second benefit the brief misses. With proxies linked, Resolve can edit while the mounts are down. That removes most of the cost of the one-server-process-per-clip mount model.

## 2. Naming and fps

**Name (unproven).** Resolve shows sequences as `<stem>_[000000-000184].dng`. The prefix it matches on is most likely `<stem>_`, with the trailing underscore. That is a third candidate the brief left out. Hedge with three links: `<stem>.mov`, `<stem>_.mov`, `<stem>_000000.mov`. Also test linking **one file to one selected clip**. If that skips name matching, the naming question goes away.

**Timecode (unproven).** An image sequence gets timecode from its frame numbers, or from a DNG `TimeCodes` tag if mcraw4vulkan writes one. A proxy with no timecode track counts as 00:00:00:00. Those agree only if frame 000000 maps to 00:00:00:00 and the DNGs carry no tag.

**fps.** A DNG sequence has no frame rate of its own. Resolve gives it the project/import rate, so the proxy at 24.00396 fails "same frame rate" by definition. Whether Resolve refuses the link or accepts it with drift is unproven. The drift sizes:

| Project rate | Error | One frame off after |
|---|---|---|
| 24.000 | 0.0165% | ~6,000 frames (~4 min) |
| 23.976 | 0.12% | ~35 s |

**Conform without re-encoding.** Use AVAssetReader/AVAssetWriter in passthrough (system framework, so no new dependency). Restamp each frame to exactly 1/project-rate and add a `tmcd` track starting at 00:00:00:00. Do it on our own copy in the store. That fixes rate and timecode in one pass. Leave the audio alone: the source `.wav` carries it.

## 3. Missing or wrong

- **Goal 1 has been quietly changed.** The owner asked for proxies *alongside the MCRAW*; the design puts them in `~/.mcvault`. That's defensible, but say so and get sign-off. The store should also sit under the separable cache root, not on the boot disk (~1.5 GB per minute of footage).
- **Key by fingerprint, not clip id.** Copies share a fingerprint (`Catalog.swift:422`). Keyed by clip id, two copies cost two encodes, and re-indexing loses the proxy. Use a `proxies` table, not four columns on the clip row: fingerprint key, path, bytes, frames, fps, conformed rate, mcraw4vulkan version and colour-policy ids. A new engine version should mark proxies stale.
- **Shared stems are already broken.** `MountRegistry.list` joins by stem with last-wins (`:96`), and `mount` returns *any* live mount with the same stem (`:122`). In the shared output folder, mcraw4vulkan's existence-only skip can hand you the other clip's proxy. Before each run, move any same-named file aside. Before adopting, check the sidecar's byte size and frame count against the row.
- **Disk unplugged mid-job** leaves a partial MOV that the next run's skip will serve. Delete it on a non-zero exit, and check the frame count with AVAsset before adopting. Reset any `running` state at launch.
- **The 89 existing proxies (24 GB)** should be adopted by checking their sidecars, not regenerated. On the same volume, hard-link them into the store so the owner's folder is untouched.
- **Re-record:** the new fingerprint gets a new proxy. `clean` should collect proxies whose fingerprint no longer exists.
- **Point 5's claim is unproven.** The proxy is TV-range 4:2:2 BT.2020. "The existing look applies" only holds if the app's look scales the range and applies the matrix first.
- **Orientation:** DNGs are upright, but the proxy's rotation for portrait clips is unverified.
- **Order is wrong.** Six points of UI and a queue come before anyone knows whether Resolve accepts the link.

## 4. First slice

Build no queue, schema or UI yet. Add one headless verb, `mcindex proxy stage <clipId>`. Use a clip that already has one of the 89 proxies. It should:

- Build `handoff/<key>/` with the DNG and `.wav` symlinks.
- Add the three name candidates for both the native-rate proxy and a 24.000 conformed copy with `tmcd`.
- Add a `Proxy/` subfolder variant.

In one sitting in Resolve, the owner then checks:

1. Which name links when linking the directory.
2. Whether linking a single file ignores the name.
3. Whether the native rate is refused.
4. Whether the conformed copy links and the timecode lines up.
5. Whether the `Proxy/` subfolder links automatically.
6. Whether the edit still plays from the proxy after unmounting.

`stage` and the conform become points 3 and 2 as they are, so nothing gets thrown away. Each answer removes a hedge. Then build adoption of the 89 existing proxies, then the queue, then the UI.

## ChatGPT / Codex — assessment

## 1. Mechanism: explicit Resolve proxy linking

Build a **source-adjacent proxy package with an explicit Resolve link profile**: MOV+JSON beside the MCRAW, recording the sequence’s verified basename, interpreted frame rate and start timecode. Import the actual mounted DNG sequence and manually **Link Proxy Media** to that package. Nothing requires writing inside the mount.

The handoff directory is a fallback for convenient packaging, not the first mechanism. Symlink traversal and sequence recognition remain unproven; proximity does **not** establish automatic linking. Missing timecode is a compatibility blocker until Resolve’s interpretation is observed. Neither matching names nor adding aliases resolves it.

The central-store proposal contradicts “alongside the MCRAW.” A cache may be optional, but portable source-adjacent files should be the primary deliverable.

## 2. Naming, frame rate and conforming

My working hypothesis is a **filename-derived sequence name**, potentially displaying a frame range, rather than the enclosing folder name. Of the two candidates, the first-frame stem is likelier—but unverified. A display label is not necessarily Resolve’s matching key.

Hedge with an explicit basename override and isolated candidate folders. Do not present two aliases simultaneously for directory matching; that introduces ambiguity.

The relevant comparison is **proxy versus source clip interpretation**, not proxy versus timeline. A 24 fps project alone does not require changing a 24.00396 fps proxy. If Resolve interprets the DNG sequence at 24 or 24000/1001, however, the proxy violates the stated rate criterion: linking may fail; inconsistent interpretation can cause frame correspondence and audio drift.

A video-only conform can preserve every ProRes frame by rewriting MOV sample timestamps **and durations**, while adding matching timecode. Merely setting `-r` during stream copy is insufficient; FFmpeg explicitly warns that inconsistent packet timestamps can produce invalid output. ([FFmpeg documentation](https://ffmpeg.org/ffmpeg.html))

This is conditionally safe after validating frame count, first/last frames and duration. Embedded PCM needs separate treatment: unchanged audio duration will not follow the video speed change. Matching source interpretation and audio policy must come first.

## 3. Missing failure modes and catalogue work

- **Export provenance:** unchanged source fingerprint is insufficient if the recipe, engine version or output changed. Existing same-stem exports can cause stale skips or collisions. Serialize across app/CLI, coordinate access to the shared output directory, and never overwrite or adopt unidentified files.
- **Interrupted publication:** disk-full, unplugging, cancellation and crashes can leave partial MOV/JSON pairs. Validate completed media, recheck source identity, copy into destination-local staging, then publish and commit catalogue state recoverably. Cross-volume adoption is not an atomic rename.
- **Schema:** use an artifact record containing source fingerprint, recipe/version, rational fps, frame count, timecode, geometry, colour policy, locations and verification/error state. Separate “available,” “source offline,” and “handoff stale.” Update relocation merge/delete handling; current dependent-row cleanup is explicit.
- **Moves and copies:** include MOV+JSON in transfer planning and undo. Define toggle-off as leaving the existing proxy behind or omitting its copy—not automatically regenerating. Finder reconciliation cannot physically carry companions. Distinguish duplicates from moves.
- **Identity:** re-recording invalidates artifacts even if the catalogue ID survives. Same stems already collide in `MountRegistry`’s stem-based joins and reuse checks; bind mounts to verified source identity.
- **Mount lifecycle:** unmounting breaks DNG symlinks, not the proxy. Preserve stable handoff paths across remounts. Current `unmount(mountPoint:)` can fall back to unmount-all; fix that before integrating lifecycle actions.
- **Preview:** applying the existing look requires verified limited-range YUV conversion, colour handling and orientation—not merely recognising Apple Log.

## 4. Smallest first slice

Build only a core-backed `mcindex proxy prepare-link` experiment using **one existing proxy and one mounted clip**: inspect metadata, accept basename/rate/timecode overrides, and prepare isolated candidate packages. No queue, schema migration, UI or handoff yet.

In one owner-run Resolve sitting: import the sequence; record its name, fps and start timecode; try explicit file linking; verify the Proxy columns; toggle originals/proxies at first, middle and last frames; check audio. Test directory linking only after success.

Unit-test every introduced timing/naming rule. If linking fails despite matched criteria, stop before building the six-point system.
tokens used
27,235
## 1. Mechanism: explicit Resolve proxy linking

Build a **source-adjacent proxy package with an explicit Resolve link profile**: MOV+JSON beside the MCRAW, recording the sequence’s verified basename, interpreted frame rate and start timecode. Import the actual mounted DNG sequence and manually **Link Proxy Media** to that package. Nothing requires writing inside the mount.

The handoff directory is a fallback for convenient packaging, not the first mechanism. Symlink traversal and sequence recognition remain unproven; proximity does **not** establish automatic linking. Missing timecode is a compatibility blocker until Resolve’s interpretation is observed. Neither matching names nor adding aliases resolves it.

The central-store proposal contradicts “alongside the MCRAW.” A cache may be optional, but portable source-adjacent files should be the primary deliverable.

## 2. Naming, frame rate and conforming

My working hypothesis is a **filename-derived sequence name**, potentially displaying a frame range, rather than the enclosing folder name. Of the two candidates, the first-frame stem is likelier—but unverified. A display label is not necessarily Resolve’s matching key.

Hedge with an explicit basename override and isolated candidate folders. Do not present two aliases simultaneously for directory matching; that introduces ambiguity.

The relevant comparison is **proxy versus source clip interpretation**, not proxy versus timeline. A 24 fps project alone does not require changing a 24.00396 fps proxy. If Resolve interprets the DNG sequence at 24 or 24000/1001, however, the proxy violates the stated rate criterion: linking may fail; inconsistent interpretation can cause frame correspondence and audio drift.

A video-only conform can preserve every ProRes frame by rewriting MOV sample timestamps **and durations**, while adding matching timecode. Merely setting `-r` during stream copy is insufficient; FFmpeg explicitly warns that inconsistent packet timestamps can produce invalid output. ([FFmpeg documentation](https://ffmpeg.org/ffmpeg.html))

This is conditionally safe after validating frame count, first/last frames and duration. Embedded PCM needs separate treatment: unchanged audio duration will not follow the video speed change. Matching source interpretation and audio policy must come first.

## 3. Missing failure modes and catalogue work

- **Export provenance:** unchanged source fingerprint is insufficient if the recipe, engine version or output changed. Existing same-stem exports can cause stale skips or collisions. Serialize across app/CLI, coordinate access to the shared output directory, and never overwrite or adopt unidentified files.
- **Interrupted publication:** disk-full, unplugging, cancellation and crashes can leave partial MOV/JSON pairs. Validate completed media, recheck source identity, copy into destination-local staging, then publish and commit catalogue state recoverably. Cross-volume adoption is not an atomic rename.
- **Schema:** use an artifact record containing source fingerprint, recipe/version, rational fps, frame count, timecode, geometry, colour policy, locations and verification/error state. Separate “available,” “source offline,” and “handoff stale.” Update relocation merge/delete handling; current dependent-row cleanup is explicit.
- **Moves and copies:** include MOV+JSON in transfer planning and undo. Define toggle-off as leaving the existing proxy behind or omitting its copy—not automatically regenerating. Finder reconciliation cannot physically carry companions. Distinguish duplicates from moves.
- **Identity:** re-recording invalidates artifacts even if the catalogue ID survives. Same stems already collide in `MountRegistry`’s stem-based joins and reuse checks; bind mounts to verified source identity.
- **Mount lifecycle:** unmounting breaks DNG symlinks, not the proxy. Preserve stable handoff paths across remounts. Current `unmount(mountPoint:)` can fall back to unmount-all; fix that before integrating lifecycle actions.
- **Preview:** applying the existing look requires verified limited-range YUV conversion, colour handling and orientation—not merely recognising Apple Log.

## 4. Smallest first slice

Build only a core-backed `mcindex proxy prepare-link` experiment using **one existing proxy and one mounted clip**: inspect metadata, accept basename/rate/timecode overrides, and prepare isolated candidate packages. No queue, schema migration, UI or handoff yet.

In one owner-run Resolve sitting: import the sequence; record its name, fps and start timecode; try explicit file linking; verify the Proxy columns; toggle originals/proxies at first, middle and last frames; check audio. Test directory linking only after success.

Unit-test every introduced timing/naming rule. If linking fails despite matched criteria, stop before building the six-point system.
