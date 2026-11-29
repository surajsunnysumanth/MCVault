# Changelog

## 0.1.0 — first release

A Mac app for cataloguing, reviewing and organising video shot with MotionCam.

- The decoder engine installs and updates from inside the app (Settings → Decoder engine): downloaded from
  the engine's own releases, checked against its published SHA-256 sums, unpacked into MCVault's folder with
  no administrator password.
- One library for both capture modes: RAW video (`.mcraw`) and DirectLog (`.mov`), each labelled with what
  it is, and a Media filter to separate them.
- List, grid and calendar views; a cover picture generated for every clip; playback with sound and a
  scrubber — RAW through the `mcraw4vulkan` engine, DirectLog through AVFoundation.
- Ratings, picks and rejects, colour labels, tags and notes; search and structured filters by camera, lens,
  frame rate, resolution, tag, rating, flag, shooting day, media type and proxies; saved views.
- Proxies in two flavours — "ready to post" with the app's look baked in, or "matches the raw" for
  proxy/original toggling in DaVinci Resolve — at ProRes 422, 422 LT or 422 Proxy, inheriting the clip's
  rotation and colour tags, published into a Resolve folder.
- RAW clips mountable as DNG sequences for Resolve, and single-frame DNG export.
- Moves that file each clip into its shooting-day folder (six- and eight-digit filename stamps), duplicate
  detection across drives, and graceful offline handling when a disk is unplugged.
- Android phone offload over USB, filed by date.
- `mcindex`, a headless CLI over the same catalogue: scan, stats, list, frames, duplicates, proxies,
  mounts, previews and measurements.
- A decoder that says why a container cannot be read instead of failing silently.
