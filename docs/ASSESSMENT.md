# MCVault — research assessment

Two independent assessments were run against the four repos: one by me with **measured** evidence on
real files, one by **Claude Opus 5.5** working read-only over the cloned source (no sample files
available to it, so its timings are labelled estimates). Both are in `research/`. This document merges
them, keeps the measurements where they disagree with estimates, and adopts the stronger design wherever
they diverge.

**Prototype status:** working. `swift test` → 6/6 green. Indexes real `.mcraw` files into a queryable
SQLite catalogue, detects duplicate recordings by content fingerprint, renders poster frames.

---

## Bottom line

1. **Build the DAM, not the mounter.** MotionCam ships **MotionCam Tools v2.0 for free** — first-party,
   macOS, `fuse-t`, GPU preview, proxy mode, per-clip render settings. Mounting is commoditised. Nothing
   in the ecosystem indexes a library across drives, exposes per-frame metadata as a searchable
   catalogue, or offers Kyno's flat drill-down. That gap is the product.
2. **Write the container parser in Swift; vendor only the codec.** Do **not** link `motioncam::Decoder`
   (stateful `FILE*`, exceptions, `nlohmann::json` in its public API, and an index-only open path that
   refuses interrupted recordings). Vendor `RawData.cpp` + `RawData_Legacy.cpp` behind a ~40-line
   `extern "C"` shim: those are pure, reentrant functions. Apache-2.0 for anything linked in; GPL
   engines are invoked as separate processes (see §16 — for private use GPL imposes nothing at all).
3. **Indexing is nearly free** — measured: *2 clips in 10 ms*, *200 clips / 236 GB in 0.15 s*. Three or
   four `pread`s per file. This is why the product is feasible at all; the cost lives in per-frame JSON
   and thumbnails, not in the container.
4. **Identity is a content fingerprint, not a path.** First-frame timestamp + frame count + file size +
   hash of the container JSON. Verified: 150 byte-identical copies collapse to one recording, and a
   renamed file keeps its identity. Costs zero extra I/O.
5. **Thumbnails must be ours.** The reference DNG output renders **dark, unrotated** through ImageIO. Budget
   a real colour pipeline (black/white level → LSM gain → `asShotNeutral` → matrices → P3 → filmic curve),
   and sub-sample the decode by skipping codec blocks.
6. **No mount in v1.** "Export DNG sequence" + "Open in RawPreamp / mcraw4vulkan / MotionCam Tools" covers
   the real need with zero install friction. If a mount ever becomes essential, the native answer is an
   **FSKit extension** — not macFUSE, and *not* File Provider, whose per-item materialisation would write
   ~18 GB to disk for one 749-frame clip.
7. **The wedge is three things users cannot currently do:** know what is on which drive while it sits in a
   drawer; find shots by technical metadata; cull and reclaim space safely (**lossless trim to a new
   `.mcraw`**, which nobody offers).
8. **The risk that kills it is market size, not engineering.** MCRAW users are a niche inside a niche. The
   tailwind: MotionCam shipped on **iOS in 2026**, so clips now land on Macs natively.

---

## 1. Two assessments compared

| Question | My finding | Opus | Adopted |
|---|---|---|---|
| **Decoder boundary** | Swift parser + Apache C++ decoder, crash-isolated in XPC | **Don't link `Decoder` at all** — vendor only `RawData*.cpp`; `raw::Decode` already has a C signature and is reentrant (`RawData.hpp:29-41`) | **Opus.** XPC becomes optional hardening, not architecture |
| **Crash risk** | Observed a real segfault in the reference `example` on an iOS clip | Predicted it from unchecked counts (`RawData.cpp:420,477,574`; `Decoder.cpp:391`) | Both. Concrete case **is** the proof; bounds checks + libFuzzer in M1 |
| **Per-frame storage** | One `frames` row per frame in SQLite (41k rows = 3.6 MB) | **No per-frame rows** — columnar LZFSE blob + `frame_run` run-table + summary columns | **Opus.** 30M rows at scale is the wrong shape |
| **Identity** | `path` unique | Fingerprint from bytes already read | **Opus** — and verified empirically |
| **Thumbnail cost** | 0.43–0.68 s/clip measured (decode → DNG → JPEG) | ~20–35 ms with sub-sampled decode | **Opus's target**, to be proven in M1 |
| **Poster cache** | `~/Library/Caches` | **Durable, inside the library package** — Caches is purgeable, and posters must survive the drive being offline | **Opus.** Non-obvious and correct |
| **Mount v2** | File Provider ("the real Mac way") | **Wrong semantics** — FileProvider materialises each opened item; **FSKit** instead | **Opus.** I was wrong |
| **Which engine mounts** | MotionCam Tools, because its mount works here | — | **Corrected:** mcraw4vulkan primary (it has a CLI contract), MotionCam Tools fallback. Working here ≠ right to integrate against |
| **Cloud files** | Measured `blocks=0` + `EDEADLK`; detect and skip | Same, plus `setiopolicy_np(…MATERIALIZE_DATALESS_FILES_OFF)` and "partial reads don't help — a 64 KB read can fetch 4.7 GB" | **Both**, mechanism from Opus |
| **`isBinned` reliability** | Flagged unbinned quad-Bayer as a risk | `isBinned` is one of three CFA signals; **4080×3060 is binned output of a 50/200 MP quad sensor** | **Both** — my file says `isBinned: false` at 4080×3060 yet renders as ordinary Bayer, so **the flag alone is untrustworthy** |
| **Competitive set** | MotionCam Tools is free + first-party; iOS launch expands the base | Listed only RawPreamp / mcraw4vulkan / MotionCamFuse | **Mine** — it changes the strategy materially |
| **Index timing** | 1.05 s for one clip in Python; 10 ms for two in Swift | Said the Python figure was interpreter/DOM overhead, not I/O | **Opus was right** — Swift does 2 clips in 0.01 s |
| **Scope beyond browse** | Not considered | **Verified offload** + **lossless trim to `.mcraw`** as the v1.1 wedge | **Opus.** The best idea in either report |

On the big calls we agree: pure-Swift container parsing, Apache-2.0 only, SQLite/GRDB, no mount in v1,
own render pipeline, DAM-not-NLE scope.

---

## 2. Verified facts

| Claim | Evidence |
|---|---|
| Container is header-indexed; indexing needs no pixel decode | `Container.hpp`, `Decoder.cpp:373-400` |
| Full catalogue of a 4.7 GB clip ≈ 10 ms | Swift prototype: 2 real clips in **0.01 s** |
| 200 clips / 236 GB / 41k frame rows in 0.15 s | APFS-cloned corpus (`cp -c`) |
| 41k frame rows = 3.6 MB; filter query end-to-end 15 ms | `~/.mcvault/scale.db` |
| Frame timestamps are device uptime | `ts0 = 310766582659044` ns ≈ 3.6 d uptime; wall clock only in the filename |
| Fingerprint collapses duplicates | 150 identical copies → **1 group, 176.97 GB reported reclaimable** |
| Reference decoder segfaults on iOS MCRAW | `example.cpp` passes `forwardMatrix1.data()` (null) to `tinydngwriter`; reproduced, fixed, re-verified |
| iOS containers differ structurally | `uniqueCameraModel: "Apple iPhone XS"`, 3840×2160, `rggb`, black 132 / white 1024, **empty** calibration + forward matrices, no `focalLengths` |
| Reference DNG is not display-ready | Poster renders correctly coloured but **dark and unrotated** — no `Orientation` tag, no baseline exposure/curve |
| Cloud stubs cannot be indexed | `blocks=0`, `EDEADLK` on any read (Google Drive File Provider) |
| MotionCam Tools is free and first-party | motioncamapp.com/tools — v2.0 beta, macOS via `fuse-t`, proxy mode, sessions |

Machine facts: `fuse-t` 1.2.9 already installed; `MotionCamFuse.app` (LeonardSander) and
`MotionCamTools.app` present; Swift 6.4.2 / macOS 27 SDK.

---

## 3. The four repositories

| | motioncam-decoder | mcraw-mounter-fuse | RawPreamp | mcraw4vulkan |
|---|---|---|---|---|
| **Author** | Mirsad (format author) | baso53 | LeonardSander | nate808 |
| **License** | **Apache-2.0** | **Apache-2.0** | **GPL-3.0** | **GPL-3.0-or-later** |
| **Lang / real LOC** | C++17, ~1.4k (246k is vendored simde/nlohmann/tinydng/audiofile) | C++17, ~1k | C++/Qt, ~85k | Rust, ~74k |
| **Take** | codec (`RawData*.cpp`) + the format facts | the DNG-per-frame contract | *facts only*: LSM channel order (R, Ge, Go, B), quad-Bayer behaviour, `cfaSize`, calibration sidecars | *facts only*: FSKit/ProjFS adapters, optimizer, decode-ahead caching |
| **Avoid** | `Decoder` class; its `example` as-is | macFUSE for consumers | linking (GPL) | linking (GPL) + MoltenVK tax |

**Licensing decides it.** Apache-2.0 can be linked into a closed or App-Store app; GPL-3.0 cannot. Read
the GPL projects for *facts*, never transcribe their code. Keep the Apache `NOTICE`.

---

## 4. Market reality

- **MotionCam Tools (free, first-party)** — mount, preview, proxy, session. No library, no catalogue, no
  cross-drive search. It answers "open this clip in Resolve", and nothing else.
- **RawPreamp** — a serious DIT tool with a gallery; desktop-file metaphor; GPL; Windows-leaning (ProjFS).
- **mcraw4vulkan** — best decoder engineering, but Linux/Windows-native; macOS through MoltenVK.
- **Kyno** — the UX reference (flat cross-folder drill-down, metadata logging, subclips, verified offload,
  NLE round-trip), now Signiant-owned, on a 1.9 maintenance roadmap, and it does not read MCRAW.

Unclaimed: *"where did all my MCRAW go, which drive is it on, what did I shoot at ISO 3200 with the 69 mm,
and show me frame 40."* That is a DAM, and it is the part that rewards CleanMyMac-grade polish.

Growth signal: MotionCam on the App Store (2026) means iPhone clips arrive on Macs with no cloud/Windows
friction — the natural first audience for a Mac catalogue.

---

## 5. Architecture

```
                    ┌──────────────── MCVault.app (SwiftUI, Developer ID, sandboxed) ────────────────┐
                    │ Library · Drill-down table · Clip viewer · Frame strip · Inspector · Tags     │
                    └───────┬──────────────┬───────────────┬───────────────┬───────────────────────┘
                            │              │               │               │
                    ┌───────▼───────┐ ┌────▼────────┐ ┌────▼────────┐ ┌────▼──────────────┐
                    │ CatalogKit    │ │ IndexerKit  │ │ RenderKit   │ │ MCRAWKit (Swift)  │
                    │ GRDB 7, WAL,  │ │ LocationStore│ │ colour      │ │ ContainerReader   │
                    │ migrator,     │ │ VolumeMonitor│ │ pipeline,   │ │ IndexReader       │
                    │ FTS5, rule→SQL│ │ FSEventsTap  │ │ CFA detect  │ │ FrameMetaScanner  │
                    │               │ │ ScanPipeline │ │ PosterStore │ │ Fingerprint       │
                    └───────▲───────┘ └──────┬───────┘ │ ScrubCache  │ │ (v1.1) Writer→trim│
                            │                │         │ DNGWriter   │ └────────┬──────────┘
                            │         ┌──────▼─────────┴─────────────┘          │ extern "C"
                            │         │  MCRAWCodec (C, Apache-2.0)             │
                            └─────────│  RawData.cpp + RawData_Legacy.cpp       │
                                      │  hardened bounds checks, libFuzzer       │
                                      └─────────────────────────────────────────┘
 Side products sharing MCRAWKit + RenderKit:
   MCVaultThumbnails.appex (QuickLook)   mcvault-probe (CLI: benchmarks + regression oracle)
   (v2) MCVaultFS.appex (native FSKit, macOS 26+)
 Never linked: RawPreamp, mcraw4vulkan (GPL). Only ever "Open in…" targets.
```

**Why the parser is Swift.** The format is ~15 structs (`Container.hpp:23-113`); my Swift parser is ~230
lines and already round-trips real files. Owning it buys: `pread` control, no exceptions crossing a
language boundary, tolerance for missing keys, forward-walk recovery of interrupted recordings, and no
`nlohmann::json` instantiation in the Swift build.

**Why only the codec is C.** `raw::Decode` is `(uint16_t* out, int w, int h, const uint8_t* in, size_t
len) -> size_t` — pure, no `FILE*`, no exceptions, reentrant, safe to run one worker per core. The awkward
`Decoder` wrapper is exactly the part we replace.

**Crash isolation.** I saw a real segfault on a valid file, in the *writer* path, not the codec. With
bounded structs + hardened counts + fuzzing, in-process decode is defensible; if you want belt and braces,
run decode in an XPC service so a malformed file kills a worker instead of the library window. Do not let
this decision delay M1.

---

## 6. Indexing

**Two passes per file.**

*Quick pass* (makes the clip searchable, ~4–5 reads):
1. `pread(0, 64 KiB)` — header + `METADATA` item + container JSON (one read in practice).
2. `pread(EOF-24, 24)` — `BUFFER_INDEX` + `BufferIndex{magic, numOffsets, indexDataOffset}`.
3. `pread(indexDataOffset, 16×N)` — every frame offset and timestamp (12 KB for 749 frames).
4. `pread(frame0.offset, 8)` then a speculative 64 KiB at `offset+8+size` — frame-0 JSON.
5. `pread(lastFrameEnd, min(8 MiB, tail))` — read the tail **in bulk** and walk audio/gyro/accel/OIS
   indexes in memory.

*Frame pass* (per-frame drill-down; background, resumable, priority-ordered): for each frame, read the
8-byte `Item`, then one speculative 64 KiB read for the JSON. Parse with a byte scanner, not
`JSONDecoder`. On `lensShadingMap`, record the byte span, hash it, and `memchr`-skip it — that array is
10–40 KB of floats per frame and is the dominant indexing cost at scale. Store each unique LSM once.

**Sample before scanning everything.** Read frame 0, N/2 and the last frame; if ISO/exposure agree, mark
the clip `sampled_constant` and defer the full pass. Manual exposure is the common MotionCam workflow, so
this makes a large library searchable in minutes.

**The "1.05 s" was Python, not I/O.** My Swift parser does 2 clips in 0.01 s and 200 in 0.15 s. Opus's
read of this was right: interpreter start-up + DOM-parsing three `lensShadingMap` arrays.

**Incremental rescans.** Fast path: `(volumeUUID, relativePath, size, mtime, fileResourceIdentifier)`
unchanged → skip. Identity is the fingerprint (**firstTs ‖ frameCount ‖ fileSize ‖ hash(containerJSON)**),
so a renamed or moved clip relinks instead of duplicating, and the same fingerprint at two paths is a
duplicate — which is exactly the "is it safe to wipe this card?" answer. Don't depend on inodes (exFAT) or
full-file hashes (1–5 s per 4.7 GB locally, minutes on SMB).

**FSEvents** per online location with `kFSEventStreamCreateFlagFileEvents`, 2 s latency, persist
`lastEventId` per `FSEventsCopyUUIDForDevice`; stat-only rescan when device identity is missing. SMB/NFS
sees only *this* Mac's changes → rescan on mount and (throttled) on window focus. Spotlight is a hint, not
a source: use it for onboarding discovery and iCloud-dataless detection only.

**Cloud folders (the trap I measured).** A Google Drive stub reports `blocks=0` and fails every read with
`EDEADLK`. Detection alone is insufficient — set the thread policy
`setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)`
so a race or provider eviction cannot silently download 4.7 GB. Partial reads are not a way out: unless a
provider opts in (and you can't request it), **reading any byte fetches the whole file**. Dataless clips get
a placeholder row — name, size, filename-derived date and focal length — marked `cloud_only`, with an
explicit "Download & index (4.7 GB)" action.

---

## 7. Catalogue

**GRDB 7 over SQLite** (WAL, `DatabasePool`, `ValueObservation`, `DatabaseMigrator`, FTS5). Core Data can't
express the indexes or FTS; SwiftData's `#Predicate` can't compile smart collections. Raw SQLite buys
nothing over GRDB.

**No per-frame rows.** Per clip: one LZFSE struct-of-arrays blob (Δ-timestamps, `iso u16`, `exp_ns u32`,
`focus f16`, `asShotNeutral 3×f16`, dynamic black/white, `lsm_id`, flags — ~30 B/frame before
compression, 5–10 KB per 749-frame clip), plus `frame_run` rows for maximal runs of constant
`(iso, exposure@⅙-stop, focus bucket, lsm_id)`, plus denormalised summaries on `clip`
(`iso_min/max/median`, `exp_*`, `focus_*`, `fps_median/min`, `dropped_frames`, `exposure_mode`).

Tables: `volume` → `location` → `file` (one row per physical file, `UNIQUE(location_id, rel_path)`,
`state ∈ ok/offline/missing/cloud_only/corrupt/recovered`) → `clip` (one row per *recording*,
`fingerprint UNIQUE`), plus `clip_frames`, `frame_run`, `lsm`, `tag`/`clip_tag`, FTS5.

Indexes that make drill-down instant: `(focal_mm, iso_max, shot_at)`, `(width, height, binned, shot_at)`,
`(device_model, camera_id, shot_at)`, `(shot_at)`, `frame_run(iso, clip_id)`, `frame_run(exp_stop_q, clip_id)`,
`file(clip_id)`.

```sql
-- "all clips at ISO > 1600 on the 69 mm, 4K binned"
SELECT c.id FROM clip c
WHERE c.focal_mm = 69 AND c.iso_max > 1600 AND c.width = 3840 AND c.binned = 1
ORDER BY c.shot_at DESC LIMIT 500;
```

Smart collections: a **versioned JSON rule AST** compiled to parameterised SQL through a field whitelist —
never archived `NSPredicate`s, never raw SQL.

**Offline durability is the product.** `state = offline` rows persist, posters live in the library package
(`~/Library/Application Support/MCVault/Library.mcvlibrary/`), and the frame traces render with the drive
unplugged because they come from `clip_frames`, not from the file. Never put a live WAL database in iCloud
Drive. v2: an opt-in `.mcvault/` sidecar index on each external volume so the drive carries its own
catalogue (the NeoFinder/Kyno model) with no sync server.

*Note on the prototype:* it deliberately uses one row per frame and `path` as the key — scaffolding to
prove the parse path quickly. Both are replaced by the blob/run schema and fingerprint above.

---

## 8. Thumbnails

**Measured naive path:** decode frame 0 → DNG (0.43 s for 8.3 MP; 0.68 s including process spawn and
`sips`). Almost all of that is **DNG serialisation and the audio WAV write**, not decoding: decode alone is
**3.6 ms** for a 12.5 MP frame (§16). Works, and it is wrong in three ways I confirmed by looking at the
output:

1. **Sideways.** `sensorOrientation = 90` is metadata; the reference DNG carries no `Orientation` tag.
2. **Dark and flat.** No `BaselineExposure`, no tone curve → underexposed, desaturated thumbnail that does
   not match the phone.
3. **Unbinned quad-Bayer would be worse** — and the reference always writes `CFARepeatPatternDim(2,2)`
   (`example.cpp:87`). On a 4×4 CFA that gives either a coloured checkerboard (2× downscale) or a
   near-monochrome image (≥4×) — plausible-looking, wrong, and therefore the worst failure mode for a
   catalogue.

**The pipeline to build** (~480 px long edge, Accelerate, no Metal needed):
sub-sampled decode → subtract `dynamicBlackLevel` → scale by `dynamicWhiteLevel` → LSM gain (channels
R, Ge, Go, B) → `asShotNeutral` → camera→XYZ → Display P3 → `BaselineExposure` → filmic curve → JPEG q0.8.

**Sub-sampled decode is the real win.** A block's byte length is a pure function of its bit width
(`DecodeBlock` returns `ENCODING_BLOCK_LENGTH[bits]`), and the bit-width table is decoded up front — so you
can prefix-sum block offsets and decode only the strips the thumbnail needs (~1/8 of blocks at 480 px).
Legacy `compressionType 6` falls back to a full decode.

**CFA resolution order:** explicit `cfaSize`/`needRemosaic` → **statistical detection** (adjacent-pixel
correlation inside 2×2 cells vs. across them) → `isBinned` as a last hint. Store `cfa_repeat` + `cfa_source`.
Reason to distrust `isBinned`: my 4080×3060 S25 Ultra clip reports `isBinned: false` and renders as plain
2×2 Bayer.

**Hover-scrub:** a 16-frame sprite sheet at 320 px (~150–250 KB), generated lazily, scrubbed by
`CALayer.contentsRect` — no per-move decode, so it holds at 120 Hz.

**Frame detail:** build the DNG in memory (own writer, ~400 LOC, with `BaselineExposure`, real
illuminants, orientation, LSM as OpcodeList2 GainMap) and hand it to `CIRAWFilter` — Apple's demosaic,
exposure and WB controls for free, no disk writes. The same writer serves "Export DNG sequence".

**QuickLook extension** as a v1.x side product: Finder thumbnails for `.mcraw` are free marketing. Declare
an *imported* UTI. Don't route the app through it (no control over frame or colour, no batching, system cache).

**Cache placement:** posters are **durable** in the library package; only regenerable scrub sprites and
mid-res previews go to `~/Library/Caches`, under an LRU budget with a `cache_entry` table.

---

## 9. Mounting

| Option | Install | Verdict |
|---|---|---|
| macFUSE kext | Reduced Security boot policy, kext approval, reboot | **Dead** for a consumer app |
| macFUSE 5 FSKit backend (mcraw4vulkan's route) | Separate pkg + Settings toggle; licence restricts bundling | Prototype only |
| fuse-t (NFS loopback) | Separate install, no kext | Viable fallback — **but MotionCam Tools already ships it** |
| Own NFS server | None | Weeks of protocol work. Trap for a solo dev |
| File Provider | None, MAS-friendly | **Wrong semantics**: each opened item is materialised — 749 × 24 MB ≈ 18 GB per clip |
| **Native FSKit `.appex`** | One Settings toggle, all Swift, no third party | **Recommended if/when a mount is needed (v2, macOS 26+)** |

Engineering rules for any mount: `getattr` must never decode (fixed-size DNG layout per clip), directory
listing from the in-memory index, decode-ahead 8 frames with parallel workers, ~1 GB LRU of finished DNGs.
4K24 raw ≈ 600 MB/s — real-time playback will be marginal even done well.

**The verified mount chain (walked end to end on this machine).** Four gates, in this order — the first
two are the ones that actually stop you:

1. **macFUSE must be exactly 5.4.0.** `supported_release()` is an equality check. 5.5.0 is refused
   outright even though it installs cleanly. Install `macfuse-5.4.0.dmg` by hand (the Homebrew cask
   ships 5.5.0 with `auto_updates`, so `brew upgrade` re-breaks it — `brew pin macfuse`).
2. **The FS module must be registered *and* enabled.** macFUSE 5.x is a filesystem bundle, not a kext:
   `/Library/Filesystems/macfuse.fs/Contents/Resources/macfuse.app/Contents/Extensions/` contains
   `io.macfuse.app.fsmodule.macfuse.appex` and `…-local.appex`. Registration is visible via
   `pluginkit -m -p com.apple.fskit.fsmodule`; a `+` prefix means enabled. `systemextensionsctl list`
   does **not** list FSKit modules — using it as the readiness check gives a false negative.
3. **The privileged launch daemon must be restarted.** `io.macfuse.app.launchservice.daemon` caches the
   module list at start; enabling after install leaves it reporting
   `File system extension io.macfuse.app.fsmodule.macfuse-local not found`, which surfaces from mcraw4vulkan
   as `FUSE3 startup ended before ready`. It is root-owned, so **a reboot is the fix**.
4. **Then** `mcraw4vulkan dng <clip>` succeeds and mounts per-clip directories under `~/mcraw4vulkan`.

**Verified end to end on macOS 27.0 / macFUSE 5.4.0 / mcraw4vulkan 0.9.7:**

| Measure | Result |
|---|---|
| Mount a 749-frame clip | **2.3 s** → 749 DNGs + one WAV in `~/mcraw4vulkan/<stem>__<hash>/` |
| `stat` the whole directory (750 entries, what Resolve does) | 0.79 s |
| Read one frame on demand (frames 0 / 300 / 700) | 0.04 / 0.07 / 0.06 s |
| Frame payload | 16 MB, 3840×2160, 16-bit — geometry matches the container |
| Orientation | upright, without us applying `sensorOrientation` |

Two module names matter: **macFUSE** (`…fsmodule.macfuse`) and **macFUSE (local)**
(`…fsmodule.macfuse-local`). mcraw4vulkan mounts into the home directory, so it needs the **local** one —
enabling only the first produces `File system extension … not enabled` while `pluginkit` still shows `+`.

**`mcraw4vulkan dng` is a foreground server.** It stays running for as long as the volume is mounted.
Waiting for it to exit reads as a hang, and terminating it leaves a wedged mount that blocks `ls`, `mount`
and `umount` until the FS module host is killed or the machine is restarted. The correct contract is
launch-detached → poll for the mount directory → hand back the process; unmount via `dng unmount <clip>`,
with `dng unmount all` as the documented recovery when a stale record makes the per-file call refuse.

Failure signatures worth recognising, because they mean different things:

| Message | Means |
|---|---|
| `requires macFUSE 5.4.0` | gate 1 — wrong macFUSE version |
| `File system extension … not found` | gate 3 — daemon cache stale, or module not enabled |
| `FUSE3 startup ended before ready` | mcraw4vulkan's summary of any FUSE-level failure |
| `Resource deadlock avoided` | dataless cloud stub, unrelated to FUSE |

**v1 instead:** "Export DNG sequence…" (own writer, parallel, ranged), "Open in MotionCam Tools /
RawPreamp / mcraw4vulkan" shown only when installed. Honest, frictionless, zero maintenance.

**Verified on this machine — and the earlier conclusion was too quick.** mcraw4vulkan is the **primary**
mount engine, because it is the only one with an integration contract: `dng`, `dng unmount`,
`--mountpoint`, meaningful exit codes, and a documented "mounting failure leaves the app usable".
MotionCam Tools is the **fallback**: it is a Qt app with no CLI, no URL scheme and no AppleScript
dictionary, so all we can do is `open -a` it — no mountpoint, no unmount verb, no exit status.

What actually failed here was a *version pin*, not a capability gap. `supported_release()` in
`mcraw4vulkan-core/src/macfuse_location.rs` is `release == Some("5.4.0")`, an exact-match gate, and this
machine has **macFUSE 5.5.0** installed and signed. No 5.x other than 5.4.0 will pass, whatever else is
configured. So: install macFUSE **5.4.0** and enable its File System Extension to use mcraw4vulkan's
mount; until then MotionCam Tools mounts via `fuse-t` (1.2.9, no kernel extension) and the CLI says exactly
which of the two declined and why (`mcindex engines`).

---

## 10. Drill-down

```
Sidebar                    Content                       Detail
───────                    ───────                       ──────
Library                 →  Clip grid / list           →  Clip viewer
  Recent, Flagged          poster + hover-scrub,        ├─ Frame strip (12–24 adaptive tiles)
Locations                   badges: offline, 4K,         ├─ Trace lanes: ISO · shutter · focus ·
  ● Samsung T7 (online)     binned, VFR, recovered       │   WB · Δt · drops
  ○ NAS (offline)                                       └─ Inspector: container + frame tabs,
Collections / Smart                                        every value ⌘-clickable
Tags                       Facet bar: Device · Lens · ISO · Shutter · Res · Binned · FPS · Date
```

- **Never instantiate 749 tiles.** Tile count = `floor(stripWidth / tileWidth)` (12–24); tile *i* shows
  frame `round(i×(N-1)/(T-1))`. Zoom narrows the range; decode on demand from a ~200-frame LRU keyed
  `(fingerprint, frame)`, cancelled when tiles scroll away.
- **Traces with SwiftUI `Canvas`**, not Swift Charts — 749 × 6 series is trivial for Canvas and Charts adds
  per-mark layout overhead that stutters under hover. Mark run boundaries as ticks; dropped frames
  (Δt > 1.5 × median) in red.
- **"Find similar" is explicit, editable facet matching**, not embeddings: a popover pre-filled from the
  current frame (device ✓ lens ✓ ISO ±⅓ stop ✓ shutter ±⅓ ✓ res ✓) that can be saved as a smart collection.
  Frame-level results are a list of clips with the matching `frame_run` ranges highlighted.
- Everything in the sidebar/traces/inspector works **offline**; only new frame *images* need the file.

---

## 11. Scope

| Kyno feature | v1 | Why |
|---|---|---|
| Fast browse, drill-down, offline catalogue | **Core** | Nothing exists for MCRAW |
| Metadata facets/sort/FTS | **Core** | Per-frame metadata nobody surfaces |
| Tags, ratings, flags, collections, smart collections | **Table stakes** | DAM basics |
| **Verified offload** (hash + duplicate detection) | **v1** | "Is it safe to wipe this card?" is the real question; 4.7 GB per 31 s |
| Lossless trim to a new `.mcraw` | **v1.1 — the wedge** | Copy BUFFER+METADATA pairs in range + audio/gyro slices, rebuild indexes. 4.7 GB → 300 MB. Nobody else does it |
| Range export to DNG sequence | **v1** | Same writer as the frame view |
| Transcoding (ProRes/H.265) | **Trap** | Requires the full colour science RawPreamp/mcraw4vulkan have years in; you'd lose the comparison |
| NLE XML round-trip | **Trap** | No NLE reads MCRAW; you'd be managing DNG folders |
| Virtual mount | v2 at most | Already covered, free, by first-party tools |
| Gyroflow export | No | mcraw4vulkan does it |

Also out: grading, proxies, cloud sync of the catalogue, Windows, AI tagging, `.mcpro`/MCPH support.

---

## 12. Phased plan

| # | Milestone | Done when (verifiable) | Est. |
|---|---|---|---|
| **M0** | **Corpus + fixtures.** 20–50 clips: S25U all lenses, binned + unbinned, older "unknown device", one truncated, one >4 GB, one with gyro. Golden dumps from `motioncam-decoder/example` | manifest committed; per-frame JSON sizes and tail-item counts recorded; every field optional | 1 wk |
| **M1** | **`MCRAWKit` + `mcvault-probe`.** Quick pass, frame pass, forward-walk recovery, fingerprint, LSM skip-scan; hardened C codec + `mcv_decode_subsampled` | Probe scalars match golden dumps on the whole corpus; truncated file recovered; libFuzzer clean 1 h; timings on NVMe / USB SSD / SMB | 3 wk |
| **M2** | **`CatalogKit` + `IndexerKit`.** GRDB schema, bookmarks, volume online/offline, per-volume IO gates, FSEvents, dataless iopolicy | 10k-file library (clones) indexes on external SSD; unplug mid-scan → resumes, no duplicates; rename keeps tags; iCloud stub downloads **zero bytes** | 3 wk |
| **M3** | **Posters + grid.** Colour pipeline, CFA detection, durable poster store, SwiftUI grid, hover sprites | 10k-clip grid at 120 Hz; offline drive still shows posters; quad clip matches RawPreamp's colour | 3 wk |
| **M4** | **Drill-down.** Facets, clip detail + traces + adaptive strip, inspector, find-similar, smart collections, tags, FTS | Listed queries <100 ms at a synthetic 1M-clip catalogue; traces render unplugged | 3 wk |
| **M5** | Offload + DNG export + "Open in…" + QuickLook + notarised Developer ID build | Resolve imports an exported sequence with correct WB/orientation | 3 wk |
| **M6** | Lossless trim | Trimmed file opens identically in all three decoders; audio in sync | 2–3 wk |

**~13 weeks part-time to demoable (M0–M4).** Phase 0 is already done, and roughly half of M1 exists as the
prototype below.

---

## 13. Risks

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| **Market too small** | High | Fatal commercially | Validate with a free QuickLook extension + probe CLI before M4; lean on the iOS expansion |
| Malformed/truncated files crash the C codec | High without hardening | High | Bounds checks at the four unvalidated sites; fuzzing in M1; optional XPC isolation |
| Per-frame JSON (LSM) makes the frame pass I/O-heavy | Medium | Medium | Sampled-constant shortcut; lazy, priority-ordered frame pass |
| Format drift (v4, new item types, multi-segment) | Medium | High | Store raw container JSON; skip unknown items by size; "unsupported" state; version-gate strictly |
| Quad-Bayer misdetection → wrong-colour posters | Medium | Medium (trust) | Three-signal resolution + user override + poster regeneration |
| Cloud provider materialises whole files | High | High (surprise 4.7 GB) | `SF_DATALESS` + `IOPOL_MATERIALIZE_DATALESS_FILES_OFF`; explicit download action |
| exFAT/cross-machine drives defeat inode identity | High | Medium | Content fingerprint; stat-rescan fallback |
| GPL contamination by copying snippets | Low if disciplined | High | Facts only from GPL repos; code from Apache only; NOTICE retained |
| Scope creep into an NLE | Medium | Medium | The §11 list, enforced |

---

## 14. What exists now

```
~/Developer/MCVault
  Package.swift
  Sources/MCRAWCore/MCRAWContainer.swift   container v3 parse + fingerprint
  Sources/MCRAWCore/Catalog.swift          SQLite catalogue, upsert, drill-down + duplicates
  Sources/MCRAWCore/Scanner.swift          walk, bounded-parallel index, volume naming
  Sources/mcindex/main.swift               scan | list | stats | frames | dups | thumbs
  Tests/MCRAWCoreTests/                    6 tests, all green (incl. real-file round-trip)
  research/mcraw_probe.py                  independent Python cross-check of the format
  research/opus-assessment.md              the independent Opus 5.5 report
  research/motioncam-decoder/example.cpp   contains the iOS segfault fix
  docs/ASSESSMENT.md                       this document
```

Verified output on real files:

```
$ mcindex scan ~/Desktop/Clipbait ~/…/Airdrop
Indexed 2 clip(s) in 0.01s
  FAILED …69mm.mcraw: Code=256 "Resource deadlock avoided"    ← dataless cloud stub, correctly refused

$ mcindex stats
clips 2 · frames 954 · 6.23 GB · 13 Sep 2026 → 19 Sep 2026
device: sm-s938b 1, unknown 1      resolution: 4080×3060, 3840×2160      lens: 23.2mm 1

$ mcindex dups          (on a 151-clip clone corpus)
1 duplicate group(s): 150 copies · fingerprint 310766582659044-205-1179811871-c278f2011e8b0e2e
Reclaimable by keeping one copy each: 175.79 GB
```

---

## 15. Decisions I need from you

1. **Breadth vs. depth.** Full DAM (M0–M6, ~4 months part-time) or "excellent for my own library" first
   (M0–M4, ~10 weeks)? The plan is the same; only the stopping point moves.
2. **Distribution.** Developer ID + notarised, sandboxed (my recommendation — keeps the App Store open and
   nothing in v1 needs to leave the sandbox) vs. Mac App Store first.
3. **Mount:** confirm v1 ships "Export DNG sequence" + "Open in…", no mount. (MotionCam Tools already
   mounts for free.)
4. **Trim:** is lossless trim the differentiator you want to lead with? It is the most defensible feature in
   either report, and it is also the most work.
5. **Do you shoot unbinned?** If yes, CFA detection moves into M3 as a launch requirement.
6. **Name/branding:** keep `MCVault`, or align with the Nocturnal Sun / Crystal family?

---

## 15b. Real corpus: /Volumes/RAAJ (measured)

The first real library, indexed in **0.32 s** with zero failures:

| | |
|---|---|
| Clips / size | **454 / 736.8 GB** (451 on RAAJ, 2 on the boot disk, 1 aborted) |
| Frames | 100,000 across 454 clips (per-clip counts cross-check against the frame table) |
| Devices | sm-s938b ×373, iPhone11,2 tele ×38, motorola edge 50 pro ×33, pixel 4a ×6, cph2573 ×2, unknown ×1 |
| Resolutions | 12 distinct, 3840×2160 → 2668×2000 |
| CFA phases | grbg 318, gbrg 83, rggb 52 |
| Lenses | 117 mm ×252, 23 mm ×55, 63 mm ×44, 26 mm ×43, 69 mm ×27, 14 mm ×20, … |
| ISO | 12 – 7232 |
| Rate | 23.95 – 30.03 fps (VFR present) |
| App versions | 3.0.54 → 5.0.9, eight of them |
| Dates | Dec 2025 → Nov 2026 |

Two things this corpus taught us that no synthetic data would:

1. **Aborted recordings exist and are valid containers.** One file is 2.2 KB: header, metadata and an index
   declaring **zero frames**. The parser rejected it as "truncated"; it now parses as a clip with no frames
   (and a test covers it). 52 further `.mcraw` files on the drive are AppleDouble `._*` junk, correctly skipped.
2. **Orientation is per-clip, and no metadata field predicts it.** `sensorOrientation` (container) and
   `orientation` (per-frame JSON) disagree with each other, and identical values occur on clips that need
   different rotations — sensor 90 appears on clips needing 0°, 90° and 180°, and sensor 270 on one needing 0°.
   Clips are stored rotated relative to display, so a poster needs a transform only a human can settle.
   Confirmed by review, one device at a time, on a 2×2 sheet labelled by position:

   | Device group | Clips | Rotation |
   |---|---|---|
   | `sm-s938b` (Galaxy S25 Ultra) | 373 | 90° CW |
   | `iPhone11,2 back telephoto` | 38 | 0° |
   | `motorola edge 50 pro` | 33 | 0° |
   | `pixel 4a` | 6 | 180° (least certain) |
   | `cph2573` | 2 | 90° CW |
   | `unknown` (Desktop 26mm) | 1 | 0° |

   Two lessons worth more than the table. **A four-column sheet invites column miscounting** — the first
   attempt produced answers that were uniformly wrong, and the assistant shipped 453 posters rotated the wrong
   way on the strength of it. A 2×2 with cells badged A/B/C/D and the rotation spelled out per letter got it
   right first time. And **a vision model cannot adjudicate rotation**: it read correct 90° posters as "rotated
   90° CCW" on two separate passes, once contradicting the human who had just confirmed them. Verify the
   pipeline numerically instead — render the frame at every rotation with the poster's own filter chain and
   compare with `ssim`; the applied one scores 1.000 against a difference of 0.

   The model that follows: **device rules are a prior, the clip is the truth.** `clips.rotation_override`
   holds a per-clip correction (`mcindex rotate <id> <deg>`), which wins over `research/orientation-rules.json`.
   Confirmed values live in the catalogue, not in code, so a disagreement is a one-row fix.

## 16. Addendum — "mcraw4vulkan as the primary pipeline", and the private-use phase

### What was actually measured

Same machine (M-series, 10 cores, 64 GB), same clips:

| Path | Result |
|---|---|
| Apache CPU codec, **decode only** (no demosaic, no DNG) | **3.6 ms/frame** at 4080×3060 → **278 fps on one core** |
| … same, 10 threads | 0.6 ms/frame → **1583 fps** aggregate |
| mcraw4vulkan GPU, **its own optimizer** | Display **145–249 fps** (two runs: 145–174 and 177–249), PIPE **151–171 fps** at 3840×2160. Treat these as a band — run-to-run spread is ~20%, so quote the range, not a point |
| mcraw4vulkan `pipe --gpu` vs `--cpu`, 205 frames | **9.3 s vs 7.9 s** — both writing 15.3 GB to a RAM disk (4.67 GB/s baseline), so both were I/O-bound and the GPU did not win |
| mcraw4vulkan `dng` mount | **refused** — exact-match gate on macFUSE 5.4.0; this machine has 5.5.0 |
| MotionCam Tools mount | works — `fuse-t` 1.2.9 already present (fallback path) |

Two corrections to my earlier numbers: the "0.43 s per poster" was **DNG serialisation plus the audio WAV**,
not decoding (decode is 3.6 ms), and the "10 ms for 2 clips" figure was right but flattering — it was warm
cache.

### So is it the primary pipeline?

**Partly right — and right for a more specific reason than "faster".** The bottleneck depends on where the
pixels go:

- **Pixels stay on the GPU** (interactive display, scrubbing, playback): mcraw4vulkan is the best engine
  available, comfortably above real time (145–249 fps at 4K across runs). Readback never happens,
  MoltenVK's overhead is amortised, and that is
  exactly the experience that makes it feel vastly better than a cached-CPU viewer.
- **Pixels must come back to the CPU** (poster JPEGs, metadata-driven thumbnails, DNG export): the GPU has
  to hand 25 MB back per frame, and the CPU codec already runs at 3.6 ms/frame. There is nothing to win,
  and a MoltenVK process to gain.

So the answer is not one primary pipeline — it is **provider selection per sink**, which is now
implemented: `Sources/MCRAWCore/DecodeProvider.swift` and `mcindex engines | play | mount`.

```
                    ┌──────────────┐
   interactive ────►│ mcraw4vulkan │  display --gpu        (best viewer, 145–249 fps)
   scrubbing        └──────────────┘
                    ┌──────────────┐
   batch posters ──►│ CPU codec    │  in-process, Apache   (3.6 ms/frame, no readback)
   inspection       └──────────────┘
                    ┌──────────────┐
   DNG mount ──────►│ MotionCam    │  fuse-t, works today
                    │ Tools        │  (mcraw4vulkan also, if macFUSE 5.4 is installed)
                    └──────────────┘
```

```
$ mcindex engines
  mcraw4vulkan      available   sinks: display
  MotionCam Tools   available   sinks: display, mount
  built-in: in-process Apache CPU codec (always available) — batch posters, inspection, export
```

Engine choice is data, not architecture: providers declare which sinks they serve, the app picks the best
available one, and falls back to the built-in codec. Swapping mcraw4vulkan in or out changes no call site.

### The private-use phase changes the constraints

You are right that signing is not needed yet, and that changes three of my earlier premises:

| Constraint | Shipping an app | Building for yourself |
|---|---|---|
| App Sandbox / security-scoped bookmarks | Required, and shapes the whole file layer | **Off.** Plain paths, arbitrary volumes, spawn anything |
| Notarisation / Developer ID | Required | Not needed (right-click Open, or `xattr -d com.apple.quarantine`) |
| Mac App Store review | Would block mounts and kexts | Irrelevant |
| GPL-3.0 engines | Would force MCVault to GPL | **Fine — GPL obligations attach to distribution, not private use.** Use RawPreamp and mcraw4vulkan freely |

Two things I would still keep, because they cost nothing now and are expensive to retrofit:

1. **Call GPL engines as separate processes, never as linked libraries.** Not for legal reasons today — for
   the day you do want to publish. A process boundary is also crash isolation, which this decoder has
   already justified once.
2. **Keep file access behind a small protocol** (`ClipLocator`: resolve bookmark *or* path). Under sandbox
   that becomes bookmarks; today it is `FileManager`. One file changes, not the app.

The rest of the licensing section still applies the moment you ship: Apache for anything linked in, GPL
only across a process boundary, and keep the `NOTICE`.

### What this changes in the plan

- **M1** shrinks: the CPU codec is only needed for batch work, and its performance is no longer a risk.
  The sub-sampled `mcv_decode_subsampled` optimisation drops from "essential" to "nice, later" — 3.6 ms of
  decode is not what makes posters slow.
- **M3** (posters) gets cheaper and simpler: CPU decode + Accelerate demosaic, no GPU context.
- **A viewer can exist in week one**, by delegating to `mcraw4vulkan display`, before any of our own
  rendering is built. That is the fastest route to an app you actually want to use, and it exercises the
  provider seam under real use.
- **M5's "Open in…"** is already implemented as `mcindex play`.
