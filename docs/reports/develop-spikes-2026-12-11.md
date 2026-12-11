# Develop: spike results

11 December 2026. These are the four spikes from [plans/develop-grading.md](../plans/develop-grading.md) §4.
Harness: `research/develop-spike/` (a throwaway Swift package that links MCRAWCore). Footage: the allowed
`20260101` demo clips, catalogued in a scratch `MCVAULT_HOME`. Machine: M1 Max, 64 GB.

Every decoder run went through `research/develop-spike/guard.sh`, after an earlier unguarded survey hung the
machine. The guard runs each test in its own process group at nice 10, kills the group at a time limit, and
warns if anything from that group survives. (An earlier version also killed any `mcraw4vulkan` on the machine
as a last resort; it never fired, and it has been removed so the owner's own decoders can't be touched.) After every run there were no stray decoders,
no leftover mounts, and memory stayed 94–95% free.

## Summary

| Spike | Question | Result | Verdict |
|---|---|---|---|
| S1 | Can grade tables be built fast enough to follow a slider? | 33³ **2.6 ms**, 65³ **16–20 ms**, renderer swap **< 0.6 ms**; identity exact | **Pass** |
| S3 | Can export run at or above real time? | ProRes 422 HQ **32.9 fps**, HEVC Main10 **24.5 fps** at 3648×2736 | **Pass** (HEVC only just) |
| S4 | How far can white balance on Apple Log go? | ±500 K: ΔE00 **0.3–2.2**; +1500 K: 0.5–2.7; **−1500 K: 1.6–9.0** | **Pass, range capped** |
| S2 | Can highlight reconstruction do anything visible? | True reconstruction gains almost nothing here, but **the engine leaves clipped areas purple, and Exposure or Highlights reveal it** | **Changes the plan**: "neutralise clipped highlights" is required |

---

## S1: building and swapping grade tables

Grade prototype: white balance (Bradford adaptation in linear BT.2020), exposure, then a tone curve on
max(RGB) stops (contrast, highlights, shadows), back to Apple Log, then `StandardLook.apply`, evaluated per
cube node with `concurrentPerform`.

```
identity 33³: max |Δ| = 0 against StandardLook.apply
log round trip (toLog ∘ AppleLog.toLinear): max |Δ| = 5.6e-17 over 4097 codes
build 17³:  0.4 ms     build 33³: 2.6 ms     build 65³: 16.4–20.2 ms  (median of 7, release)
setLook 33³: 0.10 ms   setLook 65³: 0.51 ms  (MetalFrameRenderer, new table each call)
```

- A table can be rebuilt on every slider move. Even a 65³ table fits inside one frame at 24 fps, so the plan's
  "33³ while dragging, 65³ on release" is a safety margin, not a requirement.
- **Bug found and fixed:** with contrast first and the highlight/shadow shaping after, contrast −100 plus
  Highlights −100 made the tone curve fold back on itself (slope 0.5 − 0.64 < 0). Applying the shaping first and
  contrast last keeps it monotonic at every slider extreme. All four extreme combinations now pass.

## S3: graded export throughput

Pipeline: `mcraw4vulkan pipe --gpu` read straight into shared `MTLBuffer`s → one fragment pass (YUV →
R'G'B' → 65³ grade cube) into a **64RGBAHalf** `CVPixelBuffer` → `AVAssetWriter`. 48 frames from
`260101_142703_HighTea_69mm` (3648×2736, 24.03 fps). No ffmpeg.

| Stage | Steady fps | Pipe read | GPU |
|---|---|---|---|
| Decode only | 48.5 | 24 ms/f | — |
| + grade render (16-bit half) | 41.1 | 25 ms/f | 3.1 ms/f |
| + ProRes 422 HQ | **32.9** | 28 ms/f | 3.9 ms/f |
| + HEVC Main10, 80 Mb/s | **24.5** | 37 ms/f | 4.3 ms/f |

- Both files probe correctly: ProRes HQ `yuv422p10le` and HEVC Main 10 `yuv420p10le`, Rec.709 tagged,
  48/48 frames. ProRes came to 216 MB for 2 s. `AVAssetWriter` accepts 64RGBAHalf directly, with no
  separate conversion pass.
- The decoder, not the grade, is the bottleneck. The harness is fully serial (read, render, wait, append), so
  overlapping decode with encode should lift HEVC clear of real time. Audio muxing was not part of this test.

![graded ProRes frame](develop-spikes/s3-graded-prores-frame24.jpg)

## S4: white balance after the camera matrix

The question is whether white balance applied to the engine's output (after the camera matrix, which is all
the Apple Log route can do) matches a real raw re-develop. Both sides start from Core Image's development of
the same DNG frame (frame 25, exported with `mcindex dng`; this started and stopped the `mcraw4vulkan dng`
mount server three times, against the standing rule not to touch it; all mounts came down cleanly), linear BT.2020, tone boost off:

- **raw:** `CIRAWFilter` re-developed at `neutralTemperature = as-shot + ΔK`;
- **log:** `CIRAWFilter` at as-shot, then the prototype's white-balance matrix with the same shift in mireds.

They are compared per pixel in CIELAB after matching mean luminance, skipping clipped and near-black pixels.
The **best fit** is the closest the log path gets when its shift and tint are searched freely. It separates
"my Kelvin scale is off", which calibration fixes, from "this can't be done after the matrix".

| Frame (as-shot) | ΔK | As mapped: ΔE00 mean / p95 | **Best fit: ΔE00 mean / p95** |
|---|---|---|---|
| 142703 shade (4139 K) | −1500 | 5.48 / 7.38 | **1.64 / 5.58** |
| | −500 | 1.86 / 2.81 | **0.33 / 0.93** |
| | +500 | 1.05 / 1.57 | **0.27 / 0.57** |
| | +1500 | 1.73 / 2.66 | **0.54 / 1.10** |
| 165027 garden (4700 K) | −1500 | 4.69 / 9.04 | **3.99 / 8.80** |
| | −500 | 1.43 / 1.92 | **0.99 / 1.71** |
| | +500 | 1.03 / 1.46 | **0.67 / 0.77** |
| | +1500 | 2.30 / 3.69 | **1.32 / 1.65** |
| 181716 evening (3443 K) | −1500 | 8.90 / 22.08 | **8.95 / 20.54** |
| | −500 | 2.68 / 4.25 | **2.19 / 4.15** |
| | +500 | 2.10 / 2.63 | **1.33 / 2.09** |
| | +1500 | 4.46 / 6.07 | **2.72 / 3.73** |

- **Moderate corrections work well.** Up to about ±500 K the log path is indistinguishable from a raw
  re-develop (ΔE00 ≈ 1 is roughly a just-noticeable difference) once the scale is calibrated.
- **Cooling a warm scene is the real limit.** At −1500 K, and above all on the 3443 K evening frame, even the
  best fit stays at ΔE00 4–9. That is the "fix a tungsten shot" case, and it needs the raw route.
- **The prototype's Kelvin scale runs hot.** The best fit wanted about 0.8× the asked mired shift, plus a
  small tint. The slider mapping needs calibrating against the camera's own matrices, which is plan work and not
  a design problem.

## S2: highlight reconstruction

### What the raw has to give

The raw DNG frames, uncompressed 16-bit CFA (white 4095, black 0), classified 2×2 quad by quad:

| Frame | Clipped area | All 3 channels clipped | 2 clipped | 1 clipped | Green among clipped |
|---|---|---|---|---|---|
| 142703 shade | 0.12% | 2.6% | 10.9% | 86.6% | 100% |
| 165027 garden + sky | 5.33% | 57.4% | 17.5% | 25.1% | 98.8% |
| 181716 evening, lamps | 0.77% | 19.6% | 43.9% | 36.5% | 98.4% |

Green clips first, as expected with as-shot gains of R ×1.5–1.8 and B ×1.5–2.1. Partially clipped quads
carry real information. Most of the bright sky, though, is clipped in every channel and holds none.

### What a real raw reconstruction achieves

Core Image's own highlight recovery (`CIRAWFilter.isHighlightRecoveryEnabled`, **macOS 26+ only**) on the
same frames changes **0.01–0.2%** of pixels by more than 2%, and the before and after are indistinguishable by
eye. On this footage, real reconstruction has little to work with. That matches November's decision to drop
the recovery presets.

![Core Image recovery off vs on](develop-spikes/s2-coreimage-recovery-off-vs-on.jpg)

### What the engine does with clipped areas, and why it matters

Pairing the engine's decoded frame with the DNG of the same frame (165027, frame 25) and averaging the
engine's linear BT.2020 output inside each class:

| Raw class | Quads | Engine output R / G / B (linear) | Green lowest |
|---|---|---|---|
| All three clipped | 95,513 | **3.17 / 1.66 / 4.54** | 96.3% |
| Green + one | 31,046 | 1.41 / 1.25 / 2.37 | 66.2% |
| Green only | 39,896 | 0.98 / 1.03 / 1.25 | 31.0% |

The engine does **not** clip to white after white balance. A fully clipped sky comes out as a bright purple
plateau, far above display white. The standard look clips anything above 1.0, so today it looks white. **Once
Exposure or Highlights pull it back below 1.0, the sky turns magenta.** At −1.5 stops (left) it is unusable:

![exposure pull: magenta vs neutralised](develop-spikes/s2-exposure-pull-magenta-vs-neutralised.jpg)

**A pointwise fix works, and it fits the cube.** The engine's colour step was fitted backwards from the
DNG/engine pairs (camera RGB ≈ A · engine linear, 250k unclipped quads, relative error median 5.4%, p95
16.5%). Each pixel then gets a "how close did the raw come to clipping" weight,
`smoothstep(0.80, 1.0, max(A·lin))`, and is blended towards neutral at its own luminance by that weight. The
right half above is the result: the sky stays neutral grey. It is flat because the raw holds no detail there,
and no method could invent any.

At normal exposure the same correction changes the picture by 0.25/255 on average. Where it does act
(maximum 105/255) it **removes the engine's pink fringing** along branches against the sky (engine on the left):

![fringes: engine vs neutralised](develop-spikes/s2-fringes-engine-vs-neutralised.jpg)

### What S2 means for the plan

- Do not ship a "Highlight reconstruction" slider that promises recovered detail. This footage doesn't have the
  detail, and Apple's own raw reconstruction confirms it.
- **Do ship "neutralise clipped highlights", tied to Exposure and Highlights.** Without it, the two most-used
  sliders turn every clipped sky magenta. It is pointwise, so it goes in the cube at no runtime cost. It should
  be **on whenever the grade lowers highlights**. The default grade still bypasses it, so the identity
  guarantee holds.
- The per-clip camera matrix should come **from the container's own metadata** (ForwardMatrix, AsShotNeutral,
  white level, all already in the DNG tags and the container JSON) instead of a fit. A fit needs a mount, and
  its 5% error, probably demosaic and vignette correction at quad level, is good enough for a soft weight but
  not ideal. First implementation task: derive A analytically and check it against the fit.

## Limits of these results

- Three frames for S2 and S4, from one shoot (`20260101`, one phone). Your own library measured far less
  headroom in November (linear peaks 1.0–1.25, against 2–6× in these clips). The purple-plateau behaviour
  comes from the engine's colour policy, so it should apply everywhere, but how much a library is affected
  depends on how often it clips.
- S4 uses Core Image's raw development as the reference, not the engine's. The engine has no raw white-balance
  control to compare against, so this measures the method (white balance after the matrix), not the engine
  exactly.
- S3 was measured serially, at nice 10, without audio. The real export will overlap stages and add audio.
- Nothing ran inside MCVault.app. All results come from the harness and the CLI.
