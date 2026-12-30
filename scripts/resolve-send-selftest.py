#!/usr/bin/env python3
"""Drive Resources/resolve/mcvault_send.py against a fake Resolve scripting module.

Resolve itself is never contacted: `DaVinciResolveScript` is replaced in-process by the recorder below, so
this proves the helper's branching (which route imports how, which item gets an FPS, which source range a
still takes, what happens when Resolve refuses a still), not that Resolve accepts the calls. The real
end-to-end check needs DaVinci Resolve Studio open and is done by hand.

    python3 scripts/resolve-send-selftest.py

Uses scripts/fixtures/resolve-send-mixed.json (synthetic names) with `{root}` pointed at a scratch folder.
"""
import copy
import importlib.util
import json
import sys
import tempfile
import types
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
HELPER = REPO / "Resources/resolve/mcvault_send.py"
FIXTURE = REPO / "scripts/fixtures/resolve-send-mixed.json"


class Item:
    """A media-pool item."""

    def __init__(self, source):
        self.source = source
        self.properties = {}
        self.metadata = {}
        self.flags = []
        self.color = ""
        self.refuse_metadata = False

    def GetMetadata(self, key):
        return self.metadata.get(key, "")

    def SetMetadata(self, values):
        if self.refuse_metadata:
            return False
        self.metadata.update(values)
        return True

    def GetFlagList(self):
        return list(self.flags)

    def AddFlag(self, color):
        self.flags.append(color)
        return True

    def GetClipColor(self):
        return self.color

    def SetClipColor(self, color):
        self.color = color
        return True

    def SetClipProperty(self, key, value):
        self.properties[key] = value
        return True

    def GetClipProperty(self, key):
        return self.source if isinstance(self.source, str) else self.source["FilePath"]

    def is_still(self):
        return isinstance(self.source, str) and self.source.lower().endswith((".jpg", ".png", ".heic"))


class TimelineItem:
    def __init__(self, clip, start):
        self.clip = clip
        self.start = start
        self.props = {}

    def SetProperties(self, props):
        self.props.update(props)
        return True

    def GetStart(self):
        return self.start

    def GetDuration(self):
        return self.frames

    def GetLeftOffset(self):
        return self.spec["startFrame"]

    def GetMediaPoolItem(self):
        return self.clip

    def GetLinkedItems(self):
        return []

    def GetName(self):
        return str(self.clip.source)


class Timeline:
    def __init__(self, name):
        self.name = name
        self.video = []
        self.audio = []
        self.linked = []

    def GetItemListInTrack(self, kind, index):
        return list(self.video if kind == "video" else self.audio)

    def SetClipsLinked(self, items, on):
        self.linked.append(tuple(items))
        return True

    def GetName(self):
        return self.name

    def DeleteClips(self, items, ripple):
        self.video = [v for v in self.video if v not in items]
        return True

    def add(self, spec):
        clip = spec["mediaPoolItem"]
        frames = spec["endFrame"] - spec["startFrame"]
        if spec.get("mediaType") == 2:
            item = TimelineItem(clip, spec.get("recordFrame", 86400))
            self.audio.append(item)
        else:
            start = spec.get("recordFrame", 86400 + sum(v.frames for v in self.video))
            item = TimelineItem(clip, start)
            item.frames = frames
            item.spec = spec
            self.video.append(item)
            self.video.sort(key=lambda v: v.start)
        return item


class Pool:
    def __init__(self, refuse_stills_in_create=False, refuse_still_append=False):
        self.imports = []
        self.timelines = []
        self.current = None
        self.refuse_stills_in_create = refuse_stills_in_create
        self.refuse_still_append = refuse_still_append

    def GetRootFolder(self):
        return "root"

    def AddSubFolder(self, parent, name):
        self.bin = name
        return name

    def SetCurrentFolder(self, folder):
        return True

    def ImportMedia(self, sources):
        self.imports.append(sources)
        return [Item(sources[0] if isinstance(sources[0], str) else dict(sources[0]))]

    def CreateTimelineFromClips(self, name, specs):
        if self.refuse_stills_in_create and any(s["mediaPoolItem"].is_still() for s in specs):
            return None
        timeline = Timeline(name)
        for spec in specs:
            timeline.add(spec)
        self.timelines.append(timeline)
        self.current = timeline
        return timeline

    def CreateEmptyTimeline(self, name):
        timeline = Timeline(name)
        self.timelines.append(timeline)
        self.current = timeline
        return timeline

    def AppendToTimeline(self, specs):
        if self.refuse_still_append and any(s["mediaPoolItem"].is_still() for s in specs):
            return None
        return [self.current.add(spec) for spec in specs]


class Project:
    def __init__(self, name, pool, rate="24"):
        self.name = name
        self.pool = pool
        self.settings = {"timelineFrameRate": rate}

    def SetSettings(self, settings):
        self.settings.update(settings)
        return True

    def GetSetting(self, key):
        return self.settings.get(key)

    def GetMediaPool(self):
        return self.pool

    def GetTimelineCount(self):
        return len(self.pool.timelines)

    def GetTimelineByIndex(self, index):
        return self.pool.timelines[index - 1]

    def SetCurrentTimeline(self, timeline):
        self.pool.current = timeline
        return True

    def GetName(self):
        return self.name


class Manager:
    def __init__(self, pool, current_rate):
        self.pool = pool
        self.current = Project("Open Project", pool, current_rate)
        self.created = None

    def CreateProject(self, name):
        self.created = Project(name, self.pool)
        return self.created

    def GetCurrentProject(self):
        return self.current

    def SaveProject(self):
        return True


class Resolve:
    def __init__(self, manager):
        self.manager = manager

    def IsStudio(self):
        return True

    def GetVersionString(self):
        return "fake"

    def GetProjectManager(self):
        return self.manager


def load_helper():
    spec = importlib.util.spec_from_file_location("mcvault_send", HELPER)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run(manifest, root, current_rate="24", pool=None, **pool_options):
    pool = pool or Pool(**pool_options)
    manager = Manager(pool, current_rate)
    fake = types.ModuleType("DaVinciResolveScript")
    fake.scriptapp = lambda name: Resolve(manager)
    sys.modules["DaVinciResolveScript"] = fake
    manifest_path = root / "manifest.json"
    result_path = root / "result.json"
    manifest_path.write_text(json.dumps(manifest))
    code = load_helper().main(["mcvault_send.py", str(manifest_path), str(result_path)])
    return code, json.loads(result_path.read_text()), pool


def fixture(root):
    text = FIXTURE.read_text().replace("{root}", str(root))
    manifest = json.loads(text)
    for entry in manifest["items"]:
        for key in ("path", "audio"):
            if entry.get(key):
                Path(entry[key]).parent.mkdir(parents=True, exist_ok=True)
                Path(entry[key]).write_bytes(b"\0")
    return manifest


def check(condition, message):
    if not condition:
        raise AssertionError(message)
    print(f"ok  {message}")


def main():
    with tempfile.TemporaryDirectory(prefix="mcvault-resolve-selftest-") as tmp:
        root = Path(tmp)
        base = fixture(root)

        # 1. A new project with all three routes.
        code, result, pool = run(copy.deepcopy(base), root)
        check(code == 0 and result["ok"], "mixed send succeeds")
        check([i["route"] for i in result["items"]] == ["dngSequence", "movie", "still"],
              "the timeline holds a DNG sequence, a movie and a still, in order")
        dng_import, movie_import, still_import = pool.imports[0], pool.imports[1], pool.imports[2]
        check(isinstance(dng_import[0], dict) and dng_import[0]["StartIndex"] == 1, "DNG imports as a sequence")
        check(movie_import == [base["items"][1]["path"]], "movie imports by plain path")
        check(still_import == [base["items"][2]["path"]], "still imports by plain path, not as a sequence")
        timeline = pool.timelines[0]
        clips = [v.clip for v in timeline.video]
        check(clips[0].properties.get("FPS") == "24", "the DNG sequence gets its FPS")
        check("FPS" not in clips[1].properties, "the movie keeps its own rate")
        check("FPS" not in clips[2].properties, "no FPS is set on the still")
        check(timeline.video[2].spec["startFrame"] == 0 and timeline.video[2].spec["endFrame"] == 24,
              "the still holds one second (24 frames, endFrame exclusive)")
        check(timeline.video[0].spec["endFrame"] == 4, "the DNG range is unchanged (end + 1)")
        check(timeline.video[2].props.get("RotationAngle") == 270.0, "the still's rotation is applied")
        check(len(timeline.audio) == 1 and len(result["audio"]) == 1, "only the DNG sequence brings audio")

        # 2. The open project at 30 fps: the still holds 30 frames there.
        current = copy.deepcopy(base)
        current["useCurrentProject"] = True
        code, result, pool = run(current, root, current_rate="30")
        check(code == 0 and pool.timelines[0].video[2].spec["endFrame"] == 30,
              "in an open 30 fps project the still holds 30 frames")

        # 3. Resolve refuses a still in the timeline and on append: the rest lands, the still is reported.
        code, result, pool = run(copy.deepcopy(base), root, refuse_stills_in_create=True, refuse_still_append=True)
        check(code == 0 and result["ok"], "a refused still does not fail the send")
        check([i["route"] for i in result["items"]] == ["dngSequence", "movie"], "the moving clips still land")
        check(any(f["name"] == "20260314_091502" and "bin" in f["error"] for f in result["failures"]),
              "the refused still is reported, and said to be in the bin")
        check(pool.imports[2] == [base["items"][2]["path"]], "the refused still was imported into the bin")

        # 4. Refused in the timeline but accepted on append: it goes on after the moving clips.
        code, result, pool = run(copy.deepcopy(base), root, refuse_stills_in_create=True)
        check(code == 0 and [i["route"] for i in result["items"]] == ["dngSequence", "movie", "still"],
              "a still Resolve refuses in CreateTimelineFromClips is appended instead")

        # 5. Stills only, and none will go on a timeline: a clear failure, not a traceback.
        stills = copy.deepcopy(base)
        stills["items"] = [stills["items"][2]]
        code, result, pool = run(stills, root, refuse_stills_in_create=True, refuse_still_append=True)
        check(code == 1 and not result["ok"] and "stills" in result["error"],
              "a stills-only send that cannot be placed fails clearly")

        # 6. A manifest from before routes: pattern means DNG, path means movie.
        legacy = copy.deepcopy(base)
        legacy["items"] = [dict(i) for i in legacy["items"][:2]]
        for entry in legacy["items"]:
            entry.pop("route")
        code, result, pool = run(legacy, root)
        check(code == 0 and [i["route"] for i in result["items"]] == ["dngSequence", "movie"],
              "a manifest without routes still sends")

        # 7. Review details land on the media-pool clip; an unreviewed clip is left alone.
        reviewed = copy.deepcopy(base)
        review = {"flag": "Green", "color": "Pink", "keywords": ["night", "4 stars"], "comments": "Best take"}
        reviewed["items"][0]["review"] = review
        code, result, pool = run(reviewed, root)
        clips = [v.clip for v in pool.timelines[0].video]
        check(code == 0 and clips[0].flags == ["Green"] and clips[0].color == "Pink"
              and clips[0].metadata == {"Keywords": "night,4 stars", "Comments": "Best take"},
              "flag, colour, keywords and comments reach the clip")
        check(not clips[1].flags and not clips[1].color and not clips[1].metadata, "an unreviewed clip is untouched")
        check(result["reviewFailures"] == [], "nothing is reported when Resolve took it all")

        # 7b. DNG frames take a movie's place on its timeline: same start and length, neighbours untouched.
        swap = copy.deepcopy(base)
        stem = "A001"
        first = dict(swap["items"][1], name=stem, route="movie", path=str(root / f"{stem}_MCRAW_LINK.mov"), start=0, end=3)
        Path(first["path"]).write_bytes(b"\0")
        swap["items"] = [first, swap["items"][1]]
        code, result, pool = run(swap, root)
        before = [(v.start, v.frames) for v in pool.timelines[0].video]
        frames = dict(base["items"][0], name=stem, source=f"/v/{stem}.mcraw", start=1, end=4)
        code, result, pool = run({**base, "useCurrentProject": True, "items": [frames],
                                  "replaceTimeline": swap["timeline"]}, root, pool=pool)
        video = pool.timelines[0].video
        check(code == 0 and not result["failures"] and len(pool.timelines) == 1, "a replacement adds no timeline")
        check([(v.start, v.frames) for v in video] == before, "the frames sit where the movie was, as long as it was")
        check(isinstance(video[0].clip.source, dict) and video[1].clip.source == swap["items"][1]["path"],
              "only the clip asked for is replaced")
        code, result, pool = run({**base, "useCurrentProject": True, "items": [frames], "replaceTimeline": "gone"}, root)
        check(code == 1 and "gone" in result["error"] and not pool.imports, "a missing timeline stops before importing")

        # 8. What an editor already set in Resolve is kept, and a repeat send adds nothing twice.
        helper = load_helper()
        clip = Item("x.mov")
        clip.flags, clip.color = ["Blue"], "Teal"
        clip.metadata = {"Keywords": "Night, hero", "Comments": "mine"}
        for _ in range(2):
            check(helper.apply_review(clip, review) == [], "existing details do not count as refused")
        check(clip.color == "Teal" and clip.flags == ["Blue", "Green"]
              and clip.metadata == {"Keywords": "Night,hero,4 stars", "Comments": "mine"},
              "existing colour, comment and keywords are kept; only new ones are added")

        # 9. A refusal is named and does not fail the clip.
        clip = Item("y.mov")
        clip.refuse_metadata = True
        check(helper.apply_review(clip, review) == ["keywords", "comments"], "refused details are named")
        check(clip.flags == ["Green"] and clip.color == "Pink", "the rest is still applied")
    print("resolve-send selftest: all passed")


if __name__ == "__main__":
    main()
