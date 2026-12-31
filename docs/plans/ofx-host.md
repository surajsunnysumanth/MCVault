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

## Carrying a film to Resolve, tested 31 December 2026

By script, in the scratch project: MediaIn > MCRAW OFX > Spektrafilm > MediaOut on the clip's Fusion page. Built into Send the same day; see the next section.

- Every setting MCVault stores has the same name in Fusion. Menus are set by position, and their names can be read, so look the
  position up by name. A category refills its stock menu at once.
- Set MCRAW OFX's Output Transform to DaVinci Intermediate (it starts on finished Rec.709) and Spektrafilm's input to
  "DaVinci Intermediate WideGamut".
- MCRAW OFX is brighter than MCVault's decoder by about a third of a stop. Vision3 250D on 2393, 16 mm, film +0.5, print −0.25, push +1,
  frame 0 of three demo clips, mean difference out of 255: 6 to 17 as it comes; about 1.5 to 3.5 with MCRAW OFX's Exposure at −0.35.
  The best value was between −0.35 and −0.45 on all three. With it the first clip measured 35.0 dB; without, 24.5 dB.
- Halation and diffusion were set too and changed both pictures by similar amounts.
- White balance and exposure carry over in MCRAW OFX itself (White Balance "Custom", Temperature, Tint, Exposure = ours − 0.38): 5200 K,
  tint −5, +0.5 EV on one frame came within a mean of 3 out of 255. Kelvin and tint read alike in both.
- Mock-up of the Send window: build/design/send-film/index.html.

## Send with Develop settings and in and out points (31 Dec 2026)

- `ResolveSend.Develop` holds what goes: `Film.settings`, temperature and tint, exposure. `apply_develop` in mcvault_send.py sets
  them after the plug-in has opened its RAW: before that it fills in the as-shot white balance over anything set. Values are
  read back, and one that did not take is reported. Exposure is ours − 0.38 with a film, and ours as it is without.
- A clip with no colour profile keeps its as-shot white balance in Resolve, and the send says so.
- In and out points: table `clip_marks`, keyed by `Clip.marksKey`. The whole clip is imported and the timeline gets the part
  (`trimStart`, `trimEnd`).
- MCRAW OFX in Fusion took composition time for timeline time from the clip's first frame. Trimmed clips showed the wrong frames, and
  30 fps clips on a 24 fps timeline ran fast, trimmed or not. Fixed with Timing Mode "Timeline Frames" and Source Frame Offset set by
  the expression `-MediaIn1.GlobalIn`. On the Color page both were already right.
- Checked in the scratch project: Velvia 100 with grain, HP5 Plus, Portra 400 with halation on 16 mm, all from portrait recordings;
  first and last frames matched MCVault's frame numbers within one frame on 24 and 30 fps clips.
- Trimmed DNG sequences and DirectLog movies land on the right frames. Resolve counts a WAV in the recording's frame rate, not the
  timeline's; the script now does too (`sound_part`). Before, a 30 fps clip's sound on a 24 fps timeline was cut short.
- A Fusion page put on a wider cut of its clip got the new Source Frame Offset by itself. Not tried by hand in the Edit page.
- **Black after reopening.** After the project is closed and opened again, Fusion clips keep every setting but show black: MCRAW OFX
  0.61.00 returns kOfxStatErrUnsupported and says "No clip bound yet". It looks for its RAW only when its input is connected, and
  opening a project does not count. MotionCam's own MOVs do it too. Color page clips are fine. `UseGPU` off is no fix: playback then
  shows the link's placeholder.
- `mcindex resolve --wake` connects the inputs again and keeps the settings. With the timeline on screen this froze Resolve twice
  (`autoPathFromSource` waits in `fetchImage` on the main thread). The same freeze came once from opening the Fusion page.
  It now shows an empty timeline while it works, then puts timeline, playhead and bin back: 4 rounds of 38 clips in 14 to 15 s each,
  no freeze, and the two pictures compared were identical to a fresh send. Four rounds is not proof. No button in the app yet, and
  opening the Fusion page on a woken clip is untested.
- Starting a drive ended any other drive's server, because launchd knew them all by one name. A test from a second `MCVAULT_HOME`
  killed the first drive while Resolve had a file on it, and macOS could not detach it. Each place now has its own name
  (`LibraryMount.label`). Give every test send `MCVAULT_MOUNT_ROOT`: without it, it mounts in the user's own folder.

## Saving space (31 Dec 2026)

- `MCRAWTrim` copies part of a `.mcraw` byte for byte and checks the copy. Layout is in its header comment. `mcindex trim IN OUT A-B`.
  A recording from 21 Dec 2025 by another writer is refused.
- A self-contained MOV holds the original `.mcraw` unchanged: 163 of 163 the same size, 8 of 8 the same bytes. Its catalogue
  fingerprint is the RAW's, so ratings, marks and grades carry over. The decoder
  (`raw_file.rs` in our fork) and `MCRAWContainer`/`MCRAWTrim` read it from its offset, so its row is `kind` mcraw with
  `origin` mcrawmov and everything a RAW can do works. Checked with one 14-frame clip against its `.mcraw`: decoded frames, sound,
  a developed frame, a proxy, DNG files (through a real mount, with a DNG
  still from it) and a trim are identical. A mount from `mcindex` makes macOS ask about network volumes for the decoder itself; until
  that is answered every read of the drive hangs. `LibraryMount.waitUntilReady` waits up to 5 minutes for the server's "DNG library
  mounted" line, tells the person to choose Allow, and starts the server again if it gave up (after 20 s) before the answer. Tested
  with stand-ins, not yet with a real question. The official decoder
  cannot open these MOVs. `mcraw4vulkan pipe --gyroflow-project` still wants a `.mcraw`.
- **MCVault does not write links for trimmed RAWs.** On the Color page the plug-in finds its clip by the code drawn in the
  link's picture, not by the path inside it. With the original in the same project, a copied link silently showed the
  ORIGINAL's frame 0 where the trimmed clip's first frame (30) belonged. Make a new link in MotionCam's app, or send DNG frames.
- A link names its RAW's path, size and frame count. MCVault does not compare them yet.
  MCRAW OFX 0.61.00 opens a trimmed RAW through a link with those three
  changed: a 30 fps cut of 40 frames showed the right frames (0 and 37), at the Fusion stage. Tried with one recording, whose original also shows "no gyro data".
- The Trim window is `TrimSheet.swift`: copies first, all checked, then the catalogue, then the Trash. Stop removes the
  copies. Snapshots: `--view trim --trim trash|busy|odd|done`; real runs: `--trim-do keep|trash|back|stop`.
- Duplicates (owner asked for it 31 Dec 2026): `RawCopies.swift` finds and compares, `CopiesSheet.swift` is the window. Same folder
  only, matched by name. Each pair goes to the Trash right after its own full comparison, so a stop keeps what is done. A link
  is "unusable" when no RAW beside it or at its `rawPath` has its `rawFileSizeBytes`; one naming an unmounted drive is left alone.
  Snapshots: `--view copies --copies DIR --copies-show mov|both|busy|done`; real runs: `--copies-do raw|mov|links|back|stop`.
- Mock-up: build/design/save-space/index.html.
