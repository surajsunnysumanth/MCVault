# Develop: built-in colour grading — plan

Draft, 11 December 2026. Status: for the owner's review. Nothing here is built yet. Spikes S1–S4 ran on
11 December; results are in [reports/develop-spikes-2026-12-11.md](../reports/develop-spikes-2026-12-11.md)
and are folded in below (marked **Spike result**).

## Goal

A **Develop** mode, like Lightroom's: select a few clips, switch to Develop, adjust a handful of plain-language
sliders, see the result live, copy the settings to the other clips, and export finished movies. It is aimed at
people who would never open Resolve. It is not trying to replace Resolve, and the Resolve handoff stays as it is.

v1 controls: **White balance** (temperature, tint), **Exposure**, **Contrast**, **Highlights**, **Shadows**,
**Highlight reconstruction**, **Look** (a LUT from the Look Library) and **Export**.

> **Spike result:** highlight reconstruction becomes **Clipped highlights: neutralise**, a correction that
> stops clipped areas going magenta. It does not recover detail; see S2.

---

## 1. What the assessment found

### 1.1 What the picture is made from

- RAW clips are decoded by `mcraw4vulkan pipe`, which writes **TV-range BT.2020 / Apple Log, 4:4:4 at 12 bits**
  (`pipe_contract.rs`). Demosaic, as-shot white balance (forward matrix, `StrictMotionCamForwardMatrixColorV2`)
  and vignette correction all happen **inside the engine**.
- The engine has **no exposure or white-balance flags**. Its contract fixes exposure at unity
  (`unity-no-extra-exposure-v1`, applied in scene-linear BT.2020 before the Apple Log encode). So MCVault can
  only grade **the Apple Log the engine delivers**. It cannot re-develop the raw through that path.
- The only route to the raw Bayer data is `mcraw4vulkan dng`, a **macFUSE mount**. It is pinned to one exact
  macFUSE version, takes about 2.3 s per clip to mount, and serves files, not a stream. `RawProxyBaker` and
  `DNGExport` already use it.

### 1.2 What can be reused

| Piece | Where | How the grade uses it |
|---|---|---|
| Live GPU preview, about 39 fps at 4000×3000 | `MetalFrameRenderer`, `LiveFrameSource` (Metal is the default) | The Develop viewer, unchanged |
| A look swap mid-playback with no decoder restart | `MetalFrameRenderer.setLook(table:analytic:)` | Every slider move swaps in a freshly built grade table |
| Standard look maths (Apple Log → linear → 709 → 2.4/1.961) | `StandardLook`, `AppleLog` | The output transform when no LUT is chosen |
| Rule that one cube feeds both renderers, never maths in the shader | `LookLibrary.preparedCube`, renderer header | The grade is baked into the same kind of derived cube |
| Apple Log user LUTs, input space checked | `LookLibrary`, `CubeFile`, `LookTableCache` | The Look control |
| Highlight shoulder maths | `HighlightRecovery` | Starting point for the Highlights tone |
| `AVAssetWriter` ProRes/HEVC writing | `RawProxyBaker` | The export writer, with no ffmpeg dependency |
| Clip audio sidecar from the pipe | `ClipAudio` | Export audio |
| Batch jobs with progress and Stop | `ActivityDock`, `TransferMeter` | The export queue |

The whole of v1 can be built from these. The engine needs no changes and no new dependency is added.

### 1.3 Two facts that limit what v1 can promise

1. **There is little highlight headroom to recover in this library.** In November the highlight-recovery
   presets were removed (`b774c87`). Six sampled clips peaked at 1.0–1.25 in linear, about a third of a stop
   above display white, so the control made no visible difference. Rolling highlights off on the Apple Log
   output cannot bring back what the sensor clipped. Real **reconstruction**, which rebuilds a clipped channel
   from the channels that did not clip, needs the camera-space signal. §4 describes a spike for that.
2. **White balance on Apple Log comes after the camera matrix.** A temperature and tint shift in linear
   BT.2020 (chromatic adaptation) is accurate for moderate corrections. Large corrections, such as fixing a
   tungsten shot recorded at a daylight setting, will look less clean than a raw re-develop. Spike S4 measures
   how much.

Both are acceptable for the target user, but the UI must not promise more than this.

### 1.4 What v1 deliberately leaves out

- **Grading through the raw DNG path** (Core Image RAW on the mount). It gives true raw WB and Apple's own
  highlight recovery, but it brings back the macFUSE dependency, costs a mount per clip, and probably cannot play
  4K in real time. It is noted under Later for stills and hero frames.
- **Local adjustments** (masks, clarity, local Highlights/Shadows in the Lightroom style). Local tone mapping
  flickers and halos on video. In v1 every control is a per-pixel function, which is also what lets it be baked
  into a cube.

---

## 2. Design

### 2.1 The grade is a function of Apple Log, baked into a cube

Every v1 control is a pointwise colour operation, so the whole grade, including the output transform and an
optional LUT, compiles into **one 3D table** keyed by Apple Log R'G'B'. This follows the rule the renderers
already obey: preview and export read the same table, so they cannot drift apart.

Order of operations, per cube node:

```
Apple Log R'G'B'
 → scene linear BT.2020                     (AppleLog.toLinear)
 → white balance                            (raw re-develop: M(target) · M(as shot)⁻¹ from the container profile)
 → exposure                                 (× 2^EV)
 → neutralise clipped highlights           (camera-space clip weight → blend to neutral; S2)
 → tone, in log space around 18% grey:      contrast (pivot 0.18), highlights, shadows (soft curve segments)
 → back to Apple Log
 → output:  Look (user LUT, Apple Log in, with strength 0–100%)   or   StandardLook (CST to Rec.709-A)
```

- The grade's output is **Apple Log again**, so any Apple Log LUT from the Look Library works after it,
  the way Lightroom's Basic panel runs before a profile.
- **Look strength** (a mix with the standard look) is cheap to add and very useful to non-technical users,
  because most LUTs are too strong.
- **Slider latency:** a 33³ table is about 36k evaluations, which should build in a few milliseconds. It is
  built while a slider is being dragged, and a 65³ table replaces it when the slider is released and for
  export. Spike S1 measures this.
- **Identity guarantee:** a default grade with no Look must reproduce today's standard look cube to
  ≤ 1/255. This is the main golden test, so opening Develop never changes how a clip looks.

### 2.2 Data model

```swift
public struct Grade: Codable, Equatable, Sendable {
    var version = 1
    var temperature: Double?      // Kelvin, absolute (DNG definition, as Lightroom shows it); nil = as shot
    var tint: Double?             // DNG tint; nil = as shot
    var exposure: Double = 0      // stops, −4…+4
    var contrast: Double = 0      // −100…+100
    var highlights: Double = 0    // −100…+100
    var shadows: Double = 0       // −100…+100
    var neutraliseClipped: Double = 1 // 0…1; applied whenever the grade lowers highlights (S2)
    var lookID: String?           // UserLook.id (sha256); nil = Standard
    var lookStrength: Double = 1
}
```

- Stored in a new catalogue table, `grades(fingerprint TEXT PRIMARY KEY, payload TEXT, updated_at)`.
  It is keyed by the **content fingerprint**, so copies of one recording share a grade and a move or re-index
  keeps it (decided, D2).
- **Presets** live as JSON in `~/.mcvault/grades/`, next to the looks.
- Undo and redo during a session are an in-memory stack per clip. Lightroom's persistent History panel is not
  in v1.

### 2.3 Develop mode UI

- **Entry:** a `Library | Develop` switch in the toolbar, plus a shortcut (`D` and `G`, as in Lightroom).
  Develop opens on the current selection. With nothing selected it opens on the focused clip.
- **Layout:** the same window. The large viewer takes the browser's place, a **filmstrip** of the selected
  clips runs underneath, and the inspector becomes the **Develop panel**. The sidebar collapses.
- **Develop panel**, top to bottom:
  - a histogram (luma plus RGB), computed on the GPU from the displayed frame;
  - **White balance:** Temp and Tint, an *Auto* button, and later an eyedropper ("click something grey").
    S4 caps the useful range at about ±500 K cleanly and +1500 K acceptably. Cooling a warm shot by more than
    about 1000 K gets a hint that it needs the raw route. The Kelvin scale is calibrated from the clip's matrices;
  - **Light:** Exposure, Contrast, Highlights, Shadows;
  - **Clipped highlights:** a *Neutralise* switch, on by default whenever Exposure or Highlights pull
    down (S2: without it a clipped sky turns magenta);
  - **Look:** a menu of Look Library entries plus Strength;
  - footer: Reset, Copy, Paste, **Sync to selected**, Save preset.
- **Interaction:** double-click a slider to reset it; `\` toggles before and after; `[` and `]` step through
  the filmstrip. Plain labels, with no "lift/gamma/gain" or "CST" in the UI.
- Graded clips get a small badge in the grid and the list, so the Library shows what has been developed.

### 2.4 Export

- An **Export…** sheet from Develop or the Library selection, with three presets in plain words:
  - **Share:** HEVC 10-bit, Rec.709, for YouTube, Instagram or messaging;
  - **Edit:** ProRes 422 HQ, Rec.709, for Final Cut or Premiere;
  - **Archive grade:** ProRes 4444, Rec.709, full quality.
- Options are resolution (Original / 4K / 1080p), destination folder and file naming. The defaults are
  `<stem>_graded.mov`, and an existing file is never overwritten.
- **Pipeline:** `mcraw4vulkan pipe` → `MetalFrameRenderer` with the 65³ grade cube, rendering into a
  **16-bit** target (a new output format; today's target is 8-bit BGRA for display) → `AVAssetWriter` through
  VideoToolbox, with the clip's audio WAV muxed in. Rotation is baked in, as for proxies. No ffmpeg.
- **Queue:** jobs run in `ActivityDock` with progress, ETA and Stop. A stopped job removes its partial file.
- A small sidecar JSON with each export records the grade and app version that produced it, so an export can be
  explained later.

### 2.5 What does not change

- **Resolve handoff stays ungraded** (decided, D3). Resolve users grade in Resolve, and a baked
  grade would make the original and its proxy disagree.
- **Proxies stay ungraded**, for the same reason.
- The 0.5.0 promise that "a look you are auditioning is never baked into the footage" still holds: Develop
  never writes to the source, and only an Export writes a new file.

---

## 3. Phases

Each phase ends with something verifiable without launching the app, using `mcindex` and offscreen snapshots,
per the standing rule.

| Phase | Delivers | Proof |
|---|---|---|
| **0. Spikes** (§4) | Measurements that settle WB range, reconstruction and export speed | Numbers in `docs/reports/` |
| **1. Grade core** (MCRAWCore) | `Grade`, `GradePipeline.evaluate`, `GradeCube.build(grade:look:size:)`, the `grades` table | Unit tests: identity ≤ 1/255 against the standard cube; each slider monotonic; Look at 100% equals the derived look cube; round-trip storage |
| | **Done 11 December:** `CameraColour` (port of the decoder's white solve), `Grade`, `GradePipeline`, `GradeCube`, `Catalog` grades | 28 new tests, full suite green (399). Release build: 33³ in 3.1 ms, 65³ in 15.9 ms |
| **2. `mcindex grade`** | Render a graded still or short MOV from the CLI | Before/after stills from the `20260101` demo footage |
| **2b. DirectLog path** (D4) | AVFoundation frames into the grade cube, export via `AVAssetReader`, clipped-highlight check | Identity against today's DirectLog preview; export throughput; plateau measurement on DirectLog clips |
| | **Done 19 December (test build):** DirectLog in LogC3, V-Log and Apple Log (D4 revised below), in the viewer, inline preview, graded posters, copy and paste, and export. ffmpeg decodes to 16-bit G, B, R planes, not AVFoundation, because MotionCam also records CineForm and APV; `MetalFrameRenderer` takes those planes, so player, scrubbing and export are the RAW ones. Grades are stored under the file's name and size | Demo frames re-encoded as LogC3 ProRes and graded both ways: 44 dB per pixel, 51–52 dB over 8×8 blocks against the RAW render. 4K export 35 fps HEVC, 37 fps ProRes 422 HQ. Frame-exact seeks. **Not yet run on a file recorded by the phone** |
| **3. Develop mode** | Toolbar switch, viewer, filmstrip, panel, before/after, copy/paste/sync, presets | Offscreen snapshot of Develop with a known grade; the pixel under the viewer matches `mcindex grade` |
| **4. Export** | Export sheet, 16-bit render target, `AVAssetWriter` writer, queue | Exported file's frame N equals `mcindex grade` frame N within 1/255 (8-bit) or 2/1023 (10-bit); audio length matches; Stop leaves no partial file |
| | **Done 12 December (test build):** Develop in the expanded player (owner's call, in place of D6's separate mode); Whites, Blacks, Saturation, Vibrance; tone controls zoned on screen lightness; graded DNG stills (white balance and exposure as raw tags, the rest as Camera Raw settings); copy and paste of grades with undo; GRADED badges; graded export (Share / Edit / Archive, Original / 4K / 1080p) from the expanded player or a library selection, queued one clip at a time with Stop | Export faster than real time at 3648×2736 (25 fps ProRes and HEVC); 8×8 block means of exported frames within 1/255 of the preview (ProRes 4444 mean 0.4, max 1.0; HEVC 1080p mean 0.8); per-pixel scatter is codec noise, plus 4:2:2 / 4:2:0 colour at sharp edges; sound muxed (PCM for ProRes, AAC for Share) |
| | **Also 12 December (test build):** raw base: new grades start from the standard look with a highlight shoulder (display white at Apple Log's ceiling) instead of Resolve's clip at 2.5 stops over grey, clipped colour neutralised at rest; grades stored earlier keep the standard base, and a Base switch picks either. Highlights, Shadows and a new Clarity are regional: a GPU stage ahead of the cube reads each pixel's neighbourhood (block-averaged log2 luminance, blurred σ ≈ 2% of the frame) and falls back to the pixel across hard edges; preview, export and graded posters all run it. Expanded viewer for every media type with ‹ › stepping and 100–400% zoom; graded thumbnails | Pure-white pixels at rest: 5.3% → 0.004% (165027), 1.7% → 0.15% (181716); midtones identical to Standard below the knee. Flat areas: regional = global curve within 2/255 on the GPU; no halo at a −4/+2 stop edge. Clarity +60: local contrast +15% (dusk) to +38% (daylight). Export with the regional stage: 8×8 block means within 1/255 of the preview, 20 fps at 3648×2736 ProRes 4444 |
| **5. Polish** | Auto WB and exposure, grey eyedropper, grid badges, graded posters (D1) | Snapshot and unit tests |

**v1.1 candidates:** more
sliders (Whites, Blacks, Saturation, Vibrance; each is cheap because it is just another node in the cube),
other log input spaces for DirectLog (LogC3, V-Log) through input transforms.

**Later:** a raw DNG develop path for stills and hero frames (Core Image RAW on the mount); handing the grade
to Resolve as a LUT; an upstream request for `mcraw4vulkan pipe --exposure/--wb` (its contract already names
the scene-linear scaling point where these would go).

---

## 4. Spikes (run 11 December, results in the report)

| # | Question | Method | Pass mark |
|---|---|---|---|
| **S1 ✅** | Is building a cube fast enough while a slider is being dragged? | Time `GradeCube.build` at 33³ and 65³ in release, plus `setLook` swap on a playing renderer | 33³ < 16 ms, 65³ < 150 ms |
| **S2 ⚠️** | Can highlight reconstruction do anything visible on this footage? | Invert the engine's colour policy per clip (container forward matrix, as-shot neutral, white level) to find where each camera channel clipped, rebuild the clipped channels from the unclipped ones, and compare on frames with clipped skies and lamps | A visible reduction in magenta or flat clipped areas on owner-approved frames. **If it fails**, v1 ships a *Highlights* tone slider plus a simpler "neutralise clipped highlights" option and does not call it reconstruction |
| **S3 ✅** | Can export run at or above real time? | pipe → Metal 16-bit → `AVAssetWriter` ProRes 422 HQ and HEVC 10-bit, on a 4000×3000 clip | ≥ 24 fps for ProRes; report HEVC |
| **S4 ✅** | How far can white balance on Apple Log be pushed? | On the same frame, compare a Log-domain WB shift against a Core Image RAW temperature change on the DNG, ±500 / ±1500 K, ΔE2000 | Sets the Temp slider range; a large ΔE at the extremes narrows it |

---

**Outcomes:** S1 builds a 33³ table in 2.6 ms and a 65³ in 16–20 ms; the tone curve's order was fixed for
monotonicity. S3 exports ProRes 422 HQ at 32.9 fps and HEVC 10-bit at 24.5 fps (serial harness).
S4: ±500 K matches a raw re-develop (ΔE00 ≤ 2.2), and cooling by 1500 K does not (up to 9). S2: true
reconstruction gains nothing visible, but the engine leaves clipped areas as a purple plateau that Exposure and
Highlights expose, so neutralising them is required. The first core task is to derive the camera matrix from
container metadata rather than fitting it.

### Phase 1 findings

- **White balance is now a raw re-develop, not a shift.** `CameraColour` ports the decoder's colour policy
  (`StrictMotionCamForwardMatrixColorV2`, the DNG SDK white solve) and rebuilds each clip's camera → BT.2020
  matrix from container metadata. White balance becomes `M(target) · M(as shot)⁻¹`, which is exactly what
  the raw would render with that white, apart from clipping. This replaces the Bradford prototype that S4 found
  running about 0.8× hot, and S4's ±500 K limit no longer applies. Temperature and tint are absolute, and
  the as-shot value is known per clip (the demo clips solve to 3400–4700 K).
- **The derived matrix inverts the decoder.** On S2's three frames (S2c, guarded), `M⁻¹ · engine` matches
  the DNG's camera RGB as well as a least-squares fit, or better: median 5.3 / 14.1 / 22.4 % against
  5.0 / 16.6 / 22.9 % for the fit. A uniform 2–5 % scale is left over, which is well inside the 0.80–1.0
  clip-weight ramp. The residual is spatial (demosaic and lens shading), not the matrix.
- **Neutralising ramps in with the pull.** It runs at full strength once Exposure or Highlights lower the
  image by half a stop, and is exactly zero at rest or when brightening, so the identity guarantee holds
  with a profile too. Without a profile (DirectLog) it is off until phase 2b measures that path.

- **`mcindex grade` (phase 2) renders through the app's Metal chain.** The default grade at 33³ matches the
  standard look to 1/255. At 65³ it differs by up to 11/255 in deep shadows (mean 0.1/255), which is the
  error in today's 33³ standard table, not in the grade. **Phase 3 must settle this:** either the Library
  also plays a 65³ standard table, or Develop shows ungraded clips at 33³. Otherwise opening Develop shifts the
  shadows slightly.

## 5. Decisions (owner, 11 December 2026)

| # | Question | Decision |
|---|---|---|
| **D1** | Do posters and grid thumbnails show the grade? | **Yes, with an option to turn it off.** A graded-poster cache sits beside the existing one, and the originals are kept. |
| **D2** | What is a grade keyed by? | **The recording (content fingerprint).** Copies share a grade, and moves and re-indexing keep it. |
| **D3** | Does a Resolve send carry the grade? | **No.** Resolve and proxies stay on the raw path, and the proxy/raw toggle still matches. |
| **D4** | What footage does v1 cover? | **MCRAW and DirectLog Apple Log.** DirectLog in other log spaces (LogC3, V-Log…) is refused in Develop, as Looks already refuse it. |
| **D4 revised** (19 December) | Same question, once every real DirectLog file noted here proved to be LogC3 or V-Log | **LogC3, V-Log and Apple Log**, provided fidelity is kept. No Apple Log step: it ends at 12× diffuse white, LogC3 at 55× and V-Log at 46×. Tables are indexed by the file's own log and graded in scene-linear BT.2020. Other logs stay refused. |
| **D5** | Which export presets? | **Share (HEVC 10-bit), Edit (ProRes 422 HQ), Archive (ProRes 4444)**, all Rec.709. No graded Apple Log export in v1. |
| **D6** | How do you get into Develop? | **A Library \| Develop switch in the toolbar, same window.** The selection becomes the filmstrip. |
| **D7** | How does Spektrafilm fit in? | **User-made Apple Log LUTs imported to the Look Library, plus a short guide.** Nothing bundled. |

### What D4 adds to the work

DirectLog files are movies with the log encode already done on the phone, so they take a second frame path:

- **Preview:** AVFoundation frames (`MovieFrameStrip` / `MoviePlayer`) go through the same grade cube in place
  of the engine pipe. The cube and `Grade` are unchanged, since both sources are Apple Log BT.2020.
- **Export:** `AVAssetReader` → Metal → `AVAssetWriter`. Needs its own throughput check, the way S3 checked the
  pipe.
- **Clipped highlights:** there is no raw and no DNG metadata, so the camera-space clip weight from S2 cannot be
  derived. To check first, on DirectLog footage: does the phone's encode leave a coloured plateau too? If it
  does, a fallback weight on the log values (near-ceiling, low-green) is needed. If not, the control is hidden
  for DirectLog.
- **Identity test:** the default grade must reproduce today's DirectLog Apple Log preview.

**As built:** neutralising goes by colour for DirectLog (brighter than diffuse white and magenta), because the
file holds no sensor values. It was tuned on demo footage whose plateau came through the RAW decoder; whether the
phone's own encode leaves one is still unmeasured. The Standard base matches a RAW clip of the same scene, not the
library's plain Rec.709 conversion, which has no display gamma step and looks a little brighter.

## 6. Spektrafilm

Spektrafilm (Andrea Volpato, formerly agx-emulsion) is a spectral film-stock simulation. darktable now ships
it as a module, and it has its own LUT creator. These details come from secondary sources and must be checked
against the repository before any decision:

- **Code:** GPL-3.0, written in Python with NumPy/SciPy. Bundling it would make MCVault a GPL work, the
  argument already made against folding in `mcraw4vulkan`. It would also add a Python runtime, and a spectral
  simulation per frame is far from real-time video.
- **Film profiles:** CC BY-SA 4.0.
- **Pre-built LUTs:** a custom licence that allows commercial use and free sharing but not resale. On the
  forum, one commenter called it bespoke and said it needs a lawyer's reading.

**How it fits this plan:** the colour part of a film simulation (negative plus print) is a per-pixel
transform, which is exactly what the **Look** slot takes. A Spektrafilm LUT built for **Apple Log input**
drops into the Look Library and Develop with no new machinery, and Look Strength gives users the "a bit of
film" control they will want. Grain and halation are spatial effects and cannot go in a cube. They would be
MCVault's own GPU passes, and only later.

Options, in order of preference:

1. **Accept user-made Spektrafilm LUTs** (works today if they are Apple Log in), plus a short guide. Cost: docs.
2. **A curated Apple Log film pack shipped with MCVault.** This needs the author's written permission, or
   unambiguous licence terms, before anything is bundled.
3. **"Make a film look" calling a Spektrafilm the user has installed** as a separate process (stock, print,
   strength → `.cube` → Look Library). This is GPL-safe, like the engine, but depends on the user having
   Python.

To check first: does the LUT creator offer an Apple Log input space, or would MCVault have to transform from
its nearest supported input?

## 7. Risks

- **Expectations of Lightroom:** users will expect raw-level WB and highlight recovery. Section 1.3 is the
  honest boundary, and the slider ranges and labels have to respect it.
- **Cube resolution:** strong contrast and shadow curves on a 33³ table can band while dragging. The 65³
  table on release, and for every export, deals with that. S1 confirms it.
- **Export audio drift:** the WAV sidecar arrives about 2.3 s after the last frame. The writer has to wait for
  it, as `LiveFrameSource` already does, rather than finishing early.
- **Scope creep:** the first wave of feedback will ask for HSL, curves and masks. Hold to the v1 list until
  export is solid.
