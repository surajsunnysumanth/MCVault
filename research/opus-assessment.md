# MCVault — Architecture Assessment

*Scope: the four cloned repos, `mcraw_probe.py`, and the format facts in the brief. Date: 2026-11-21. There were no `.mcraw` sample files under `~/Developer/MCVault`, so every timing below that isn't from the brief is an estimate. Each one is labelled, and M1 in §8 is the benchmark that confirms or kills it.*

---

## Bottom line

1. **Write the container parser in pure Swift** (`MCRAWKit`, ~600 LOC). Use C only for the pixel codec: vendor `RawData.cpp` + `RawData_Legacy.cpp` + simde behind a ~40-line `extern "C"` header. **Do not link `motioncam::Decoder`**: its `FILE*` design, exceptions, `nlohmann::json` public surface and index-only open path are all wrong for an indexer.
2. **Don't turn on Swift C++ interop at all.** `raw::Decode` already has a C-shaped signature (`RawData.hpp:29-41`), so a plain C module is enough.
3. **Catalogue: SQLite via GRDB**, WAL, `DatabasePool`, FTS5. Not Core Data, not SwiftData.
4. **No per-frame rows.** Per clip, store a compressed columnar blob of per-frame scalars, a **run table** (runs of constant ISO/shutter/focus bucket), and denormalised summary columns. Drill-down queries hit indexes on the summaries and runs.
5. **Clip identity is a content fingerprint taken from bytes you already read**: first frame timestamp (device uptime ns) + frame count + file size + hash of the container JSON. Inode/mtime is only a fast-path skip. This survives exFAT, copies and renames.
6. **Indexing has two passes.** The *quick pass* is about 5 reads per file and makes the clip searchable. The *frame pass* walks frames forward from the start of the file, reads per-frame JSON and skip-scans `lensShadingMap`. It never touches dataless (cloud-only) files: set `setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, …OFF)` on indexer threads.
7. **Thumbnails: your own sub-sampled decode** that skips codec blocks using the bit-width table, with a superpixel "demosaic" and 2×2 or 4×4 CFA auto-detection. Posters are **durable and live in the catalogue package**. Hover-scrub sprites live in `~/Library/Caches` under an LRU budget.
8. **No mounting in v1.** Ship "Export DNG sequence" and "Open in RawPreamp / mcraw4vulkan" instead. v2 adds a **native Apple FSKit extension** (macOS 26+), not macFUSE and not File Provider.
9. **The wedge** is an offline-browsable, metadata-searchable MCRAW library, plus culling with **lossless trim to a new `.mcraw`** and verified offload. Grading, transcoding and DNG processing are covered by the GPL tools. Don't compete there.
10. Distribute via **Developer ID, sandboxed**, which keeps the Mac App Store open. Nothing in the v1 design needs to leave the sandbox.

---

## Module / dependency diagram

```
                         ┌──────────────────────────────────────────┐
                         │ MCVault.app (SwiftUI, AppKit where needed)│
                         │  LibraryFeature  ClipDetailFeature        │
                         │  InspectorFeature  CollectionsFeature     │
                         └───────┬──────────────┬───────────────┬────┘
                                 │              │               │
                ┌────────────────▼───┐   ┌──────▼───────┐  ┌────▼────────────┐
                │ CatalogKit          │   │ IndexerKit   │  │ RenderKit       │
                │ GRDB, schema,       │◄──│ LocationStore│  │ ThumbKernel     │
                │ migrations, query   │   │ VolumeMonitor│  │ (Accelerate)    │
                │ builder, FTS5,      │   │ FSEventsTap  │  │ PosterStore     │
                │ SmartRule→SQL       │   │ ScanPipeline │  │ ScrubCache(LRU) │
                └────────────▲────────┘   └──────┬───────┘  │ DNGWriter (own) │
                             │                   │          │ CIRAWFilter view│
                             │            ┌──────▼──────────┴─┬───────────────┘
                             │            │ MCRAWKit (pure Swift, no deps)    │
                             └────────────│ ContainerReader (pread, policy)   │
                                          │ IndexReader / ForwardWalker       │
                                          │ FrameMetaScanner (LSM skip)       │
                                          │ Fingerprint, FilenameDate         │
                                          │ (v1.1) ContainerWriter → trim     │
                                          └──────┬────────────────────────────┘
                                                 │ extern "C" only
                                          ┌──────▼────────────────────────────┐
                                          │ MCRAWCodec (C target, Apache-2.0) │
                                          │ RawData.cpp, RawData_Legacy.cpp,  │
                                          │ simde headers, mcv_codec.h shim,  │
                                          │ + mcv_decode_subsampled (yours)   │
                                          └───────────────────────────────────┘
 Side products sharing MCRAWKit + RenderKit:
   MCVaultThumbnails.appex (QLThumbnailProvider)   mcvault-probe (CLI, benchmarks/fixtures)
   (v2) MCVaultFS.appex (FSKit FSUnaryFileSystem)
 Never linked: RawPreamp, mcraw4vulkan (GPL). Used only as external "Open in…" targets.
```

---

## 1. Decoder strategy

### What the official decoder actually is

- **Two classes of code with very different quality.** `raw::Decode`/`DecodeLegacy` (`lib/include/motioncam/RawData.hpp:29-41`) are pure functions: `(uint16_t* out, int w, int h, const uint8_t* in, size_t len) -> size_t`. They take no `FILE*`, throw no exceptions and use no JSON. Each call keeps its own stack buffers and local vectors (`RawData.cpp:538-568`), so they are **reentrant and safe to run in parallel** across frames. All the awkward parts are in `motioncam::Decoder`.
- **`Decoder` is a stateful, single-threaded, `FILE*`-owning object.** It holds one `FILE* mFile` and a reusable `mTmpBuffer` (`Decoder.hpp:124-133`). Every call does `fseeko` on the shared handle (`Decoder.cpp:286`, `347`). You can't share one across threads, and each one holds an open fd.
- **Opening reads the EOF index and then walks the whole tail item by item.** `init()` (`Decoder.cpp:130-169`) calls `readIndex()` (EOF, `:373-400`) and then `readExtra()`. `readExtra()` seeks to the last frame and loops `fread(Item)` + `fseek` over every trailing item (`:417-466`). The brief's "3 seeks" figure is true of *your* Python probe, not of this decoder. If the tail holds many audio chunks, the walk costs one small read per item, and on SMB each of those is a round trip. **Verify cheaply:** extend `mcraw_probe.py` to count items between the last frame and the index.
- **It can't open an interrupted recording.** No `BUFFER_INDEX` at EOF means `throw IOException("Invalid file")` (`:381-382`). A phone that dies or a full card mid-record leaves frames that a forward walk can recover. The official decoder simply refuses the file.
- **Only container version 3 is accepted** (`:137-138`). That's fine today, but your parser should report "unsupported version N" as a catalogue state rather than an error.
- **It has unchecked trust in file contents.** `mOffsets.resize(index.numOffsets)` takes any value from the file (`:391`), and `DecodeMetadata` does `outMetadata.resize(numBlocks)` with a 32-bit count from the payload (`RawData.cpp:477`). `bits[metadataIdx]` is never bounds-checked against the decoded table (`:574`). `ENCODING_BLOCK_LENGTH[bits]` has 17 entries (`:28-46`) and is indexed with an unvalidated `bits` (`:420`). A DAM scans *every* file a user points it at, including truncated copies, so harden all four in your vendored copy. Each is a one-line check.
- **Missing metadata keys are undefined behaviour.** `audioSampleRateHz()`/`numAudioChannels()` use `const json::operator[]` on `extraData` (`:180`, `:184`), and a missing key there is UB in nlohmann. The brief already notes files with empty `postProcessSettings`, so assume some files lack `extraData` keys.
- **It parses the whole per-frame JSON eagerly**, including `lensShadingMap`, into a DOM (`:316-317`). That's a 10–40 KB float array per frame, parsed only to read `iso`.

### Swift/C++ interop in late 2026

- **Swift still can't catch C++ exceptions.** One that crosses into Swift terminates the process. Every `Decoder` method can throw, so you'd need a `noexcept` C++ façade with `try/catch` no matter what.
- **`nlohmann::json` is in the public header** (`Decoder.hpp:22`, `:64`, `:70`). Importing it drags `basic_json<>` template instantiation into the Swift importer. That slows builds, gives poor ergonomics, and C++ interop mode becomes viral for every Swift module that re-exports it.
- **`@c` is the wrong direction.** It exports Swift *to* C, which you'd only want for a C callback. It doesn't help you call C++.
- **Conclusion:** even with option (a) you'd write a C façade. Since the only part worth keeping already has a C signature, the façade shrinks to `mcv_decode(...)`.

### Sandbox and `FILE*`

This one isn't a blocker. After `url.startAccessingSecurityScopedResource()` on the *folder* bookmark, plain `open(2)`/`fopen(3)` on any child path works in-process. `Decoder(FILE*)` would also work via `fdopen`, though note it `fclose`s on failure and in its destructor (`Decoder.cpp:97-109`, `125-128`), so it owns your fd. With the Swift parser the point is moot: you own the fd and use `pread(2)`. Set `fcntl(fd, F_RDAHEAD, 0)` for metadata passes, so a 16-byte read doesn't trigger megabytes of SMB read-ahead. Set `F_NOCACHE` for poster-frame reads, so 6 MB frames don't evict the buffer cache.

### Options compared

| | (a) Link `Decoder` behind C shim | **(b) Swift container + C codec** | (c) GPL helper process |
|---|---|---|---|
| License | Apache, clean | Apache, clean (keep NOTICE) | Separate process is defensible as "aggregation", but you ship and must source-offer a GPL binary, and you can't reuse a line of its code in-app |
| Indexing control | none: tail walk, eager JSON, index-only | full: pread, batching, dataless policy, forward-walk recovery, LSM skip | none |
| App size | +~300 KB | +~150 KB | RawPreamp: Qt + FFmpeg + Boost + libplacebo (`vcpkg.json`); mcraw4vulkan: SDL2 + MoltenVK. Tens of MB |
| Sandbox/notarization | trivial | trivial | child must carry `com.apple.security.inherit`; every embedded dylib needs hardened-runtime signing; mcraw4vulkan needs macFUSE anyway |
| Maintenance | track upstream `Decoder.cpp` | track upstream `RawData*.cpp` only (codec changes are rare and versioned via `compressionType` 6/7, `Decoder.cpp:20-21`) | you depend on two hobby projects' CLI contracts |

**Recommendation: (b).** The container format is about 15 struct definitions (`Container.hpp:23-113`) and your Python probe parses it in 80 lines. The value of the official library is the codec, and that is the part with a C ABI.

Add one function of your own to the vendored C file: **`mcv_decode_subsampled`**. The decoder can skip blocks without decoding them, because a block's byte length is a pure function of its bit width: `DecodeBlock` returns `ENCODING_BLOCK_LENGTH[bits]` (`RawData.cpp:461`), and the bit widths come from the metadata table decoded up front (`:558`). You can prefix-sum offsets and decode only the 4-row strips and 64-column blocks the thumbnail needs (details in §4).

**Runner-up: (a) with a tiny `noexcept` C façade.** Choose it only if you want to ship a demo within a week and replace it later. Don't make it the long-term indexer.

**Licence hygiene:** RawPreamp and mcraw4vulkan are GPL. Read them for *facts*: the LSM channel order R, G-even, G-odd, B (`RawPreamp/src/VirtualFileSystemImpl_MCRAW.cpp:207-215`), the extra per-frame keys, the quad-Bayer behaviour. Don't transcribe their code into MCVault.

---

## 2. Indexing architecture

### Pipeline

```
LocationStore ──bookmarks──► VolumeMonitor (DiskArbitration + NSWorkspace mount notes)
      │                                │ volume online/offline
      ▼                                ▼
 Enumerator (per location)  ── candidates ──►  IOGate(volume)  ──►  Probe (nonisolated, pread)
 FileManager.enumerator with                  per-volume async        quick pass / frame pass
 prefetched keys (uses getattrlistbulk)       semaphore                      │
                                                                             ▼
                                                    CatalogWriter actor (batched txns, 200 rows)
```

- **Don't put I/O inside an actor.** An actor serialises everything it owns. Use actors for *state* (`CatalogWriter`, `LocationStore`, `ScanCoordinator` holding progress and cancellation). Make the probe a `nonisolated` async function, throttled by a **per-volume `AsyncSemaphore`**:

  | Volume | Concurrency | How detected |
  |---|---|---|
  | Internal NVMe | 8 | |
  | External SSD | 4 | |
  | Rotational HDD | 1 | IOKit `Medium Type = Rotational` |
  | SMB/NFS | 8 | latency-bound, so more in-flight requests help |

  CPU work (JSON scan, fingerprint) runs in a `TaskGroup` capped at `activeProcessorCount - 2`, at `.utility` priority.
- **Pre-filter the enumeration.** Request `.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey, .ubiquitousItemDownloadingStatusKey, .isRegularFileKey` and filter `.mcraw` before any open.

### Two passes per file

**Quick pass** (makes the clip searchable):
1. `pread(0, 64 KiB)`: header + `METADATA` item + container JSON, usually one read.
2. `pread(EOF-24, 24)`: `BUFFER_INDEX` item + `BufferIndex`.
3. `pread(indexDataOffset, 16 × N)`: all frame offsets and timestamps (12 KB for 749 frames).
4. `pread(frame0.offset, 8)` then `pread(frame0.offset + 8 + size, 64 KiB)`: frame-0 JSON. The second read is speculative: 64 KiB covers the item header and the JSON in one round trip.
5. `pread(lastFrameEnd, min(8 MiB, tail))`: read the tail **in bulk** and walk audio/gyro/accel/OIS indexes in memory. Don't loop `fseek` like `Decoder::readExtra`.

That's about 5 reads. Expect roughly 5–15 ms per file locally in Swift (estimate). The 1.05 s you measured is almost certainly Python start-up, cold-disk wake and DOM parsing of three LSM arrays, not I/O.

**Frame pass** (enables per-frame drill-down; background, resumable): for each frame, read the 8-byte `Item` at its offset, then one speculative 64 KiB read at `offset + 8 + bufferSize`. Keep 16 reads in flight. Parse with a **byte-level scanner**, not `JSONDecoder`. Extract the scalar keys (`iso, exposureTime, focusDistance, asShotNeutral, dynamicBlackLevel, dynamicWhiteLevel, isBinned, width, height, compressionType, exposureCompensation`, plus the optional keys RawPreamp tolerates: `aperture, focalLength, equivalentFocalLength, lensModel, orientation, cfaSize, needRemosaic/enableRemosaic, originalWidth/Height, rowStride, pixelFormat`; see `RawPreamp/src/CameraFrameMetadata.cpp:71-103`, `mcraw4vulkan-mcrawcontainer/src/frame_metadata.rs:17-33`). When it hits `"lensShadingMap"`, record the byte span, xxh3 it, and bracket-skip with `memchr`. Store each unique LSM once.

**Recovery:** if the EOF index is missing or invalid, the frame pass becomes the index. Walk items forward from byte 8, pairing `BUFFER` + `METADATA`, until a short read. Mark the clip `recovered`. This turns "file won't open anywhere" into a feature.

### Throughput estimates (labelled; confirm in M1)

| Scenario | Quick pass | Frame pass |
|---|---|---|
| 10k files, external USB/TB SSD | ~10 ms/file × 10k ÷ 4 in flight ≈ **30–60 s** | avg 300 frames × 2 reads, ~40 KB JSON each: ≈120 GB?? **No.** Only the JSON is read: 3M frames × ~45 KB ≈ 135 GB of JSON reads is too much, so see note below |
| 10k files, SMB 1 GbE, 1–2 ms RTT | ~5 RTT ≈ 10 ms/file, 8 in flight ≈ **15–30 s** + enumeration | same issue, I/O-bound |

**Note on the frame pass:** at tens of KB of LSM per frame, *per-frame JSON is the dominant indexing cost*. It's about 4.5 GB per 100k frames, so **~135 GB for a 3M-frame library** (estimate; measure real JSON sizes in M1). Measured against the 1–5 TB of video those frames represent, that's ~3–10 % of the bytes. Consequences:
- **Run the frame pass lazily and by priority.** Visible or opened clips go first, then recent ones, then everything during idle and AC power via `NSBackgroundActivityScheduler`. The quick pass alone gives clip-level search.
- **Sample before scanning everything.** Frame 0, frame N/2 and the last frame often show the clip's exposure was constant (manual exposure, the common MotionCam use). Read all three, and if they agree, mark `frame_pass = sampled_constant` and defer the full pass. That's how 10k clips become searchable in minutes instead of hours.

### Incremental rescan and identity

- **Fast-path skip:** `(volumeUUID, relativePath, size, mtime, fileResourceIdentifier)` unchanged ⇒ skip.
- **Identity:** `fingerprint = xxh3(firstTimestampNs ‖ frameCount ‖ fileSize ‖ xxh3(containerJSON))`. A device-uptime-nanosecond timestamp combined with frame count is effectively unique per recording, and it costs **zero extra I/O**. Path changed but fingerprint matches ⇒ it's a move or rename: relink it and keep tags and ratings. Same fingerprint at two paths ⇒ it's a duplicate, which is useful for "safe to delete the copy on the card".
- **Don't depend on inodes or full content hashes for identity.** exFAT is common for phone-attached SSDs, and its file IDs aren't stable across mounts. A full xxh3 of a 4.7 GB file costs ~1–5 s locally and minutes over SMB. Compute full hashes only during verified offload (§7).
- **Volume identity:** `volumeUUIDStringKey`. exFAT exposes a DA-derived UUID from the volume serial. Fall back to name + capacity. Store a security-scoped bookmark per location and resolve it with `.withoutMounting, .withoutUI`, so resolving a NAS location doesn't trigger an SMB mount prompt while you're offline.

### FSEvents, Spotlight, NAS, cloud

- **FSEvents:** use one `FSEventStream` per online local or external location, with `kFSEventStreamCreateFlagFileEvents` and a 2 s latency. Persist `lastEventId` per volume UUID (`FSEventsCopyUUIDForDevice`) to replay changes made while the app wasn't running. If the device UUID changed or history is missing (exFAT, drive used on another machine), fall back to a stat-only rescan. That's cheap: 10k stats is about a second.
- **SMB/NFS shares:** FSEvents only sees changes made *by this Mac*. Rescan on mount, on window focus (throttled), and on demand.
- **Spotlight / `NSMetadataQuery`:** not authoritative. External volumes often have indexing off and SMB shares rarely support it. Use it in exactly two places:
  1. Onboarding: "we found 214 .mcraw files on this Mac".
  2. Discovering **iCloud Drive** items that aren't downloaded (`NSMetadataQueryUbiquitousDocumentsScope`).

  A Core Spotlight import extension that pushes ISO etc. into Spotlight is a v2 nicety. Don't do it in v1.
- **NAS at 3–5 round trips per file is fine.** The real NAS costs are the frame pass, which is pipelined and ~2 RTT per frame, and poster decode, which moves about 12 MB per clip (§4).
- **Cloud-synced folders (File Provider: iCloud Drive, Dropbox, Google Drive, OneDrive):**
  - **Detect** dataless files with `stat().st_flags & SF_DATALESS`, or `ubiquitousItemDownloadingStatus != .current` for iCloud.
  - **Enforce** a no-download policy on the indexer's threads: `setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)`. With that set, a read of a dataless file fails with `EDEADLK` instead of silently downloading 4.7 GB. Detection alone isn't enough, because a race between stat and open, or a provider evicting the file mid-scan, can still trigger a download.
  - **Partial reads don't help.** In the general case, the system fetches the *whole* file when you read any byte. Partial-content fetching is opt-in per provider, and a client can't request it or detect it. Plan as if "read 64 KB" means "download 4.7 GB".
  - **What dataless clips get:** a placeholder row from the filesystem alone: name, size, wall-clock date and focal length from the `YYMMDD_HHMMSS_VIDEO_<mm>mm` filename. State `cloud_only`, with an explicit "Download & index (4.7 GB)" action. For iCloud, `startDownloadingUbiquitousItem` then optionally `evictUbiquitousItem` afterwards. Third-party providers have no client-side evict, so tell the user.
  - **macOS 26/27:** I'm not aware of anything in recent releases that weakens this guidance. The materialisation iopolicy is the documented, durable control. Re-test on each major release.

### Catalogue schema (indexing side)

```sql
CREATE TABLE volume (id INTEGER PRIMARY KEY, uuid TEXT UNIQUE, name TEXT, fs_type TEXT,
                     capacity INTEGER, last_seen REAL, is_network INTEGER);
CREATE TABLE location (id INTEGER PRIMARY KEY, volume_id INTEGER REFERENCES volume,
                       rel_root TEXT, bookmark BLOB, display_name TEXT, watch INTEGER,
                       fsevents_last_id INTEGER, last_scan REAL);
CREATE TABLE file (                      -- one per physical file (copies = many rows)
  id INTEGER PRIMARY KEY, location_id INTEGER REFERENCES location, rel_path TEXT,
  size INTEGER, mtime REAL, file_res_id BLOB, state INTEGER,  -- ok/offline/missing/cloud_only/corrupt/recovered
  clip_id INTEGER REFERENCES clip, UNIQUE(location_id, rel_path));
CREATE TABLE clip (                      -- one per recording (fingerprint)
  id INTEGER PRIMARY KEY, fingerprint BLOB UNIQUE, container_version INTEGER,
  shot_at_local TEXT, shot_at_utc REAL, tz_source INTEGER,       -- filename / gpsTime
  device_model TEXT, camera_id TEXT, app_version TEXT, focal_mm_name REAL, -- from filename
  focal_mm_meta REAL, aperture REAL,
  width INTEGER, height INTEGER, binned INTEGER, cfa_repeat INTEGER, cfa_source INTEGER,
  sensor_arrangement TEXT, frame_count INTEGER, duration_ns INTEGER,
  fps_median REAL, fps_min REAL, dropped_frames INTEGER, vfr INTEGER,
  iso_min INTEGER, iso_max INTEGER, iso_median INTEGER,
  exp_min_ns INTEGER, exp_max_ns INTEGER, exp_median_ns INTEGER,
  focus_min REAL, focus_max REAL, wb_cct_median REAL,
  exposure_mode INTEGER,                 -- constant / stepped / auto (derived from runs)
  has_audio INTEGER, audio_rate INTEGER, audio_channels INTEGER,
  has_gyro INTEGER, has_accel INTEGER, has_gps INTEGER, gps_lat REAL, gps_lon REAL,
  frame_pass INTEGER,                    -- none / sampled_constant / full
  container_json BLOB,                   -- zstd/LZFSE raw JSON: never lose a field you didn't model
  rating INTEGER, color_label INTEGER, flag INTEGER, notes TEXT);
CREATE TABLE clip_frames (clip_id INTEGER PRIMARY KEY REFERENCES clip,
  codec INTEGER, data BLOB);             -- columnar per-frame scalars, LZFSE (see §3)
CREATE TABLE frame_run (clip_id INTEGER, first_frame INTEGER, last_frame INTEGER,
  iso INTEGER, exp_ns INTEGER, exp_stop_q INTEGER, focus_q INTEGER, lsm_id INTEGER,
  PRIMARY KEY(clip_id, first_frame)) WITHOUT ROWID;
CREATE TABLE lsm (id INTEGER PRIMARY KEY, hash BLOB UNIQUE, w INTEGER, h INTEGER, data BLOB);
```

---

## 3. Catalogue storage

**Decision: SQLite through GRDB 7.** Reasons:

- **Scale and query control.** At 1M clips you need composite and covering indexes, `EXPLAIN QUERY PLAN`, FTS5, partial indexes and `WITHOUT ROWID` tables. Core Data exposes none of these properly. SwiftData exposes less, and its `#Predicate` can't express FTS or the dynamic predicates that smart collections compile to.
- **Migrations.** GRDB's `DatabaseMigrator` gives explicit, testable SQL migrations. SwiftData's lightweight migration is opaque, and a DAM catalogue *must* survive schema changes for years.
- **Concurrency.** `DatabasePool` (WAL) gives concurrent readers for multiple windows with one writer. `ValueObservation` drives SwiftUI directly, and since GRDB 7 that works under Swift 6 strict concurrency.
- **Raw SQLite** buys nothing over GRDB except the time spent rewriting it.

### Per-frame data: blob + runs, no rows

Per-frame rows look natural, and they're the wrong call.

- **At scale they're heavy.** 100k clips × 300 frames = 30M rows. With covering indexes that's 3–5 GB of DB, slow migrations and slow VACUUM, all to answer questions almost always asked at *run* granularity.
- **`clip_frames.data`** is one LZFSE-compressed struct-of-arrays per clip: Δ-encoded timestamp, `iso u16`, `exp_ns u32`, `focus f16`, `asShotNeutral 3×f16`, `dynBlack 4×u16`, `dynWhite u16`, `lsm_id u32`, `flags u8`. That's about 30 bytes per frame before compression. A 749-frame clip compresses to ~5–10 KB. It loads in one indexed read and draws the traces in §6 **with the drive offline**.
- **`frame_run`** rows are maximal runs of constant `(iso, exp_stop_q, focus_q, lsm_id)`:
  - `exp_stop_q` is exposure quantised to 1/6 stop.
  - `focus_q` buckets diopters (log-spaced, ~16 buckets).

  Manual-exposure clips produce 1 run and auto-exposure clips tens. Rows end up at about clips × 5. The frame-level query "frames at ISO 3200" becomes an index range scan that returns `(clip, first..last)`.
- **Summaries on `clip`** (`iso_min/max/median`, etc.) answer clip-level filters without touching runs.

### Indexes for the drill-down queries (target <100 ms at 1M clips)

```sql
CREATE INDEX clip_focal_iso   ON clip(focal_mm_name, iso_max, shot_at_utc);
CREATE INDEX clip_res_bin     ON clip(width, height, binned, shot_at_utc);
CREATE INDEX clip_device_shot ON clip(device_model, camera_id, shot_at_utc);
CREATE INDEX clip_shot        ON clip(shot_at_utc);
CREATE INDEX run_iso          ON frame_run(iso, clip_id);
CREATE INDEX run_exp          ON frame_run(exp_stop_q, clip_id);
CREATE INDEX file_clip        ON file(clip_id);
```

"All clips with ISO > 1600 on the 69 mm lens, 4K binned":

```sql
SELECT c.id FROM clip c
WHERE c.focal_mm_name = 69 AND c.iso_max > 1600 AND c.width = 3840 AND c.binned = 1
ORDER BY c.shot_at_utc DESC LIMIT 500;
```

This is an equality-plus-range seek on `clip_focal_iso` with a residual filter: single-digit ms at 1M rows.

**Facet counts** ("ISO 3200 (412)") come from `GROUP BY` over the *current* result set. Under 50 ms at 100k clips. At 1M, maintain a `facet_count(scope, key, value, n)` table updated in the same transaction as index commits.

**Tags (N:M):**
```sql
tag(id, name UNIQUE COLLATE NOCASE, parent_id)
clip_tag(clip_id, tag_id, PRIMARY KEY(tag_id, clip_id)) WITHOUT ROWID
-- plus INDEX(clip_id)
```

**Full-text search:** an FTS5 external-content table over `filename, folder path, device_model, notes, tag names, collection names`, using the **`trigram` tokenizer** so filename substrings like `_0712_` match. Keep it in sync with triggers.

**Smart collections:** store a **versioned JSON rule AST**, e.g.
```
{v:1, all:[{field:"iso_max", op:">", value:1600}, {field:"focal_mm_name", op:"=", value:69}]}
```
Compile it to parameterised SQL through a whitelist of fields. Never archive `NSPredicate`s, and never store raw SQL.

**Sync without CloudKit:**
- **Never put a live WAL SQLite file in iCloud Drive or Dropbox.** It will corrupt.
- **The catalogue** is a package: `~/Library/Application Support/MCVault/Library.mcvlibrary/` containing `catalog.sqlite` and `posters/`.
- **v2: volume-resident sidecar index.** An opt-in `.mcvault/` folder on each external drive holds that volume's clips, posters and user metadata. When the drive is mounted on another Mac, MCVault merges it, with last-writer-wins on user fields keyed by fingerprint. The drive carries its own catalogue (the NeoFinder/Kyno model), so no sync server is needed.
- **Don't write `<clip>.json` sidecars.** RawPreamp already uses a JSON file sharing the clip's name for calibration overrides (README, "Calibration"). If you write per-clip sidecars at all, make them `<clip>.mcraw.xmp` (`xmp:Rating`, `dc:subject`).

---

## 4. Thumbnail & preview pipeline

### The quad-Bayer issue (and a correction)

- **The codec's 2×2 planes.** Each 4-row × 64-column group decodes four planes `p0..p3`. `p0` fills even columns of rows 0 and 2, `p1` odd columns of rows 0 and 2, `p2`/`p3` the same for rows 1 and 3 (`RawData.cpp:582-594`). In other words, the codec stores the four **2×2 CFA sites** as separate planes, and that gives a free half-resolution "superpixel" image with no demosaic.
- **A naive 2×2 thumbnail breaks on quad-Bayer data.** On an unbinned quad-Bayer frame each colour occupies a 2×2 cell, so all four sites in a 2×2 superpixel are the *same colour*. The real pattern repeats every 4×4. A naive 2×2 superpixel thumbnail that trusts `sensorArrangment: "gbrg"` gives:
  - **At 2× downscale:** a coloured checkerboard ("stained glass"), with whole 2×2 tiles rendered as R, G or B.
  - **At ≥4× downscale:** a desaturated, near-monochrome image with wrong colour balance, because every output channel averages a mix of all three colours.

  It doesn't crash and looks almost plausible, which is the worst failure mode for a catalogue.
- **The fix is cheaper than the bug.** For `cfa_repeat == 4`, average each 2×2 same-colour cell first, then treat each 4×4 tile as one Bayer superpixel. That gives 1020×765 RGB from 4080×3060, which is about the right thumbnail size anyway.
- **Detection: don't trust the container.** RawPreamp makes the *user* declare `cfaSize` in a sidecar. It defaults to 2 unless the per-frame JSON has `cfaSize` or `enableRemosaic`/`needRemosaic` (`CameraFrameMetadata.cpp:88-92`, README "Define quad bayer CFA"). mcraw4vulkan carries `need_remosaic` (`frame_metadata.rs:28`). Resolve the CFA in this order:
  1. explicit `cfaSize` / `needRemosaic`
  2. `isBinned == true` ⇒ 2
  3. **a statistical test on the decoded frame**: mean |Δ| between horizontally adjacent pixels at even vs. odd column offsets, likewise vertically. Quad data shows strong correlation inside 2×2 cells and a clear even/odd asymmetry. It costs microseconds on the sub-sampled frame.

  Store `cfa_repeat` together with `cfa_source` (declared/detected/user).
- **Correction to the brief.** 4080×3060 is the standard **binned** 12 MP output of 50 MP and 200 MP quad/16-cell sensors. Unbinned 50 MP would be 8160×6120. Unless that sample's frame JSON says `isBinned: false`, it's probably ordinary 2×2 Bayer. Check the field before designing around it. The detector handles both cases either way.

### Grid poster: the cheapest correct image

1. **Read one frame** (≈5.8–6.3 MB compressed for your samples).
2. **Sub-sampled decode.** Decode the bits/refs tables (`RawData.cpp:546-561`). Prefix-sum `ENCODING_BLOCK_LENGTH[bits]` (`:28-46`) to get every block's byte offset. Decode only one 4-row strip in every *k* and the blocks you need. At a ~480 px long edge from 3840 wide, that's about 1/8 of the blocks. The legacy codec (type 6) falls back to a full decode.
3. **Colour, in Accelerate (vImage/vDSP) at ~480×270:**
   - subtract `dynamicBlackLevel`, scale by `dynamicWhiteLevel`
   - apply the LSM gain bilinearly, with channels reordered R, Ge, Go, B → CFA phase (fact from `RawPreamp/src/VirtualFileSystemImpl_MCRAW.cpp:207-215`)
   - white balance from `asShotNeutral`
   - camera→XYZ via `forwardMatrix1/2`, interpolated by illuminant
   - XYZ→Display P3
   - `baselineExposure`, then a fixed filmic curve

   Metal isn't needed at this size.
4. **Encode** a JPEG, quality 0.8, 480 px long edge, ~30 KB. In the grid, ImageIO decodes it with `kCGImageSourceShouldCacheImmediately` into an `NSCache` of `CGImage`s. JPEG beats HEIC for decode latency at this size.

**Per-clip cost** for the 4.7 GB / 749-frame clip, posters at frames 0 and N/2 (estimates; M1 measures them):

| Step | Local NVMe / TB SSD | USB 10 Gb SSD | SMB 1 GbE |
|---|---|---|---|
| Read 2 × 6.3 MB | 3–6 ms | ~15 ms | ~115 ms |
| Full decode, 8.3 MP, 1 thread, NEON via simde | 15–40 ms × 2 | same | same |
| …or sub-sampled decode | 3–8 ms × 2 | same | same |
| Colour + resize + JPEG | ~5 ms × 2 | same | same |
| **Total (sub-sampled)** | **~20–35 ms** | ~40 ms | ~135 ms (I/O-bound) |

At 10k clips that's ~2 min on 6 cores locally, but ~126 GB transferred and **~20 min on gigabit SMB**. On NAS, don't read the whole frame: read the 16-byte codec header and the bits/refs tables, compute the byte ranges of the strips you need, and issue `pread`s only for those. At 1/4 of the strips that's ~4× less traffic. Treat it as a v1.1 NAS optimisation.

### Hover-scrub strip

- **Generation:** a **sprite sheet** of 16 frames evenly spaced by timestamp, each 320 px wide (sub-sampled decode), packed into one JPEG of ~150–250 KB. Generate it lazily: on first hover (show the poster plus a spinner), and in an idle-priority background pass after posters finish.
- **Display:** hover x-position maps to a sprite index. That's one `CALayer.contentsRect` change with no decode per mouse move, so it scrubs at 120 Hz.

### Frame detail (full quality)

- **Normal path:** build a **DNG in memory** with your own writer, ~400 LOC. Include `dynamicBlackLevel`, `dynamicWhiteLevel`, the actual `colorIlluminant1/2`, `BaselineExposure`, orientation and the LSM as OpcodeList2 `GainMap`. Feed it to `CIRAWFilter(imageData:identifierHint:"com.adobe.raw-image")`. You get Apple's demosaic plus exposure/WB/NR controls for free, and no disk writes. The same writer serves "Export DNG sequence".
- **Quad frames:** bin to 2×2 first (or remosaic later). Don't assume Apple's RAW engine handles a 4×4 `CFARepeatPatternDim`.
- **Bugs to avoid, from baso53's mounter.** It hard-codes illuminants 21/17 (`mcraw-mounter-fuse.cpp:179-180`). It reads `orientation` uninitialised (`:64`, `:187`). It ignores dynamic black/white levels and the LSM entirely.

### QuickLook thumbnail extension

Ship a `QLThumbnailProvider` as a **side product** in v1.x: Finder thumbnails for `.mcraw` are a great hook. It shares `MCRAWKit` + `RenderKit`. **Don't route the app through it.**
- `QLThumbnailGenerator` gives you no control over which frame or what colour.
- You can't batch.
- Its cache is the system's, not yours.
- It's slower per request.

Declare an **imported** UTI for `.mcraw` (conforming to `public.movie` or `public.data`), not an exported one: you don't own the format.

### Cache placement and eviction

| Asset | Where | Why |
|---|---|---|
| Posters (2/clip) | `Library.mcvlibrary/posters/<fp-prefix>/<fp>.jpg` | **Durable.** Offline browsing is the product. `~/Library/Caches` is purgeable by the OS, so posters there would vanish exactly when the drive is offline and you can't regenerate them |
| Scrub sprites, mid-res previews | `~/Library/Caches/<bundle-id>/scrub/` | Regenerable when online |
| Eviction | `cache_entry(key, bytes, last_access)` table; default budget 5 GB (user-settable); LRU sweep at launch and on `NSBackgroundActivityScheduler` | |

1M clips × 2 × 30 KB ≈ 60 GB of posters. Offer "poster size: small (240 px)" for huge libraries, and put the package somewhere the user chooses.

---

## 5. Mounting strategy on macOS

### What the existing tools do

- **baso53:** macFUSE (kext or FSKit, whichever is installed), FUSE 2.9 API, **single-threaded** (`-s`, `mcraw-mounter-fuse.cpp:515`), a 3-frame cache (`:58`), `iosize=8388608` (`:503-509`). It reports every DNG's size as frame 0's DNG size (`:256`, `:445`). That works only because every frame is identical uncompressed DNG geometry. It builds all audio into memory at mount time (`:451-467`).
- **RawPreamp (macOS):** compiles against **fuse-t** headers if present, otherwise macFUSE (`src/macos/FuseFileSystemImpl_MacOS.cpp:25-33`). fuse-t is the kext-less NFSv4-loopback FUSE implementation. Options `-r, nobrowse, rwsize=262144, nomtime, noappledouble, noapplexattr` (`:184-201`), multithreaded loop (`:297`).
- **mcraw4vulkan:**
  - **Requirements:** **macFUSE 5.4.0** installed separately as a pkg; the user enables macFUSE's File System Extension in System Settings. Options `ro,quiet,volname=…,backend=fskit` (`crates/mcraw4vulkan-macfuse-ffi/src/macos.rs:1360-1364`). It `dlopen`s libfuse3 and accepts **only FUSE ABI 318** (`:189-191`).
  - **Behaviour:** it verifies the mount by parsing `/sbin/mount` output for `macfuse://… fskit` (`:1366-1384`). It runs **one FSKit mount process per clip** (README:142) under `$HOME/mcraw4vulkan`, and it computes exact DNG byte sizes without decoding (`crates/mcraw4vulkan-fuse/src/virtual_fs/dng_generator.rs:250-276`). Hot cache is 21 frames with prefetch 4, up to 2 GiB (`dng_cache.rs:21-24`).
  - **Validation:** its own notes say it was validated on macOS 26.6.2, and it explicitly makes "no universal support promise" for older FSKit-capable releases (`packaging/macos/README.txt`, "Compatibility").

### Options

| Option | Install friction | Distribution | Performance for DNG playback | Verdict |
|---|---|---|---|---|
| macFUSE kext | Apple Silicon needs Reduced Security boot policy + kext approval + reboot | Unacceptable for a polished app | Best | **Dead.** Don't build for it |
| macFUSE 5 FSKit backend (mcraw4vulkan's route) | Separate third-party pkg + extension toggle | macFUSE's licence restricts bundling in commercial products, so confirm with its author; you can't ship it inside your app; not MAS | User-space FSKit is slower than the kext but adequate | Good for a **prototype**, bad for a product |
| fuse-t (NFS loopback) | Separate install, no kext, no toggle | Its own licence terms; not MAS | NFS client caching/attr quirks; Resolve works with it in practice | Viable fallback; still a third-party dependency |
| Your own NFSv3 loopback server | None | Developer ID only | Good | Weeks of protocol work. A trap for a solo dev |
| File Provider (replicated extension) | None, no prompts | MAS-compatible | **Wrong semantics.** Each opened item is materialised as a full file on disk by `fileproviderd`: 749 × ~24 MB ≈ 18 GB per clip. System-scheduled fetches. Paths under `~/Library/CloudStorage/` | Only as "lazy export". Not for playback |
| **Native Apple FSKit extension** (`FSUnaryFileSystem`, in-app `.appex`) | One-time toggle in System Settings → General → Login Items & Extensions → File System Extensions | Developer ID, no third-party dependency, all Swift | User-space, per-op XPC; fine for read-mostly sequential DNG reads with a decode-ahead cache | **Recommended for v2** |

**Caveat on native FSKit.** FSKit shipped in macOS 15.4 aimed at block-device resources. Non-block, "virtual" file systems became practical with the URL/path resource types added in macOS 26. Make **macOS 26 the floor for mounting** (the app itself can support 15). Verify the exact resource type on the current SDK in M5 before committing. I have no reliable information that macOS 27 changes this either way.

### Engineering requirements for any mount (Resolve stats hundreds of files)

- **`getattr`/`lookup` must never decode.** Make the DNG layout **fixed-size per clip**: pad the IFD/tag area to a constant and use uncompressed strips, so `size = header + w × h × 2`, known from the index. mcraw4vulkan computes sizes from metadata. baso53 cheats with frame 0's size, which breaks as soon as you embed per-frame opcode lists of varying length.
- **Directory listing** of 749 entries comes from the in-memory index, with long attribute/entry cache TTLs. The volume is read-only and immutable.
- **Read path:** decode-ahead from N to N+8 on sequential access, using parallel workers. `raw::Decode` is reentrant, so one worker per core, plus a byte-budgeted LRU of finished DNGs (~1 GB). For 4K, 24 MB/frame × 24 fps ≈ 600 MB/s. A per-frame decode of 15–40 ms on 6 cores keeps up only if decode-ahead is parallel. Expect real-time 4K playback to be marginal and 1080p proxies comfortable.
- **Pre-materialised proxies:** don't. If Resolve playback matters, users already have RawPreamp and mcraw4vulkan with GPU paths and optimised caches. MCVault's job is the hand-off.

### Recommendation

- **v1: no mount.**
  - **"Export DNG sequence…"** with your own writer, parallel, with progress. This is the honest version of what a mount does for "edit this clip in Resolve", costs a few days, and has no install friction.
  - **"Open in RawPreamp / Open in mcraw4vulkan"** via `NSWorkspace.open(_:withApplicationAt:)`, shown only when the app is installed.
- **v2: native FSKit `.appex`.** Expect 4–6 weeks part-time including Resolve testing. The ongoing cost is re-validating every macOS release, which is the same burden mcraw4vulkan carries (see its "no universal support promise").

---

## 6. Drill-down data model + UX

### Navigation

```
Sidebar                    Content                       Detail / Inspector
───────                    ───────                       ──────────────────
Library                 →  Clip grid / list           →  Clip viewer
  Recent, Flagged          (poster, hover-scrub,         ├─ Frame strip (adaptive tiles)
Locations                   badges: offline, 4K,         ├─ Trace lanes: ISO, shutter,
  ● Samsung T7 (online)     binned, VFR, recovered)      │   focus, WB (CCT), Δt/jitter, drops
  ○ NAS/MotionCam (off)                                  └─ Inspector: container + frame tabs,
Collections / Smart                                          every value ⌘-clickable → "Find similar"
Tags                       Facet bar (top): Device · Lens · ISO · Shutter · Res · Binned · FPS · Date
```

### Query behind each level

| Step | Query | Needs file online? |
|---|---|---|
| Library / location | `SELECT … FROM clip JOIN file … WHERE location_id=? ORDER BY shot_at_utc` + `ValueObservation` | No |
| Facet click | Add `WHERE` clause; facet counts via `GROUP BY` on the result set | No |
| Clip → traces | One read of `clip_frames.data`, decompressed to arrays, drawn | **No** |
| Clip → frame strip tiles | Sprite sheet (cache) or sub-sampled decode of the tile's frame | Yes for new tiles |
| Frame detail | In-memory DNG → `CIRAWFilter`; inspector merges `clip.container_json` + frame JSON (re-read the one frame, ~1 ms) | Yes |
| "Find similar" (frame) | `SELECT clip_id, first_frame, last_frame FROM frame_run WHERE iso=? AND exp_stop_q BETWEEN ?-1 AND ?+1` joined to `clip` filtered by device/lens/res | No |
| "Find similar" (clip) | Equality on chosen facets + tolerance bands (±⅓ stop, ±1 ISO stop) on summaries | No |

**"Find similar" by metadata vector** should be **explicit, editable facet matching**, not embeddings. Clicking it opens a popover with checkboxes pre-filled from the current frame (device ✓, lens ✓, ISO ±⅓ stop ✓, shutter ±⅓ ✓, res ✓, binned ✓, WB ±300 K ☐). It's predictable, it's fast, and it can be saved as a smart collection.

**Frame-level results** are a list of clips, each with a mini timeline highlighting the matching `frame_run` ranges. That's the Kyno drill-down translated to per-frame metadata, and nothing else in the MCRAW ecosystem does it.

### Frame strip that holds up at 749 frames

- **Never instantiate 749 tiles.** Tile count = `floor(stripWidth / tileWidth)`, typically 12–24. Tile *i* shows frame `round(i × (N-1)/(T-1))`.
- **Zoom** (pinch or ⌥-scroll) narrows the visible range. Tiles are recomputed and decoded on demand from a 1/8-scale LRU of ~200 frames keyed `(fingerprint, frame)`. Requests are cancelled when tiles scroll away: use `Task` cancellation and check it between strips in the decode loop.
- **Trace lanes** are drawn with SwiftUI `Canvas`, not Swift Charts. 749 × 6 series is trivial for `Canvas`, while Charts adds layout overhead per mark and struggles under live hover. Mark run boundaries as vertical ticks, show dropped frames (Δt > 1.5 × median) as red ticks, and draw the playhead/hover line across all lanes.
- **Hover** on any lane gives frame index, timecode and values. Click selects the frame.

### Precompute at index time

- **Quick pass:** fingerprint, wall-clock date, device/lens/res/binned, frame count, duration, fps median/min, dropped-frame count, audio/gyro/accel/GPS presence, frame-0 scalars.
- **Frame pass:** `clip_frames` blob, `frame_run` rows, ISO/shutter/focus/WB summaries, `exposure_mode`, LSM dedupe.
- **Render pass:** 2 posters, `cfa_repeat` detection. Scrub sprites are lazy.

---

## 7. Competitive / scope reality check

**What Kyno actually is:** a fast media browser with drill-down over folders; metadata logging (markers, tags, ratings, custom fields); subclips; verified offload/copy with checksums; batch rename; transcoding (FFmpeg/ProRes); NLE export (FCPXML, Premiere XML, Resolve, Avid ALE). Its moat was **speed and offline-tolerant browsing**, not transcoding.

| Kyno feature | For MCRAW v1 | Reason |
|---|---|---|
| Fast browse/drill-down, offline catalogue | **Table stakes, core** | Nothing exists for MCRAW |
| Metadata filter/sort/facets | **Core, the differentiator** | Per-frame metadata nobody surfaces |
| Tags, ratings, flags, collections, smart collections | **Table stakes** | DAM basics |
| Verified offload ("Import from SSD/phone" with xxh3, duplicate detection by fingerprint) | **v1, cheap and high value** | 4.7 GB per 31 s; users juggle T7s; "is it safe to wipe this drive?" is the real question |
| Markers / in-out logging stored in catalogue | v1.1 | Cheap; prerequisite for trim |
| **Lossless trim to a new `.mcraw`** | **v1.1, the wedge** | Copy the `BUFFER`+`METADATA` pairs in range, the audio chunks and gyro/accel samples in the time window, then rebuild indexes. A simple Apache-clean Swift writer. Turns 4.7 GB into the 300 MB you kept. Validate output with all three decoders. Nobody else does this |
| Subclip *export* to DNG | v1 (as "Export DNG sequence", with range) | Your DNG writer already exists for the frame view |
| Transcode to ProRes/H.265 | **Trap** | Requires the full colour science (LSM bake, quad remosaic, exposure normalisation, Log encoding) that RawPreamp and mcraw4vulkan have years of work in. You'd be judged against them and lose |
| FCPXML/Premiere/Resolve round-trip | **Trap** | No NLE reads MCRAW directly (I couldn't verify Resolve 21's format list here; check `get_whats_new` once Resolve is running), so the XML would reference DNG folders you'd have to manage |
| Virtual DNG mount | **Not v1** (§5) | RawPreamp, mcraw4vulkan and MotionCamFuse already cover this |
| Gyroflow export | Don't | mcraw4vulkan already does it (`movie_export/gyroflow_project.rs`) |

**Where the wedge is:** MCRAW users are a niche inside a niche, and they already have tools for *processing*. What none of them have:
1. **Knowing what's on which drive** while it's in a drawer.
2. **Finding shots by technical metadata.**
3. **Culling and reclaiming space safely.**

That's a DAM problem, and it's also the part that rewards CleanMyMac-grade polish. A secondary wedge is that Finder QuickLook thumbnails for `.mcraw` are free marketing.

**Deliberately not in v1:** transcoding, grading, mounting, NLE XML, proxies, cloud sync, Windows, Spotlight importer, AI tagging, audio waveform editing, `.mcpro` (MCPH container) support.

---

## 8. Phased plan

Assumes one experienced Swift developer with AI help, part-time (~12 h/week). Each milestone ends in something you can verify.

| # | Milestone | Done when (verifiable) | Riskiest unknown retired | Est. |
|---|---|---|---|---|
| M0 | **Corpus + fixtures.** 20–50 real clips: S25U all lenses, binned/unbinned, older "unknown device" files, one truncated (`dd` the last 1 MB off), one >4 GB, one with audio + gyro. Golden JSON dumps from `motioncam-decoder/example.cpp` | `fixtures/manifest.json` committed; per-frame JSON sizes and tail item counts recorded | **How big is per-frame JSON really? How many tail items? Is 4080×3060 binned?** | 1 wk |
| M1 | **`MCRAWKit` + `mcvault-probe` CLI.** Quick pass, frame pass, forward-walk recovery, fingerprint, LSM skip-scanner; `MCRAWCodec` C target with hardened bounds checks; `mcv_decode_subsampled` | Probe output matches golden dumps byte-for-byte on scalars; recovered truncated file; timings for quick pass, frame pass, full decode and sub-sampled decode on SSD and SMB; fuzz test (libFuzzer on the C target, Swift random-mutation tests) passes 1 h with no crash | **Decode speed on Apple Silicon** (sets the whole thumbnail and mount budget) | 3 wk |
| M2 | **`CatalogKit` + `IndexerKit`.** GRDB schema, migrator, locations and bookmarks, volume online/offline, per-volume IO gates, FSEvents, dataless iopolicy | Index 10k files (duplicate corpus via clones, `cp -c`) on an external SSD; unplug mid-scan; replug: resumes, no duplicates; rename a file: tags survive; iCloud dataless file: zero bytes downloaded (watch `brctl log` / Activity Monitor network) | **exFAT identity + offline durability** | 3 wk |
| M3 | **Posters + grid.** `RenderKit` colour pipeline, CFA detection, durable poster store, SwiftUI grid with `NSCache`, hover-scrub sprites | 10k-clip grid scrolls at 120 Hz on an M-series Mac; offline drive still shows posters; quad-Bayer test clip renders correct colour (compare against RawPreamp's demosaiced output) | **Colour correctness vs. user expectation** (LSM, matrices) | 3 wk |
| M4 | **Drill-down.** Facet bar, clip detail with traces and adaptive frame strip, inspector, find-similar, smart collections (rule AST), tags/ratings, FTS | Benchmark harness: listed queries <100 ms at a 1M-clip *synthetic* catalogue (generate it); traces render with the drive unplugged | Query plans at 1M rows | 3 wk |
| **Demo** | M0–M4 ≈ **13 weeks part-time** | A complete, offline-capable MCRAW library with real drill-down | | |
| M5 | Verified offload + Export DNG sequence (own writer; check in Resolve, Lightroom, RawTherapee) + "Open in…" + QuickLook extension + Developer ID notarised build | Resolve imports an exported sequence with correct WB/orientation; offload report with hashes | DNG tag correctness across consumers | 3 wk |
| M6 | Lossless trim to `.mcraw` | Trimmed file opens identically in `motioncam-decoder`, RawPreamp and mcraw4vulkan; audio stays in sync to ±1 sample block | Undocumented container invariants (audio timing, gyro index versions) | 2–3 wk |
| v2 | FSKit mount (macOS 26+), volume-resident sidecar catalogues, NAS strip-range reads | | FSKit non-block resource behaviour across OS releases | 6+ wk |

---

## Risks & unknowns

| Risk / unknown | Likelihood | Impact | Mitigation / how to retire |
|---|---|---|---|
| Per-frame JSON (LSM) is larger than estimated, making the frame pass I/O-heavy | Med | Med | M0 measurement; sampled-constant shortcut; lazy, priority-ordered frame pass |
| Tail contains many items (audio chunks); naive tail walk slow on SMB | Med | Low (with bulk tail read) | Count in M0; read the tail in one `pread` |
| Container format changes (v4, new item types, new `compressionType`) | Med over 2 yrs | High | Store raw container JSON; unknown items skipped by size; "unsupported" catalogue state; track upstream `motioncam-decoder` |
| Quad-Bayer misdetection produces wrong-colour posters | Med | Med (trust) | Declared → isBinned → statistical detector; per-clip user override; regenerate posters on override |
| Malformed/truncated files crash the C codec | High without hardening | High | Bounds checks at `Decoder.cpp:391`-equivalent, `RawData.cpp:420,477,574`; fuzzing in M1; decode inside a `try`-free C path that returns error codes |
| exFAT / cross-machine drives defeat inode/FSEvents identity | High | Med | Content fingerprint; stat-rescan fallback |
| Cloud providers materialise whole files on any read | High | High (4.7 GB surprise downloads) | `SF_DATALESS` check + `IOPOL_MATERIALIZE_DATALESS_FILES_OFF` thread policy; explicit "Download & index" |
| FSKit virtual-FS behaviour changes between macOS releases | Med | Med (v2 only) | Keep mounting out of v1; "Export DNG sequence" as the stable path |
| macFUSE licensing blocks commercial bundling | High | Med | Don't depend on macFUSE |
| Colour pipeline judged against RawPreamp/mcraw4vulkan | Med | Med | Position thumbnails as previews; full-quality view via `CIRAWFilter`; hand-off to their apps for finishing |
| GPL contamination via copied snippets | Low if disciplined | High | Facts only from GPL repos; code from Apache `motioncam-decoder` only, with NOTICE retained |
| Market size (MotionCam Pro owners on Mac) | High | High | Validate with a free QuickLook extension + probe CLI before building M4+; watch adoption |
| Resolve adds native MCRAW support, reducing the value of export/mount | Unknown | Low for the DAM wedge | Couldn't verify here; DAM, culling and trim stay valuable regardless |

---

## What I would build first

Start with **M0 + M1 as one sprint whose output is `mcvault-probe`**: a Swift command-line tool built on a pure-Swift `MCRAWKit` and a 40-line C shim around the vendored, bounds-hardened `RawData.cpp`. It should:
- dump the quick-pass and frame-pass metadata as JSON
- recover a deliberately truncated file
- report per-frame JSON sizes, tail item counts and `isBinned`
- print timings for quick pass, frame pass, full decode and the block-skipping sub-sampled decode, on the internal SSD, an external SSD and your NAS
- write a correct-colour 480 px JPEG poster, with 2×2/4×4 CFA auto-detection

Those numbers either confirm or overturn every estimate in this report: frame-pass cost, the poster budget, and whether mounting can ever play in real time. The output is also the regression oracle for everything after it. Once it agrees with `motioncam-decoder/example.cpp` on the whole corpus, put GRDB under it and build the grid. Don't draw a single SwiftUI view before the probe exists.
