# Proxy workflow — settled findings and the build that follows

Every claim here was measured on this machine, in this order: mcraw4vulkan 0.9.6, the mounted
sequences, and DaVinci Resolve 21.1.0 (free) driven by the owner. Two throwaway experiments
(`mcindex proxy stage`, `mcindex proxy group`) produced the answers; they are experiments and their
code is disposable by design, but the *facts* below are not.

## What Resolve actually requires

The manual (ch. 8, pp. 208–213) says an external proxy must have identical timecode, the same file name
excluding extension, the same frame rate, and a supported codec. Measured behaviour is narrower:

- **Linking one file to one clip ignores the name and the rate entirely.** Five candidates with five
  different names — first frame (`<stem>_000000.mov`), stem (`<stem>.mov`), stem+underscore
  (`<stem>_.mov`), and two of them conformed to exactly 24.000 with `tmcd` — all linked, in a 24 fps
  project, including the untouched 24.00396 encodes. So the four criteria do not gate an explicit
  single link.
- **Directory linking works and is the route that scales.** Three clips, three directories, one naming
  scheme each: `01-name-stem` linked **3/3**. This is what a UI action can do for a whole bin.
- **Nothing auto-links.** A `Proxy/` folder beside the sequence, which is Blackmagic Proxy Generator's
  own layout, was **not** picked up. Proximity buys nothing; linking is always explicit.
- **A Media Pool clip of a DNG sequence is named `261127_070050_VIDEO_117mm_[000000-000184].dng`** — a
  frame-range *display* label. It is not the matching key, as the five-names-all-link result shows.
- **Clip Attributes → Rotation fixes the mounted sequence but NOT a linked proxy.** The proxy keeps the
  orientation in its own pixels. This kills the display-matrix route below and forces the bake.
- The Link Proxy Media file dialog does not accept a pasted path (⌘⇧G pasting is disabled) and does not
  always offer folder selection. Directory linking needs the clips selected in the **Media Pool**, then
  right-click on one of them.

## What mcraw4vulkan gives us

`mcraw4vulkan pipe --export-proxy <clip>` writes **ProRes Proxy at full resolution** (not downscaled)
with PCM 48 kHz stereo, Apple Log / BT.2020 / TV range untouched, encoded by VideoToolbox at ~17.9 fps
(5.9 s for a 3.7 s clip). Measured on one clip: 196 Mbit/s, 91 MB for 3.73 s; `--export-422` 670
Mbit/s; `--export` (4444) 1.69 Gbit/s against a 1.79 Gbit/s source.

Constraints: the output directory is **fixed** (`~/mcraw4vulkan/exported_proxies`), the `-folder`
variant is **non-recursive**, and it **skips by existence only** — it will happily serve a stale proxy
for a re-recorded clip. The name it writes (`<stem>_prores_proxy_bt2020_applelog.mov`) never matches
the source stem, so a second name has to be published.

## The mount cannot carry rotation

`mcraw4vulkan dng` mounts a **read-only** FSKit volume at `~/mcraw4vulkan/<stem>__<hash>/` holding
`<stem>_000000.dng … <stem>_000NNN.dng` plus `<stem>.wav`. `touch` returns `Read-only file system`, the
parent is writable, and the engine has **no rotation or mountpoint flag**. So MCVault's rotation can
never reach those DNGs.

Measured consequence: **308 of 481 clips (64%) carry a non-zero rotation** in MCVault (111 at 90°,
197 at 270°), and the mount ignores all of them. Clip 463: catalogue rotation 90, poster 720×960, mount
frame 4080×3060.

## Therefore: bake the rotation into the proxy

- Baked through VideoToolbox: **3.5 s** for 195 frames (software ProRes 15–17 s), output 3060×4080,
  same 189 MB. A 308-clip library is about **18 minutes**, once.
- The mapping is the app's own (`LivePreview`): `90 → transpose=1`, `180 → hflip,vflip`,
  `270 → transpose=2`, `0 → none`. Verified numerically, not by eye: the baked proxy correlates
  **+0.933** with the mount frame rotated clockwise and **−0.247** anti-clockwise.
- **A display matrix does not work.** `-display_rotation 90 -c copy` is 0.22 s and writes
  `rotation=90` side data, but Resolve showed the wrong orientation with it linked. Bake, don't tag.
- The sequence still needs **Clip Attributes → Rotation**, which is 3 group actions for the whole
  library (0° / 90° / 270°) because it is a per-clip project attribute, not a file property.

## Colour: decided (World 1 — bake the look)

A media pool clip has **one** input colour interpretation, and the proxy and the DNG are two encodings
of that same clip, so one of them is always misread: Camera Raw makes the proxy wrong, Apple Log makes
the DNG wrong. Resolve has no per-source grade to hang the difference on, which is also why Clip
Attributes rotation never reached the proxy.

So the proxy is baked **display-ready in the timeline space** (Rec.709), with the app's own CST cube
(`~/.mcvault/luts/standard-v3*.cube`) applied, and tagged `bt709` so Resolve has no reason to guess.
Toggling then shows the same picture; the only difference is the proxy's narrower dynamic range, which
the owner accepted. Measured cost of the bake: **~19 s per clip** (`lut3d` + VideoToolbox; 30 frames in
2.87 s), on top of 3.5 s for rotation — about 97 minutes for the 308 rotated clips, once, behind a dock
pill.

**Two looks exist in the app, and the proxy must say which it baked.** The poster uses `still-v1.cube`,
playback uses `standard-v3.cube`, and they are 17 luma apart on the same frame (71.8 against 54.5). The
proxy bakes the **playback** look, so what Resolve shows matches what pressing Play shows. Verified by
rendering one frame both ways: the bake sits 0.4 luma from the app's own render through the still cube
when using that cube, and 0.0 when using the playback cube — i.e. the chain is faithful, and the only
difference between the two numbers is which look was asked for.

**Scripting is an accelerator, never a requirement.** The owner has Resolve Studio; their users mostly
do not. The API (21.1, read from the installed `.pyi`) can do the parts that need no thought —
`Project.AddColorGroup`, `MediaPoolItem.AssignToColorGroup`, `SetClipProperty('Input Color Space', …)`,
`Graph.SetLUT(nodeIndex, path)`, project `colorSpace*` settings — but *external* scripting is Studio-only
(`Preferences → System → General → External scripting using: Local`). Anything that needs scripting must
therefore be optional: the workflow has to be complete with zero scripts, and a Studio owner gets the
same result with fewer clicks. A CST *node* cannot be created by script at all — only a LUT written into
an existing node — so the owner's PreClip CST is scriptable only as a `.cube`.

## The design this produces

**Paths, stable forever** (Resolve remembers every path it imported, so no hashes):

```
~/.mcvault/resolve/<stem>/          symlinks to the mounted DNG frames + <stem>.wav
~/.mcvault/resolve/proxies/<stem>.mov   the publish name that linked 3/3
~/.mcvault/proxies/<fingerprint>/   the real files, keyed by fingerprint
```

**Owner's steps per batch: two.** Drag `~/.mcvault/resolve/` into the Media Pool; select all clips;
Link Proxy Media → `proxies/`. Plus the three group rotations once per project.

**Generation**: one job at a time (VideoToolbox saturates), `--export-proxy`, adopt out of the fixed
folder, bake rotation when the catalogue says non-zero, publish under `<stem>.mov`, record the artifact.

**Catalogue**: a `proxies` table keyed by **fingerprint** (not clip id — copies share a fingerprint, so
clip-id keying encodes twice and loses the proxy on re-index), holding path, bytes, frames, rational
fps, rotation baked, engine version, recipe, generated-at, state. A new engine version or a changed
fingerprint marks an artifact stale.

**Verification, all headless**: `mcindex proxy generate|status|groups|publish|clean`.

## Failure modes to handle (from the two assessments, both of which found the same ones)

- **Shared stems already collide.** `MountRegistry` joins by stem last-wins and `mount(for:)` returns any
  live mount with a matching stem; mcraw4vulkan's existence-only skip can then hand over another clip's
  proxy. Bind to verified identity: check the sidecar's `source_file_bytes` and `frame_count` against
  the row before adopting, and refuse rather than guess.
- **Interrupted publication** leaves a partial MOV that the next run's skip would serve. Delete on a
  non-zero exit, validate frame count before adopting, reset any `running` state at launch.
- **Cross-volume adoption is not atomic**: stage locally, validate, then rename.
- **Serialise access** to the shared `~/mcraw4vulkan/exported_proxies` between the app and the CLI.
- **Unmounting breaks the DNG symlinks, not the proxy** — which is the good news: with proxies linked,
  Resolve can still edit while the mounts are down.
- **Re-record → new fingerprint → new proxy**; `clean` collects artifacts whose fingerprint no longer
  exists.
- **Finder moves cannot carry companions**: reconcile by fingerprint, as annotations already are.

## Next slices, in order

1. `ProxyArtifact` in the core: fingerprint keying, the publish name, the rotation mapping, path
   resolution — pure logic, unit-tested, no processes.
2. `mcindex proxy generate <clipId>...`: generate → adopt → bake → publish, with the identity checks
   above; plus `status` and `clean`.
3. The `~/.mcvault/resolve` tree builder (symlinks), idempotent, rebuilt as mounts come and go.
4. App surfaces: Proxy badge + filter alongside the existing Mounted one, an inspector Proxy card, a
   dock pill for the job, and a Cache-like setting for the store location.
5. Optional, not yet designed: play the proxy in the inspector instead of the pipe (skips the 72 MB/frame
   readback and the 2 s audio wait).
