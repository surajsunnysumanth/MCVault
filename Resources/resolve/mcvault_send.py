#!/usr/bin/env python3
"""MCVault -> DaVinci Resolve: DNG sequences, movies and stills.

Run this with Resolve's own interpreter:

    ".../DaVinci Resolve.app/Contents/Resources/ResolvePython/ResolvePython" \
        mcvault_send.py <manifest.json> <result.json>

The manifest is written by MCVault and holds one item per clip, each with a
"route" that says what the source is:

  dngSequence  a mounted MCRAW/MLV clip: the DNG pattern, its frame range, the
               per-axis zoom that undoes RAWC sampling, and an optional WAV.
               The clip's FPS is set on import (a DNG sequence has none).
  movie        a DirectLog or stock-camera movie, imported as the file it is,
               with its own rate and sound.
  ofxMovie     a movie made by MotionCam's MCRAW OFX app. Imported as a movie, then
               given the MCRAW OFX plug-in, which reads the RAW itself. Resolve's
               scripting cannot add a plug-in, so it comes from mcraw_ofx.drx, a
               saved grade beside this script holding only an unused instance.
               With "ofxPage": "fusion" it goes on a Fusion node instead, which
               lets the Edit page stabilize the RAW picture.
               "develop" adds the white balance and exposure set in MCVault, and
               the film on a Fusion node. "output": "davinciIntermediate" has
               the plug-in put out that instead of its own finished picture.
  still        one picture (JPEG/PNG/HEIC), imported as a still -- never as a
               DNG sequence -- and held on the timeline for a short source
               range (one second at the project rate). No FPS, no audio.

A dngSequence or movie item may carry a "node": MCVault's own sliders, as a DCTL
on one Color page node (see add_mcvault_node).

An item with "trimStart" and "trimEnd" goes on the timeline as that part of it.

An item may carry a "review": a flag and clip colour, keywords and comments from
MCVault. It is added to the media-pool clip and never replaces what is there.

The script creates a new project (or adds to the open one), imports every
item into one bin, builds a timeline from them, and applies zoom and rotation
to every timeline item. A manifest without "route" (an older MCVault) is read
as a DNG sequence when it has a pattern and as a movie otherwise.

It never launches Resolve and never changes an existing project's settings: if
no handle comes back, or the edition is not Studio, it reports the reason and
exits.
"""
import json
import math
import os
import re
import shutil
import struct
import sys
import tempfile
import traceback
import uuid


def progress(message):
    """One line to the log for each step. MCVault restarts its time limit whenever the log grows, so a long
    send keeps going for as long as Resolve keeps working."""
    print(message, flush=True)


def write_result(path, payload):
    try:
        with open(path, "w") as handle:
            json.dump(payload, handle, indent=2)
    except OSError as exc:
        print(f"cannot write result: {exc}", file=sys.stderr)


ROUTES = ("dngSequence", "movie", "still", "ofxMovie")


def describe_clip(item):
    return item.get("name") or item.get("pattern") or item.get("path") or "?"


def route_of(item):
    route = item.get("route")
    if route in ROUTES:
        return route
    return "dngSequence" if item.get("pattern") else "movie"


def project_frames_per_second(project, fallback):
    """The project's timeline rate as a number, for a still's one-second hold."""
    for value in (project.GetSetting("timelineFrameRate") if project else None, fallback):
        try:
            rate = float(str(value).split()[0])
            if rate > 0:
                return rate
        except (TypeError, ValueError, IndexError):
            continue
    return 24.0


def sound_part(entry, sound, duration, timeline_rate):
    """The first frame and the number of frames of a WAV that go under `duration` timeline frames of picture.

    Resolve counts a WAV in the frame rate it gives that sound, which is the recording's and not the timeline's:
    a 30 fps clip's sound has 30 frames a second on a 24 fps timeline too."""
    clip_rate = float(entry.get("fps") or timeline_rate)
    try:
        sound_rate = float(sound.GetClipProperty("FPS")) or timeline_rate
    except (TypeError, ValueError):
        sound_rate = timeline_rate
    first = int(entry.get("trimStart") or entry.get("soundStart") or 0)
    # Resolve rounds the converted length down, so ask for the first whole number that covers the picture.
    return round(first / clip_rate * sound_rate), math.ceil(round(duration / timeline_rate * sound_rate, 3))


def used_range(entry):
    """The first and last source frame on the timeline: all of the clip, or its part between MCVault's in and out
    points ("trimStart" and "trimEnd", counted from the clip's first frame). All of it is imported either way, so
    the edit can still be opened up in Resolve."""
    start, end = int(entry.get("start", 0)), int(entry["end"])
    first, last = entry.get("trimStart"), entry.get("trimEnd")
    if first is None or last is None:
        return start, end
    return min(end, start + int(first)), min(end, start + int(last))


def source_range(entry):
    """The {startFrame, endFrame} a timeline takes for an entry. endFrame is exclusive."""
    first, last = used_range(entry)
    return {
        "startFrame": first,
        # endFrame is exclusive here: 1,315 source frames need endFrame 1,315, and GetDuration
        # then reports 1,315. Passing the last index loses the final frame.
        "endFrame": last + 1,
    }


def apply_review(clip, review):
    """Put MCVault's picks, label, tags, rating and note on a media-pool clip.

    Only adds: a file already in the project can come back from ImportMedia as the same clip, with
    keywords, a comment or a colour an editor gave it there. Returns what Resolve would not take.
    """
    def flag():
        color = review.get("flag")
        return not color or color in (clip.GetFlagList() or []) or clip.AddFlag(color)

    def color():
        name = review.get("color")
        return not name or bool(clip.GetClipColor()) or clip.SetClipColor(name)

    def keywords():
        words = review.get("keywords") or []
        existing = clip.GetMetadata("Keywords") or ""
        if isinstance(existing, str):
            existing = existing.split(",")
        merged = [word.strip() for word in existing if word.strip()]
        have = {word.lower() for word in merged}
        fresh = [word for word in words if word.lower() not in have]
        return not fresh or clip.SetMetadata({"Keywords": ",".join(merged + fresh)})

    def comments():
        text = review.get("comments")
        return not text or bool(clip.GetMetadata("Comments")) or clip.SetMetadata({"Comments": text})

    refused = []
    for label, step in (("flag", flag), ("colour", color), ("keywords", keywords), ("comments", comments)):
        try:
            ok = step()
        except Exception:  # noqa: BLE001 - a lost note must not lose the clip
            ok = False
        if not ok:
            refused.append(label)
    return refused


OFX_GRADE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "mcraw_ofx.drx")


# In the saved grade, the body is one marker byte and a zstd frame holding a single uncompressed block: these bytes before
# the block. Inside is a protobuf message, where the plug-in's settings sit at the end of this path, one field each.
GRADE_HEADER = 11
GRADE_PATH = ((1, None), (7, None), (10, None), (1, 3221225607), (2, None), (21, None))
GRADE_SETTING = 5


def _varint(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    return bytes(out + bytes([value]))


def _fields(data):
    """The fields of a protobuf message: (number, its bytes as they are, its content when it holds bytes)."""
    at = 0

    def varint():
        nonlocal at
        value = shift = 0
        while True:
            byte = data[at]
            at += 1
            value |= (byte & 127) << shift
            shift += 7
            if byte < 128:
                return value

    while at < len(data):
        start, key = at, varint()
        content = None
        if key & 7 == 0:
            content = varint()
        elif key & 7 == 1:
            at += 8
        elif key & 7 == 5:
            at += 4
        elif key & 7 == 2:
            size = varint()
            content = data[at:at + size]
            at += size
        else:
            raise ValueError("unknown field in the saved grade")
        yield key >> 3, data[start:at], content


def _block(number, content):
    return _varint(number << 3 | 2) + _varint(len(content)) + content


def _setting(name, value):
    """One setting as Resolve saves it. A menu's choice is an int, any other number a float."""
    if isinstance(value, str):
        held = _block(5, value.encode())
    elif isinstance(value, bool):
        held = _varint(3 << 3) + _varint(int(value))
    elif isinstance(value, int):
        held = _block(4, _varint(1 << 3) + _varint(value * 2) if value else b"")
    else:
        held = _varint(2 << 3 | 1) + struct.pack("<d", value)
    return _block(GRADE_SETTING, _block(1, name.encode()) + _block(2, held))


def _with_settings(data, settings, path=GRADE_PATH):
    if not path:
        kept, before = {}, b""
        for number, whole, content in _fields(data):
            if number == GRADE_SETTING:
                kept[next(c for n, _w, c in _fields(content) if n == 1).decode()] = whole
            else:
                before += whole
        kept.update({name: _setting(name, value) for name, value in settings.items()})
        return before + b"".join(kept[name] for name in sorted(kept))
    (wanted, ident), out, found = path[0], b"", False
    for number, whole, content in _fields(data):
        if number == wanted and not found and (ident is None or next(_fields(content))[2] == ident):
            whole, found = _block(number, _with_settings(content, settings, path[1:])), True
        out += whole
    if not found:
        raise ValueError("the saved grade has no MCRAW OFX node")
    return out


def grade_with(settings, text):
    """The saved grade `text`, with its MCRAW OFX node set to `settings`."""
    found = re.search(r"<Body>([0-9a-f]+)</Body>", text)
    body = bytes.fromhex(found.group(1))
    return _with_body(text, found, body, _with_settings(body[GRADE_HEADER:], settings))


def _with_body(text, found, body, plain):
    size = len(plain)
    header = body[:6] + (size - 256).to_bytes(2, "little") + (1 | size << 3).to_bytes(3, "little")
    return text[:found.start(1)] + (header + plain).hex() + text[found.end(1):]


# MCVault's own sliders, as a DCTL. Resolve only reads those from its LUT folder, and a project keeps the file's name and
# the order of its controls: a version that changes either has to be a new file beside the old one.
DCTL = "MCVault v1.dctl"
DCTL_FOLDER = "MCVault"
DCTL_EFFECT = "com.blackmagicdesign.resolvefx.dctl"
LUT_FOLDERS = ("/Library/Application Support/Blackmagic Design/DaVinci Resolve/LUT", "/opt/resolve/LUT")
# The file's controls in its own order, by kind, under the names the manifest uses.
DCTL_SLIDERS = ("temperature", "tint", "exposure", "contrast", "highlights", "shadows", "whites", "blacks", "saturation",
                "vibrance", "shotTemperature", "shotTint")
DCTL_MENUS = ("footage", "output")
DCTL_REC709, DCTL_DAVINCI = 0, 1  # of "footage"
MANAGED = ("This project uses color management, which changes the picture before MCVault's sliders would see it. "
           "The clip is there as shot")


def install_dctl(project):
    """Put MCVault's DCTL where Resolve looks for them. Returns why it could not, or None."""
    source = os.path.join(os.path.dirname(os.path.abspath(__file__)), DCTL)
    root = os.environ.get("MCVAULT_LUT_FOLDER") or next((f for f in LUT_FOLDERS if os.path.isdir(f)), None)
    if not root:
        return "Resolve's LUT folder was not found, so MCVault's sliders could not be added"
    target = os.path.join(root, DCTL_FOLDER, DCTL)
    try:
        with open(source, "rb") as ours:
            wanted = ours.read()
        if os.path.exists(target):
            with open(target, "rb") as there:
                if there.read() == wanted:
                    return None
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.copyfile(source, target)
    except OSError as exc:
        return f"MCVault's sliders could not be added to Resolve's LUT folder ({exc.strerror or exc})"
    project.RefreshLUTList()
    return None


def node_grade(node, text):
    """The saved grade `text`, with MCVault's DCTL in place of its MCRAW OFX node, set to `node`."""
    settings = {"DCTLs": f"{DCTL_FOLDER}/{DCTL}", "resolvefxVersion": "1.0", "checkBoxParam0": bool(node.get("rolloff"))}
    unset = {"temperature": 6500, "shotTemperature": 6500}
    for number, name in enumerate(DCTL_SLIDERS):
        value = node.get(name)
        settings[f"sliderFloatParam{number}"] = float(unset.get(name, 0) if value is None else value)
    for number, name in enumerate(DCTL_MENUS):
        settings[f"comboBoxParam{number}"] = int(node.get(name) or 0)
    found = re.search(r"<Body>([0-9a-f]+)</Body>", text)
    body = bytes.fromhex(found.group(1))

    def number(field, value):
        return _varint(field << 3) + _varint(value)

    def part(ident, content):
        return _block(1, number(1, ident) + _block(2, content))

    effect = (number(1, 5195353) + _block(2, DCTL_EFFECT.encode()) + _block(3, b"OfxImageEffectContextFilter") + number(4, 1)
              + b"".join(_setting(name, settings[name]) for name in sorted(settings)))
    held = (part(3221225473, number(2, 2)) + part(3221225545, _block(5, DCTL_EFFECT.encode()))
            + part(3221225566, _block(5, f"OfxImageEffectContextFilter_{uuid.uuid4()}_1".encode()))
            + part(3221225571, number(4, 1)) + part(3221225607, _block(21, effect)) + part(3221225682, number(4, 1)))

    def relabelled(content):
        out = b""
        for field, whole, _ in _fields(content):
            if field == 7:  # before it, in field order, goes the label
                out += _block(6, b"MCVault")
            out += _block(10, held) if field == 10 else whole
        return out

    plain = b""
    for field, whole, content in _fields(body[GRADE_HEADER:]):
        if field == 1:
            whole = _block(1, b"".join(_block(7, relabelled(inner)) if f == 7 else w for f, w, inner in _fields(content)))
        plain += whole
    return _with_body(text, found, body, plain)


def node_for(project, node):
    """`node` as this project needs it, or None when its color management leaves no right way to apply it."""
    if "managed" not in str(project.GetSetting("colorScienceMode") or "").lower():
        return node
    # Managed clips reach the node in the timeline's own color space, and have to leave in it.
    space = str(project.GetSetting("colorSpaceTimeline") or "").lower()
    if "davinci" in space and "intermediate" in space:
        return dict(node, footage=DCTL_DAVINCI, output=0, rolloff=False)
    return None


def add_mcvault_node(project, item, node):
    """MCVault's sliders on the clip's Color page node. Returns why they could not be added, or None."""
    wanted, node = node, node_for(project, node)
    if node is not wanted and not any(wanted.get(name) for name in DCTL_SLIDERS):
        return None  # only a conversion, which the project's own color management does
    if node is None:
        return MANAGED
    if not os.path.exists(OFX_GRADE):
        return "MCVault's saved grade is missing, so the clip is there as shot"
    with open(OFX_GRADE, encoding="utf-8") as saved:
        text = node_grade(node, saved.read())
    graph = item.GetNodeGraph()
    with tempfile.TemporaryDirectory(prefix="mcvault-grade-") as folder:
        grade = os.path.join(folder, "mcvault.drx")
        with open(grade, "w", encoding="utf-8") as out:
            out.write(text)
        added = graph and graph.ApplyGradeFromDRX(grade, 0)
    if not added or not any("DCTL" in tool for tool in graph.GetToolsInNode(1) or []):
        return "Resolve would not add MCVault's sliders, so the clip is there as shot"
    return None


def turned_by_resolve(entry, clip):
    """Clockwise degrees Resolve has already turned a file by. It follows the rotation a phone writes into a movie, which
    shows as a size with its sides swapped; turning the clip again put a portrait one on its side."""
    own = int(entry.get("fileRotation") or 0)
    if own % 180 == 0:
        return own
    try:
        width, height = (int(n) for n in str(clip.GetClipProperty("Resolution")).lower().split("x"))
    except ValueError:
        return own
    return own if (width < height) != (int(entry.get("fileWidth") or 1) < int(entry.get("fileHeight") or 1)) else 0


def add_mcraw_ofx(item, settings=None):
    """Put the MCRAW OFX plug-in on a new timeline item, set to `settings`. Returns why it could not, or None."""
    if not os.path.exists(OFX_GRADE):
        return "MCVault's MCRAW OFX grade is missing, so the clip shows its preview only"
    graph = item.GetNodeGraph()
    if settings:
        with open(OFX_GRADE, encoding="utf-8") as saved:
            text = grade_with(settings, saved.read())
        with tempfile.TemporaryDirectory(prefix="mcvault-grade-") as folder:
            grade = os.path.join(folder, "mcraw_ofx.drx")
            with open(grade, "w", encoding="utf-8") as out:
                out.write(text)
            added = graph and graph.ApplyGradeFromDRX(grade, 0)
    else:
        added = graph and graph.ApplyGradeFromDRX(OFX_GRADE, 0)
    if not added:
        return "Resolve would not add the MCRAW OFX plug-in, so the clip shows its preview only"
    # Without the plug-in installed Resolve still takes the grade, and leaves the node empty.
    if not any("MCRAW" in tool for tool in graph.GetToolsInNode(1) or []):
        return "the MCRAW OFX plug-in is not installed in Resolve, so the clip shows its preview only"
    return None


def raw_stem(path):
    """The recording a .mcraw, link or MOV belongs to: their names differ only in the ending."""
    stem = os.path.splitext(os.path.basename(str(path or "")))[0]
    for ending in ("_MCRAW_LINK", "_MCRAW_CARRIER", "_MCRAW_BRIDGE", "_BRIDGE", "_MCRAW"):
        if stem.lower().endswith(ending.lower()):
            return stem[:-len(ending)]
    return stem


# MCRAW OFX draws this much brighter than MCVault does, in stops: measured with a film on, on three clips.
MCRAW_OFX_BRIGHTER = 0.38
DAVINCI_INTERMEDIATE = 9  # MCRAW OFX's own number for that output, and Spektrafilm's name for the same thing:
FILM_INPUT = "DaVinci Intermediate WideGamut"


def set_control(node, setting):
    """One "name=value"; "name=@text" picks from a menu by what it says. False when the node has no such thing."""
    name, value = setting.split("=", 1)
    if not value.startswith("@"):
        node.SetInput(name, float(value))
        return True
    for control in node.GetInputList().values():
        attrs = control.GetAttrs()
        if attrs.get("INPS_ID") == name:
            menu = attrs.get("INPST_ComboControl_String") or {}
            words = [menu[key] for key in sorted(menu)]
            if value[1:] not in words:
                return False
            node.SetInput(name, words.index(value[1:]))
            return True
    return False


def raw_settings(develop, output=None):
    """What MCRAW OFX is set to for MCVault's white balance, exposure and output. Menus are ints."""
    raw = {}
    if output == "davinciIntermediate":
        raw["outputTransform"] = DAVINCI_INTERMEDIATE
    if develop.get("temperature") is not None:
        raw["wbMode"] = 6  # Custom
        raw["wbTemperature"] = float(develop["temperature"])
        raw["wbTint"] = float(develop.get("tint") or 0)
    if develop.get("exposure"):
        raw["exposure"] = float(develop["exposure"])
    return raw


def apply_develop(comp, node, develop, output=None):
    """MCVault's film, white balance and exposure, on the clip's MCRAW OFX node and a Spektrafilm node after it.
    Returns what could not be set, or None. Only once the plug-in has opened its RAW: it then fills in the light the
    clip was shot in, over anything set before."""
    problem, raw = develop.get("leftOut"), raw_settings(develop, output)
    film = develop.get("film")
    if film:
        target = comp.FindTool("MediaOut1")
        comp.Lock()
        try:
            stock = comp.AddTool("ofx.org.spektrafilm", 2, 1)
            joined = stock and stock.ConnectInput("Source", node) and target.ConnectInput("Input", stock)
            if not joined:
                if stock:
                    stock.Delete()
                target.ConnectInput("Input", node)
                stock = None
                problem = "the Spektrafilm plug-in is not installed in Resolve, so the clip has no film"
        finally:
            comp.Unlock()
        if stock:
            raw["outputTransform"] = DAVINCI_INTERMEDIATE
            raw["exposure"] = raw.get("exposure", 0) - MCRAW_OFX_BRIGHTER
            # In order: a category fills the menu its stock is picked from.
            lost = [setting.split("=")[0] for setting in film
                    if not set_control(stock, "inputColorSpace=@" + FILM_INPUT
                                       if setting.startswith("inputColorSpace=") else setting)]
            if lost:
                problem = "Spektrafilm in Resolve did not take " + ", ".join(lost)
    for name, value in raw.items():
        node.SetInput(name, value)
    if any(abs(float(node.GetInput(name) or 0) - value) > 0.01 for name, value in raw.items()):
        problem = problem or "MCRAW OFX did not take the white balance, exposure or output"
    return problem


def keep_off_gpu(node):
    """Opening a saved project crashes Resolve when MCRAW OFX 0.61.00 reads the code in the picture from graphics memory.
    With "Use GPU" off on the node it reopens, and with its picture. Frames are the same, but take about twice as long."""
    node.SetInput("UseGPU", 0)


def add_mcraw_ofx_in_fusion(item):
    """MediaIn > MCRAW OFX > MediaOut on the clip. Returns its composition and node, and why it could not (None when
    it did)."""
    comp = item.AddFusionComp()
    if not comp:
        return None, None, "Resolve would not add a Fusion composition, so the clip shows its preview only"
    comp.Lock()
    try:
        source, target = comp.FindTool("MediaIn1"), comp.FindTool("MediaOut1")
        node = comp.AddTool(MCRAW_OFX, 1, 1)
        if not node:
            return None, None, "the MCRAW OFX plug-in is not installed in Resolve, so the clip shows its preview only"
        # "Use plugin RoD for output size": without it a portrait clip is shrunk into the preview's landscape.
        node.SetInput("AllowResize", 1)
        # Fusion counts a clip's own frames, with 0 where the edit begins. The plug-in would read that as time on the
        # timeline from the clip's first frame: a trimmed clip showed the frames before its in point, and a 30 fps one
        # on a 24 fps timeline ran fast. Count frames, from the clip's start wherever the edit is trimmed to.
        node.SetInput("timingMode", 1)
        keep_off_gpu(node)
        if not (source and target and node.ConnectInput("Source", source) and target.ConnectInput("Input", node)):
            return None, None, "Resolve would not connect the MCRAW OFX node, so the clip shows its preview only"
        node.frameOffset.SetExpression("-%s.GlobalIn" % source.Name)
    finally:
        comp.Unlock()
    return comp, node, None


def check_mcraw_ofx(node, entry):
    """Whether the plug-in opened the clip's own RAW. Returns what is wrong, or None."""
    # The plug-in finds its RAW when a frame is first asked for, by the code in the picture. A render does not
    # make it look, so ask here; it then says which file it read.
    used, image = "", None
    for _ in range(3):
        image = node.Output.GetValue(0)
        used = node.GetInput("wbCapturedSource") or ""
        if used:
            break
    if not used:
        return "MCRAW OFX did not find the RAW"
    if raw_stem(used) != raw_stem(entry["path"]):
        return f"MCRAW OFX opened another clip, {os.path.basename(used)}"
    expected = int(entry.get("rawPixels") or 0)
    if image and expected and image.Width * image.Height < expected * 0.5:
        return "this link was made for the Color page, so Fusion gets a small picture"
    return None


MCRAW_OFX = "ofx.com.motioncam.mcraw.ofx"
KEPT = ("wbMode", "wbTemperature", "wbTint", "exposure", "outputTransform", "timingMode")


def wake(project):
    """Make every MCRAW OFX node on a Fusion page find its RAW again. Returns (woken, already fine, failures).

    The plug-in looks for its RAW when its input is connected. Opening a project does not count, so its clips stay
    black (seen in MCRAW OFX 0.61.00). Connecting the same input again is enough, and changes nothing else."""
    # Never on the timeline in the viewer. There the plug-in and the viewer can end up waiting for each other, and Resolve
    # freezes for good; a clip that is not on screen has never done that. So an empty timeline is shown meanwhile.
    shown, pool = project.GetCurrentTimeline(), project.GetMediaPool()
    folder, at = pool.GetCurrentFolder(), shown.GetCurrentTimecode() if shown else None
    timelines = [project.GetTimelineByIndex(n) for n in range(1, int(project.GetTimelineCount() or 0) + 1)]
    if not timelines:
        return 0, 0, []
    empty = pool.CreateEmptyTimeline("MCVault is waking clips")
    if not empty or not project.SetCurrentTimeline(empty):
        if empty:
            pool.DeleteTimelines([empty])
        return 0, 0, [{"name": project.GetName(), "error": "Resolve would not show an empty timeline, so nothing was changed"}]
    try:
        return wake_timelines(timelines)
    finally:
        if shown:
            project.SetCurrentTimeline(shown)
            if at:
                shown.SetCurrentTimecode(at)
        pool.DeleteTimelines([empty])
        if folder:
            pool.SetCurrentFolder(folder)


def wake_timelines(timelines):
    woken, fine, failures, seen = 0, 0, [], 0
    for timeline in timelines:
        for track in range(1, int(timeline.GetTrackCount("video") or 0) + 1):
            for item in timeline.GetItemListInTrack("video", track) or []:
                for number in range(1, int(item.GetFusionCompCount() or 0) + 1):
                    comp = item.GetFusionCompByIndex(number)
                    nodes = [t for t in (comp.GetToolList() or {}).values() if t.ID == MCRAW_OFX] if comp else []
                    for node in nodes:
                        seen += 1
                        progress(f"waking {seen}: {item.GetName()}")
                        keep_off_gpu(node)
                        # It says so itself when it has no clip; asking it for a picture then takes seconds.
                        lost = str(node.GetInput("stabilizeAvailabilityStatus") or "").startswith("No clip bound")
                        if not lost and node.Output.GetValue(0):
                            fine += 1
                            continue
                        source = node.Source.GetConnectedOutput()
                        if not source:
                            continue  # not in use
                        feeder = source.GetTool()
                        kept = {key: node.GetInput(key) for key in KEPT}
                        comp.Lock()
                        try:
                            node.ConnectInput("Source", None)
                            joined = node.ConnectInput("Source", feeder)
                        finally:
                            comp.Unlock()
                        image = node.Output.GetValue(0)
                        for key, value in kept.items():
                            if value is not None and node.GetInput(key) != value:
                                node.SetInput(key, value)
                        if joined and image:
                            woken += 1
                        else:
                            failures.append({"name": item.GetName(), "error": f"still has no picture on {timeline.GetName()}"})
    return woken, fine, failures


def find_timeline(project, name):
    for index in range(1, int(project.GetTimelineCount() or 0) + 1):
        timeline = project.GetTimelineByIndex(index)
        if timeline and timeline.GetName() == name:
            return timeline
    return None


def replace_on_timeline(pool, timeline, imported, failures):
    """Put each imported clip where the same recording sits on the timeline, at the same start and length.

    Returns the entries placed and their new timeline items, in step.
    """
    placed, new_items = [], []
    for entry, clip in imported:
        wanted = raw_stem(entry.get("source") or entry.get("path") or entry.get("name"))
        old = None
        for item in timeline.GetItemListInTrack("video", 1) or []:
            media = item.GetMediaPoolItem()
            if media and raw_stem(media.GetClipProperty("File Path")) == wanted:
                old = item
                break
        if not old:
            failures.append({"name": describe_clip(entry), "error": "it is no longer on the timeline"})
            continue
        start, length, media = int(old.GetStart()), int(old.GetDuration()), old.GetMediaPoolItem()
        skip = max(0, int(old.GetLeftOffset() or 0))
        first = int(entry.get("start", 0)) + skip
        last = min(int(entry["end"]) + 1, first + length)

        def put(media_item, begin, end):
            return pool.AppendToTimeline([{"mediaPoolItem": media_item, "startFrame": begin, "endFrame": end,
                                           "mediaType": 1, "trackIndex": 1, "recordFrame": start}])

        if not timeline.DeleteClips([old] + list(old.GetLinkedItems() or []), False):
            failures.append({"name": describe_clip(entry), "error": "Resolve would not remove the old clip"})
            continue
        added = put(clip, first, last)
        if not added or not added[0]:
            put(media, skip, skip + length)
            failures.append({"name": describe_clip(entry),
                             "error": "Resolve would not place the DNG frames; the movie was put back"})
            continue
        # The sound that follows starts where the picture does.
        placed.append((dict(entry, start=first, end=last - 1, soundStart=skip, trimStart=None, trimEnd=None), clip))
        new_items.append(added[0])
    return placed, new_items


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
                     "sequences, movies and stills by hand and set Zoom X in the Inspector.",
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

    if manifest.get("wake"):
        project = resolve.GetProjectManager().GetCurrentProject()
        if not project:
            write_result(result_path, {"ok": False, "error": "No project is open in Resolve."})
            return 1
        woken, fine, failures = wake(project)
        write_result(result_path, {"ok": True, "project": project.GetName(), "woken": woken, "awake": fine,
                                   "failures": failures})
        return 0

    items = manifest.get("items") or []
    if not items:
        write_result(result_path, {"ok": False, "error": "Nothing to send."})
        return 1

    progress("opening the project")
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

    # A new project gets the send's timeline geometry. An existing project keeps its settings: changing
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

    replace_name = manifest.get("replaceTimeline")
    timeline = find_timeline(project, replace_name) if replace_name else None
    if replace_name and not timeline:
        write_result(result_path, {
            "ok": False,
            "error": f"The timeline {replace_name!r} is not in the project open in Resolve. Open that project, "
                     "then try again.",
        })
        return 1

    pool = project.GetMediaPool()
    root = pool.GetRootFolder()
    bin_folder = pool.AddSubFolder(root, manifest.get("bin") or "MCVault Send") or root
    pool.SetCurrentFolder(bin_folder)

    # A still holds for one second at the rate the timeline will actually run at: the project's own in
    # an open project, the send's in a new one (set just above).
    still_frames = max(1, int(round(project_frames_per_second(project, manifest.get("fps", "24")))))

    imported = []
    failures = []
    review_failures = []
    for number, entry in enumerate(items, start=1):
        progress(f"importing {number}/{len(items)}: {describe_clip(entry)}")
        route = route_of(entry)
        try:
            if route == "dngSequence":
                if not entry.get("pattern"):
                    failures.append({"name": describe_clip(entry), "error": "no DNG pattern"})
                    continue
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
                # built. Movies carry their own rate, and a still has none: both are left alone.
                clips[0].SetClipProperty("FPS", str(entry.get("fps") or manifest.get("fps", "24")))
            else:
                source = entry.get("path")
                if not source or not os.path.exists(source):
                    failures.append({"name": describe_clip(entry), "error": "file is missing"})
                    continue
                # A plain path: a movie imports as the file it is, and a single picture as a still -- the
                # FilePath/StartIndex form is for image sequences only.
                clips = pool.ImportMedia([source])
                if not clips:
                    failures.append({
                        "name": describe_clip(entry),
                        "error": "Resolve imported no still" if route == "still" else "Resolve imported no media",
                    })
                    continue
                if route == "still":
                    entry = dict(entry, start=0, end=still_frames - 1)
            imported.append((entry, clips[0]))
            # On the media-pool clip, before the timeline is built, so the timeline's copy has it too.
            refused = apply_review(clips[0], entry["review"]) if entry.get("review") else []
            if refused:
                review_failures.append({"name": describe_clip(entry), "error": ", ".join(refused)})
        except Exception as exc:  # noqa: BLE001 - one clip must not stop the batch
            failures.append({"name": describe_clip(entry), "error": str(exc)})

    if not imported:
        write_result(result_path, {
            "ok": False,
            "error": "Nothing could be imported into Resolve (DNG sequences, movies or stills).",
            "failures": failures,
        })
        return 1

    # Build the timeline from everything at once, in the order sent. If Resolve refuses that and stills are
    # in it, build it from the moving clips and append each still on its own: a still that will not go on
    # the timeline stays in the bin and is reported, and the rest of the send still lands.
    timeline_name = manifest.get("timeline") or manifest["project"]
    progress(f"building the timeline from {len(imported)} clip(s)")

    def timeline_clip(entry, clip):
        return dict(source_range(entry), mediaPoolItem=clip)

    placed = list(imported)
    replaced_items = None
    if replace_name:
        project.SetCurrentTimeline(timeline)
        placed, replaced_items = replace_on_timeline(pool, timeline, imported, failures)
    else:
        timeline = pool.CreateTimelineFromClips(
            timeline_name, [timeline_clip(entry, clip) for entry, clip in placed])
    stills = [pair for pair in imported if route_of(pair[0]) == "still"]
    if not timeline and stills:
        moving = [pair for pair in imported if route_of(pair[0]) != "still"]
        if moving:
            timeline = pool.CreateTimelineFromClips(
                timeline_name, [timeline_clip(entry, clip) for entry, clip in moving])
        else:
            timeline = pool.CreateEmptyTimeline(timeline_name)
        placed = list(moving)
        if timeline:
            project.SetCurrentTimeline(timeline)
            for entry, clip in stills:
                try:
                    appended = pool.AppendToTimeline([timeline_clip(entry, clip)])
                except Exception as exc:  # noqa: BLE001
                    appended, reason = None, str(exc)
                else:
                    reason = "Resolve would not put the still on the timeline"
                if appended:
                    placed.append((entry, clip))
                else:
                    failures.append({
                        "name": describe_clip(entry),
                        "error": f"{reason}; it is in the bin {manifest.get('bin') or 'MCVault Send'!r}",
                    })
    if not timeline:
        write_result(result_path, {
            "ok": False,
            "error": "Resolve imported the media but did not create the timeline.",
            "failures": failures,
        })
        return 1
    if not placed:
        write_result(result_path, {
            "ok": False,
            "error": (failures[-1]["error"] if replace_name and failures else
                      "Resolve imported the stills into the bin but would not put any on the timeline."),
            "failures": failures,
        })
        return 1

    # Every video item gets the desqueeze explicitly; the DNG's DefaultScale is ignored by Resolve. Movies
    # and stills get zoom 1, and the recorded rotation like any other clip.
    timeline_items = replaced_items if replace_name else timeline.GetItemListInTrack("video", 1) or []
    progress(f"setting zoom and rotation on {len(timeline_items)} item(s)")
    applied = []
    for index, item in enumerate(timeline_items):
        entry = placed[index][0] if index < len(placed) else {}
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
            if index < len(placed):
                rotation = (rotation - turned_by_resolve(entry, placed[index][1])) % 360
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
            "route": route_of(entry) if entry else None,
            "zoomX": zoom_x,
            "zoomY": zoom_y,
            "applied": bool(ok),
        })

    with_node = [(entry, item) for (entry, _clip), item in zip(placed, timeline_items)
                 if entry.get("node") and route_of(entry) in ("dngSequence", "movie")]
    missing = install_dctl(project) if with_node else None
    for number, (entry, item) in enumerate(with_node, start=1):
        progress(f"sliders {number}/{len(with_node)}")
        try:
            problem = missing or add_mcvault_node(project, item, entry["node"])
        except Exception as exc:  # noqa: BLE001 - one clip must not stop the batch
            problem = str(exc)
        if problem:
            failures.append({"name": describe_clip(entry), "error": problem, "plugin": False, "arrived": True})

    with_ofx = [(entry, item) for (entry, _clip), item in zip(placed, timeline_items)
                if route_of(entry) == "ofxMovie"]
    to_check = []
    for number, (entry, item) in enumerate(with_ofx, start=1):
        progress(f"plug-in {number}/{len(with_ofx)}")
        comp = node = None
        develop = entry.get("develop") or {}
        try:
            if entry.get("ofxPage") == "fusion":
                comp, node, problem = add_mcraw_ofx_in_fusion(item)
            else:
                problem = add_mcraw_ofx(item, raw_settings(develop, entry.get("output")))
                if not problem and develop.get("leftOut"):
                    failures.append({"name": describe_clip(entry), "error": develop["leftOut"], "plugin": False, "arrived": True})
        except Exception as exc:  # noqa: BLE001 - one clip must not stop the batch
            problem = str(exc)
        if problem:
            failures.append({"name": describe_clip(entry), "error": problem, "plugin": True})
        elif node:
            to_check.append((entry, comp, node))
    for number, (entry, comp, node) in enumerate(to_check, start=1):
        progress(f"checking {number}/{len(to_check)}")
        try:
            problem = check_mcraw_ofx(node, entry)
        except Exception as exc:  # noqa: BLE001
            problem = str(exc)
        if problem:
            failures.append({"name": describe_clip(entry), "error": problem, "plugin": True})
        elif entry.get("develop") or entry.get("output"):
            try:
                problem = apply_develop(comp, node, entry.get("develop") or {}, entry.get("output"))
            except Exception as exc:  # noqa: BLE001
                problem = str(exc)
            if problem:
                # The RAW is there and only a setting is not: the DNG frames would not mend that.
                failures.append({"name": describe_clip(entry), "error": problem, "plugin": False, "arrived": True})

    # Audio is best-effort: the mount writes <stem>.wav beside the frames. A missing or
    # refused audio import must not turn a working picture into a failed send. Stills have none.
    audio_notes = []
    record = 0
    for index, (entry, _clip) in enumerate(placed):
        progress(f"sound {index + 1}/{len(placed)}")
        first, last = used_range(entry)
        frames = last - first + 1
        sound_start, used = 0, frames
        if route_of(entry) != "still" and entry.get("audio") and os.path.exists(entry["audio"]):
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
                    if video_item:
                        rate = project_frames_per_second(project, manifest.get("fps", "24"))
                        sound_start, frames = sound_part(entry, sound[0], int(video_item.GetDuration()), rate)
                    appended = pool.AppendToTimeline([{
                        "mediaPoolItem": sound[0],
                        "startFrame": sound_start,
                        "endFrame": sound_start + frames,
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
        record += used

    manager.SaveProject()
    write_result(result_path, {
        "ok": True,
        "project": project.GetName(),
        "timeline": timeline.GetName(),
        "items": applied,
        "audio": audio_notes,
        "failures": failures,
        "reviewFailures": review_failures,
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
