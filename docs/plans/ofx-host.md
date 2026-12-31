# Running OFX plug-ins inside MCVault

Tested 30 December 2026 with a small host kept outside the repository. Film looks have since been built into the app; see the later sections.

## Result

It works. Spektrafilm 0.2 runs on Metal on MCVault's own Apple Log picture (it has an Apple Log input), and the frame
matches the same plug-in in Resolve's Fusion page to rounding: 53.6 dB in 8 bits, same frame, same settings.

| Spektrafilm, M-series GPU | 1440 x 1080 | 4080 x 3060 |
|---|---|---|
| Default look | 6 to 8 ms a frame | 37 to 39 ms |
| Grain, halation and camera diffusion on | 22 ms | 135 ms |

24 fps leaves 41 ms a frame, and decoding needs some of the same GPU. Loading takes under 0.1 s, the first frame 0.1 to
0.9 s. These are one still, changed slightly each frame, not a playing clip.

## Playing a clip

`ofxhost --play` reads the decoder's full-size frames from a pipe, shrinks them on the GPU, runs Spektrafilm and writes a
screen-sized texture, with three frames in flight like the player. No window. M1 Max on battery, Resolve open and another
app encoding from the same drive. One 133-frame 4080 x 3060 clip, Portra 400 on Portra Endura:

| | Draw, median | As fast as it goes | At 24 fps |
|---|---|---|---|
| Half (2040 x 1530), film off | 1.3 ms | 42 fps | keeps up |
| Half, film | 9 to 12 ms | 41 fps | keeps up |
| Half, film, halation, grain and diffusion | 31 ms | 32 fps | keeps up |
| Full (4080 x 3060), film off | 3 ms | 40 fps | keeps up |
| Full, film | 34 ms | 30 fps | keeps up |
| Full, film and halation / grain / diffusion alone | 50 / 46 / 57 ms | 20 / 22 / 17 fps | not run; too slow |
| Full, film and all three | 91 ms | 11 fps | does not keep up |

- "Keeps up" allows a single late frame. One of three runs at Half with all three effects had one 0.23 s pause.
- Longer clips (203 and 258 frames) at Half with all three effects had no late frames once in memory.
- Clips read from the USB drive for the first time stuttered in 2 of 4 runs with film on and 1 of 4 with film off. Drawing
  time did not change; the decoder was waiting for data. These clips need 210 to 300 MB/s.
- So: Half as soon as an effect is on, Full allowed with film alone. Above 30 fps, Half with all three effects is too slow.
- Not covered: the app itself on screen, moving a slider while playing, 30 and 60 fps clips, slower Macs.

| Plug-in | |
|---|---|
| Spektrafilm | Renders |
| Gyroflow | Loads and lists its settings; render fails (-1), also when given the clip's path. Probably wants a loaded project |
| MCRAW OFX | Not tried. MCVault already decodes the RAW, and the installed copy is not notarized |
| Topaz Video, Neat Video, other Spektrafilm plug-ins | Not tried |

## What the app would need

1. A pass that hands the plug-in the Apple Log picture as a float RGBA `MTLBuffer`, bottom row first, on the renderer's
   own command queue, in place of the look's cube. The same step in `GradedExport`.
2. Settings: Spektrafilm has 796. The Look panel needs a short list and a "more" view, drawn from what the plug-in declares.
3. Settings saved with the clip's grade, with the plug-in's id and version, and a clear state when it is missing.
4. Plug-ins run inside the app's process, so a crash in one closes MCVault. A helper process avoids that but has to share
   the picture through IOSurface. Until then: only plug-ins the user turns on, and one that crashed stays off.
5. Hardened builds need the library validation exception to load other developers' code.

A look made this way does not travel to Resolve by itself; the send would have to place the plug-in there with the same
settings.

## Built, 30 December 2026 (not released)

- `mcvault-ofx` runs the plug-in in its own process (`Contents/Helpers`); `FilmEngine` talks to it, `FilmPlugin` holds its state.
- The film is part of a clip's grade (`Grade.film`). Playback, graded thumbnails and exports show it; Resolve sends, stills and proxies do not.
- If the plug-in dies on screen, playback goes on in the standard look. An export fails instead and keeps no movie.
- Spektrafilm 0.5.0 alone at 4080 × 3060 on an M1 Max, no decoder running: 26.7 ms a frame for a stock, 84 ms with halation,
  grain and diffusion. So the film, not the decoder, sets the limit once the effects are on.

## MCRAW OFX in front of the film, 30 December 2026

MCRAW OFX 0.61.00 runs in the test host. Besides ordinary OpenFX (curve and progress v2 suites, empty lists that exist), it needs:

- the link or MOV held open by the host's process: it reads the code in the picture, then looks for that clip among the open files;
- a "source clip changed" call with the picture in ordinary memory. It does not look for its clip during a render.
- an official link. The ones made in the 29 December test have no code and are refused.

The first run ever spent 41 s compiling GPU programs; later runs start in 0.09 s. It also starts its Render Monitor.

One 4080 x 3060, 24 fps clip shot upright, M1 Max, Resolve and MCVault open. The plug-ins ran one frame at a time on one queue with no
copies between them; MCVault overlaps its stages.

| | MCVault | MCRAW OFX |
|---|---|---|
| Full, no film | 41 fps | 65 fps |
| Full, stock | 30 fps | 25-26 fps |
| Full, stock and effects | 11 fps | 10 fps |
| Half (1530 x 2040), stock | 40 fps | 39-41 fps |
| Half, stock and effects | 30-32 fps | 23-24 fps |
| Reach a frame far into the clip | 2.2 s | 0.02 s (0.09 s from cold) |

With a film both plug-ins wait for the same GPU, so the faster decoder gains nothing. Its gain is jumping between frames.
Colour: DaVinci Intermediate out of MCRAW OFX, "DaVinci Intermediate WideGamut" into Spektrafilm. The picture was looked at but not
compared with MCVault's own film picture. MCVault's grade would have to be applied between the two, which was not tried.

## Scrubbing with MCVault's own decoder (31 December 2026)

Playback uses mcraw4vulkan's `pipe`, which could only begin at the first frame, so every seek decoded all the frames before it.
The fork (branch `proto/start-frame`, uncommitted, on top of `proto/library-root`) adds `pipe --start-frame N`: the same frames as
a whole run, checked by hash at frames 0, 1, 40, 80 and 94, and the same WAV. MCVault asks the engine whether it has the option
(`Engine.startsAnywhere`) and reads and drops frames as before when it does not.

On a 4080×3060, 95-frame clip, M1 Max, dragged offscreen through the real timeline: exact frame 0.24–0.30 s after release (2.3–2.5 s
before), and about four pictures a second during the drag (none before), with or without film. A DirectLog movie is slower: 1 s after
release and a picture every 1.5–2 s, limited by ffmpeg's seek. Most of the 0.25 s is starting the decoder; one kept running between
requests would be the next step.

## Colour, Log and Settings (31 Dec 2026)

- `Grade.finish` is the clip's own choice: `standard`, `look` or `film`; nil follows the library's look. `lookID`, `lookStrength` and
  `film` stay stored while another is on. Grades from before it decode with a film as `film`, others as nil.
- `Grade.resolved(library:)` is what plays and exports; `isDefault` ignores what is only remembered.
- The player's Log is a view (`DevelopState.showLog`) of the untouched log values. The library's LOG is still `StillLook`, which
  matches the thumbnails and is not flat.
- An export whose own look is missing fails and says so, as one without its film plug-in does.
- Settings has three pages. The way of opening raw clips in Resolve is saved there; the Send window starts on it and changes one send.
- The panel on the right and the phone preview scrub live too, through the same `previewScrub`.
