#!/usr/bin/env python3
"""MCVault -> DaVinci Resolve, MLV only.

Run this with Resolve's own interpreter:

    ".../DaVinci Resolve.app/Contents/Resources/ResolvePython/ResolvePython" \
        mcvault_send.py <manifest.json> <result.json>

The manifest is written by MCVault and contains one item per mounted MLV clip:
the DNG pattern, its frame range, and the per-axis zoom that undoes RAWC
sampling. This script creates a new project and timeline, imports the
sequences, appends them, and applies ZoomX/ZoomY to every timeline item.

It never launches Resolve and never touches an existing project: if no handle
comes back, or the edition is not Studio, it reports the reason and exits.
"""
import json
import os
import sys
import traceback


def write_result(path, payload):
    try:
        with open(path, "w") as handle:
            json.dump(payload, handle, indent=2)
    except OSError as exc:
        print(f"cannot write result: {exc}", file=sys.stderr)


def describe_clip(item):
    return item.get("name") or item.get("pattern", "?")


def main(argv):
    if len(argv) < 3:
        print("usage: mcvault_send.py <manifest.json> <result.json>", file=sys.stderr)
        return 2

    manifest_path, result_path = argv[1], argv[2]
    with open(manifest_path) as handle:
        manifest = json.load(handle)

    try:
        import DaVinciResolveScript as dvr
    except Exception as exc:  # noqa: BLE001 - a missing module is the whole answer
        write_result(result_path, {"ok": False, "error": f"Resolve scripting is unavailable: {exc}"})
        print(f"Resolve scripting is unavailable: {exc}", file=sys.stderr)
        return 1

    resolve = dvr.scriptapp("Resolve")
    if not resolve:
        write_result(result_path, {
            "ok": False,
            "error": "Resolve did not answer. Open DaVinci Resolve with a project, then send again.",
        })
        return 1

    if not resolve.IsStudio():
        write_result(result_path, {
            "ok": False,
            "error": "Sending needs DaVinci Resolve Studio. On the free edition, import the DNG "
                     "sequences by hand and set Zoom X in the Inspector.",
        })
        return 1

    if manifest.get("check"):
        write_result(result_path, {
            "ok": True,
            "check": True,
            "version": resolve.GetVersionString(),
            "studio": True,
            "live": True,
        })
        return 0

    items = manifest.get("items") or []
    if not items:
        write_result(result_path, {"ok": False, "error": "Nothing to send."})
        return 1

    manager = resolve.GetProjectManager()
    use_current = bool(manifest.get("useCurrentProject"))
    if use_current:
        project = manager.GetCurrentProject()
        if not project:
            write_result(result_path, {
                "ok": False,
                "error": "No project is open in Resolve. Open one, or send to a new project.",
            })
            return 1
    else:
        project = manager.CreateProject(manifest["project"])
        if not project:
            write_result(result_path, {
                "ok": False,
                "error": f"Resolve did not create the project {manifest['project']!r}.",
            })
            return 1

    # A new project gets the MLV timeline geometry. An existing project keeps its settings: changing
    # them underneath someone's edit is worse than letting Resolve conform the clips.
    if not use_current:
        settings = {
            "timelineFrameRate": str(manifest.get("fps", "24")),
            "timelineResolutionWidth": str(manifest["width"]),
            "timelineResolutionHeight": str(manifest["height"]),
            "timelinePixelAspectRatio": "square",
            "timelineInputResMismatchBehavior": "scaleToFit",
            "colorScienceMode": "davinciYRGB",
            "timelineSampleRate": str(manifest.get("audioRate", "48000")),
        }
        project.SetSettings(settings)

    pool = project.GetMediaPool()
    root = pool.GetRootFolder()
    bin_folder = pool.AddSubFolder(root, manifest.get("bin") or "MCVault MLV") or root
    pool.SetCurrentFolder(bin_folder)

    imported = []
    failures = []
    for entry in items:
        try:
            if entry.get("pattern"):
                clips = pool.ImportMedia([{
                    "FilePath": entry["pattern"],
                    "StartIndex": int(entry.get("start", 0)),
                    "EndIndex": int(entry["end"]),
                }])
                if not clips:
                    failures.append({"name": describe_clip(entry), "error": "Resolve imported no frames"})
                    continue
                # A DNG sequence has no frame-rate tag of its own; Resolve assumes 24. Left at 24 on a
                # 23.976 timeline it conforms and drops a couple of frames. Set it before the timeline is
                # built. Movies carry their own rate and are left alone.
                clips[0].SetClipProperty("FPS", str(entry.get("fps") or manifest.get("fps", "24")))
            else:
                source = entry.get("path")
                if not source or not os.path.exists(source):
                    failures.append({"name": describe_clip(entry), "error": "file is missing"})
                    continue
                clips = pool.ImportMedia([source])
                if not clips:
                    failures.append({"name": describe_clip(entry), "error": "Resolve imported no media"})
                    continue
            imported.append((entry, clips[0]))
        except Exception as exc:  # noqa: BLE001 - one clip must not stop the batch
            failures.append({"name": describe_clip(entry), "error": str(exc)})

    if not imported:
        write_result(result_path, {
            "ok": False,
            "error": "None of the DNG sequences could be imported.",
            "failures": failures,
        })
        return 1

    timeline_name = manifest.get("timeline") or manifest["project"]
    timeline = pool.CreateTimelineFromClips(
        timeline_name,
        [{
            "mediaPoolItem": clip,
            "startFrame": int(entry.get("start", 0)),
            # endFrame is exclusive here: 1,315 source frames need endFrame 1,315, and GetDuration
            # then reports 1,315. Passing the last index loses the final frame.
            "endFrame": int(entry["end"]) + 1,
        } for entry, clip in imported],
    )
    if not timeline:
        write_result(result_path, {
            "ok": False,
            "error": "Resolve created the project but not the timeline.",
            "failures": failures,
        })
        return 1

    # Every video item gets the desqueeze explicitly; the DNG's DefaultScale is ignored by Resolve.
    timeline_items = timeline.GetItemListInTrack("video", 1) or []
    applied = []
    for index, item in enumerate(timeline_items):
        entry = imported[index][0] if index < len(imported) else {}
        zoom_x = float(entry.get("zoomX", 1.0))
        zoom_y = float(entry.get("zoomY", 1.0))
        try:
            props = {
                "TransformEnabled": True,
                "ZoomGang": False,
                "ZoomX": zoom_x,
                "ZoomY": zoom_y,
            }
            rotation = float(entry.get("rotation", 0) or 0)
            if rotation:
                # The catalogue stores clockwise degrees; Resolve's RotationAngle turns counter-clockwise.
                # Sending the same number made a 90-degree MCRAW upside down.
                props["RotationAngle"] = (360.0 - rotation) % 360.0
            ok = item.SetProperties(props)
        except Exception as exc:  # noqa: BLE001
            ok = False
            failures.append({"name": entry.get("name", f"item {index + 1}"), "error": str(exc)})
        applied.append({
            "name": entry.get("name", item.GetName()),
            "zoomX": zoom_x,
            "zoomY": zoom_y,
            "applied": bool(ok),
        })

    # Audio is best-effort: the mount writes <stem>.wav beside the frames. A missing or
    # refused audio import must not turn a working picture into a failed send.
    audio_notes = []
    record = 0
    for index, (entry, _clip) in enumerate(imported):
        frames = int(entry["end"]) - int(entry.get("start", 0)) + 1
        if entry.get("audio") and os.path.exists(entry["audio"]):
            try:
                # A plain path string is what Resolve accepts for a WAV; the FilePath dictionary is for
                # image sequences and returns None here.
                sound = pool.ImportMedia([entry["audio"]])
                if sound:
                    video_item = timeline_items[index] if index < len(timeline_items) else None
                    # recordFrame is an absolute timeline frame, not an offset from the timeline start.
                    # A new Resolve timeline starts at 01:00:00:00 (86400), so record 0 put the WAV an
                    # hour before the picture — present in the media pool, invisible on the timeline.
                    record_frame = int(video_item.GetStart()) if video_item else record
                    appended = pool.AppendToTimeline([{
                        "mediaPoolItem": sound[0],
                        "startFrame": 0,
                        "endFrame": frames,
                        "mediaType": 2,
                        "trackIndex": 1,
                        "recordFrame": record_frame,
                    }])
                    linked = False
                    if appended and video_item:
                        # Appending an audio clip only puts it on A1; without this the picture and sound
                        # move independently. Linking makes them one edit unit, as a camera file would be.
                        linked = bool(timeline.SetClipsLinked([video_item, appended[0]], True))
                    audio_notes.append({"name": entry["name"], "ok": True, "linked": linked})
                else:
                    audio_notes.append({"name": entry["name"], "ok": False, "error": "no audio item"})
            except Exception as exc:  # noqa: BLE001
                audio_notes.append({"name": entry["name"], "ok": False, "error": str(exc)})
        record += frames

    manager.SaveProject()
    write_result(result_path, {
        "ok": True,
        "project": project.GetName(),
        "timeline": timeline.GetName(),
        "items": applied,
        "audio": audio_notes,
        "failures": failures,
    })
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Exception:  # noqa: BLE001 - report the traceback into the result file
        detail = traceback.format_exc()
        if len(sys.argv) >= 3:
            write_result(sys.argv[2], {"ok": False, "error": detail.strip().splitlines()[-1],
                                       "traceback": detail})
        print(detail, file=sys.stderr)
        sys.exit(1)
