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
import os
import re
import struct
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


class Control:
    def __init__(self, name, menu):
        self.attrs = {"INPS_ID": name, "INPST_ComboControl_String": {float(i + 1): word for i, word in enumerate(menu)}}

    def GetAttrs(self):
        return self.attrs


class Expression:
    expression = None

    def SetExpression(self, text):
        self.expression = text


class Tool:
    """A Fusion node: it remembers its settings, and what is wired into it."""

    MENUS = {"inputColorSpace": ["Apple Log", "DaVinci Intermediate WideGamut"], "filmCategory": ["Still", "Slide"],
             "film": ["Provia", "Velvia"]}

    def __init__(self, name):
        self.ID, self.Name, self.values, self.source, self.frameOffset = name, name, {}, None, Expression()

    def SetInput(self, name, value):
        self.values[name] = value

    def GetInput(self, name):
        return self.values.get(name)

    def GetInputList(self):
        return {i: Control(name, menu) for i, (name, menu) in enumerate(self.MENUS.items())}

    def ConnectInput(self, _name, source):
        self.source = source
        return True


class Comp:
    def __init__(self, without=None):
        self.without, self.tools = without, {"MediaIn1": Tool("MediaIn1"), "MediaOut1": Tool("MediaOut1")}

    locked = False

    def Lock(self):
        self.locked = True

    def Unlock(self):
        self.locked = False

    def FindTool(self, name):
        return self.tools.get(name)

    def GetToolList(self):
        return dict(enumerate(self.tools.values()))

    def AddTool(self, name, _x, _y):
        if name == self.without:
            return None
        return self.tools.setdefault(name, Tool(name))


class FusionItem:
    def __init__(self, comp):
        self.comp = comp

    def AddFusionComp(self):
        return self.comp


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
        # 10. A trimmed clip: all of it is imported, the part goes on the timeline, and its sound starts with it.
        part = {**copy.deepcopy(base["items"][0]), "start": 0, "end": 99, "trimStart": 30, "trimEnd": 49}
        check(helper.source_range(part) == {"startFrame": part["start"] + 30, "endFrame": part["start"] + 50},
              "a part is counted from the clip's first frame")
        check(helper.source_range({**part, "trimStart": None, "trimEnd": None})["endFrame"] == part["end"] + 1,
              "without points all of the clip is used")
        code, result, pool = run({**base, "items": [part]}, root)
        check(code == 0 and pool.timelines[0].video[0].frames == 20, "the timeline gets the part")

        # The sound is counted in its own rate, not the timeline's.
        sound = Item("x.wav")
        sound.GetClipProperty = lambda key: "30.0"
        thirty = {"fps": "30.0098", "trimStart": 50}
        check(helper.sound_part(thirty, sound, 56, 24.0) == (50, 70), "a 30 fps clip's sound starts and ends with its picture")
        check(helper.sound_part({"fps": "30.0098"}, sound, 142, 24.0) == (0, 178), "and is not cut short when untrimmed")
        sound.GetClipProperty = lambda key: ""
        check(helper.sound_part({"fps": "24", "trimStart": 5}, sound, 20, 24.0) == (5, 20), "without a rate the timeline's is used")

        # 11. Develop settings on the Fusion page: what is set, in what order, and what is said when it does not take.
        comp = Comp()
        node, problem = helper.add_mcraw_ofx_in_fusion(FusionItem(comp))[1:]
        check(problem is None and node.values["timingMode"] == 1 and node.frameOffset.expression == "-MediaIn1.GlobalIn",
              "the plug-in counts the clip's own frames, from where the edit begins")
        check(node.values["UseGPU"] == 0, "the plug-in stays off the GPU, or Resolve crashes when the project is opened again")
        film = ["inputColorSpace=@Apple Log", "filmCategory=@Slide", "film=@Velvia", "process=1", "grainAmount=1.5000"]
        develop = {"film": film, "temperature": 5200, "tint": -5, "exposure": 0.5}
        check(helper.apply_develop(comp, node, develop) is None, "every setting takes")
        stock = comp.tools["ofx.org.spektrafilm"]
        check(stock.values == {"inputColorSpace": 1, "filmCategory": 1, "film": 1, "process": 1, "grainAmount": 1.5}
              and list(stock.values)[:3] == ["inputColorSpace", "filmCategory", "film"], "menus are picked by name, in order")
        check(node.values["outputTransform"] == 9 and node.values["wbMode"] == 6 and node.values["wbTemperature"] == 5200
              and node.values["wbTint"] == -5 and abs(node.values["exposure"] - 0.12) < 1e-9, "the RAW is set to match")
        check(comp.tools["MediaOut1"].source is stock and stock.source is node, "the film comes after the RAW")
        comp = Comp()
        node = helper.add_mcraw_ofx_in_fusion(FusionItem(comp))[1]
        lost = helper.apply_develop(comp, node, {"film": ["film=@Not there"], "exposure": 0})
        check("film" in lost, "a stock Resolve's plug-in lacks is named")
        comp = Comp(without="ofx.org.spektrafilm")
        node = helper.add_mcraw_ofx_in_fusion(FusionItem(comp))[1]
        check("not installed" in helper.apply_develop(comp, node, {"film": film, "exposure": 0.5})
              and node.values["exposure"] == 0.5 and "outputTransform" not in node.values
              and comp.tools["MediaOut1"].source is node, "without Spektrafilm the clip still shows its RAW")
        # The same on the Color page, where the settings are written into the saved grade.
        class Graph:
            def ApplyGradeFromDRX(self, path, _mode):
                self.grade = Path(path).read_text()
                return True

            def GetToolsInNode(self, _n):
                return ["MCRAW OFX"]

        graph, saved = Graph(), Path(helper.OFX_GRADE).read_text()
        item = types.SimpleNamespace(GetNodeGraph=lambda: graph)

        def settings(text):
            data = bytes.fromhex(text.split("<Body>")[1].split("<")[0])
            check(int.from_bytes(data[6:8], "little") + 256 == int.from_bytes(data[8:11], "little") >> 3 == len(data) - 11,
                  "the grade says its own size")
            data = data[11:]
            for number, ident in helper.GRADE_PATH:
                data = next(c for n, _w, c in helper._fields(data)
                            if n == number and (ident is None or next(helper._fields(c))[2] == ident))
            held = [[c for _n, _w, c in helper._fields(c)] for n, _w, c in helper._fields(data) if n == 5]
            return {name.decode(): value for name, value in held}

        check(helper.add_mcraw_ofx(item) is None and graph.grade == saved, "as shot, the saved grade goes on as it is")
        wanted = helper.raw_settings({"temperature": 5800, "tint": -4, "exposure": 1.25}, "davinciIntermediate")
        check(helper.add_mcraw_ofx(item, wanted) is None, "a grade with settings goes on")
        before, after = settings(saved), settings(graph.grade)
        check(after["outputTransform"] == bytes([0x22, 2, 8, 18]) and after["wbMode"] == bytes([0x22, 2, 8, 12])
              and after["exposure"] == b"\x11" + struct.pack("<d", 1.25) and after["wbTint"] == b"\x11" + struct.pack("<d", -4),
              "output, white balance and exposure are set")
        check(all(after[name] == value for name, value in before.items() if name != "wbMode"), "and nothing else changes")
        comp = Comp()
        node = helper.add_mcraw_ofx_in_fusion(FusionItem(comp))[1]
        check(helper.apply_develop(comp, node, {}, "davinciIntermediate") is None and node.values["outputTransform"] == 9
              and "exposure" not in node.values, "the output alone can be set on the Fusion page")

        # 11b. MCVault's own node: what is written, that Resolve can find the file, and what a managed project gets.
        class Plain:
            def __init__(self, mode="davinciYRGB", space=""):
                self.values, self.refreshed = {"colorScienceMode": mode, "colorSpaceTimeline": space}, 0

            def GetSetting(self, key):
                return self.values.get(key, "")

            def RefreshLUTList(self):
                self.refreshed += 1

        graph.GetToolsInNode = lambda _n: ["OFX: DCTL"]
        node = {"footage": 2, "output": 2, "temperature": 4200, "tint": 3, "shotTemperature": 6500, "shotTint": 0,
                "exposure": 1.25, "contrast": 12, "rolloff": True}
        check(helper.add_mcvault_node(Plain(), item, node) is None, "MCVault's sliders go on")
        body = bytes.fromhex(graph.grade.split("<Body>")[1].split("<")[0])
        check(int.from_bytes(body[6:8], "little") + 256 == int.from_bytes(body[8:11], "little") >> 3 == len(body) - 11,
              "the grade says its own size")

        def inner(data, *path):
            for number in path:
                data = next(c for n, _w, c in helper._fields(data) if n == number)
            return data

        placed = inner(body[11:], 1, 7)
        check(inner(placed, 6) == b"MCVault", "the node is called MCVault")
        parts = [inner(c, 2) for n, _w, c in helper._fields(inner(placed, 10)) if n == 1]
        effect = next(inner(p, 21) for p in parts if any(n == 21 for n, _w, _c in helper._fields(p)))
        held = {}
        for n, _w, c in helper._fields(effect):
            if n == 5:
                name, value = [x for _n, _w, x in helper._fields(c)]
                held[name.decode()] = value
        check(held["DCTLs"] == helper._block(5, b"MCVault/MCVault v1.dctl"), "it names the file as Resolve lists it")
        check(held["sliderFloatParam0"] == b"\x11" + struct.pack("<d", 4200) and held["sliderFloatParam2"] == b"\x11" + struct.pack("<d", 1.25)
              and held["sliderFloatParam3"] == b"\x11" + struct.pack("<d", 12) and held["comboBoxParam1"] == bytes([0x22, 2, 8, 4]),
              "the sliders start where Develop left them")
        listed = re.findall(r"DEFINE_UI_PARAMS\((\w+), .*?, DCTLUI_(\w+?)(?:_FLOAT)?,", (HELPER.parent / helper.DCTL).read_text())
        check([sum(k == kind for _n, k in listed) for kind in ("SLIDER", "COMBO_BOX", "CHECK_BOX")]
              == [len(helper.DCTL_SLIDERS), len(helper.DCTL_MENUS), 1], "the file has the controls the script sets")
        check(helper.node_for(Plain("davinciYRGBColorManagedv2", "DaVinci WG/Intermediate"), node)["footage"] == 1,
              "in a managed project the sliders work in the timeline's space")
        check("color management" in helper.add_mcvault_node(Plain("davinciYRGBColorManagedv2", "Rec.709 Gamma 2.4"), item, node),
              "and where they can't, the clip is left as shot and it says so")
        graph.grade = None
        check(helper.add_mcvault_node(Plain("davinciYRGBColorManagedv2", "Rec.709 (Scene)"), item, {"footage": 2, "output": 2}) is None
              and graph.grade is None, "a clip as shot is left to the project's color management")
        luts = root / "luts"
        luts.mkdir()
        os.environ["MCVAULT_LUT_FOLDER"] = str(luts)
        project = Plain()
        check(helper.install_dctl(project) is None and helper.install_dctl(project) is None and project.refreshed == 1
              and (luts / "MCVault" / helper.DCTL).read_bytes() == (HELPER.parent / helper.DCTL).read_bytes(),
              "the file is put in Resolve's LUT folder once")
        wanting = copy.deepcopy(base)
        wanting["items"][1]["node"] = node
        code, result, pool = run(wanting, root)
        check(code == 0 and len(result["items"]) == 3 and [f.get("arrived") for f in result["failures"]] == [True],
              "a clip whose sliders do not take still arrives, and is named")
        del os.environ["MCVAULT_LUT_FOLDER"]

        # 11c. A portrait movie: Resolve has turned it already, unless it has not.
        for shown, turned, wanted in (("2160x3840", 270, 0), ("3840x2160", 270, 90), ("2160x3840", 0, 270)):
            sideways = copy.deepcopy(base)
            sideways["items"] = [dict(base["items"][1], rotation=turned, fileRotation=270, fileWidth=3840, fileHeight=2160)]
            kept, Item.GetClipProperty = Item.GetClipProperty, lambda self, key, shown=shown: shown if key == "Resolution" else self.source
            try:
                code, result, pool = run(sideways, root)
            finally:
                Item.GetClipProperty = kept
            check(code == 0 and pool.timelines[0].video[0].props.get("RotationAngle", 0) % 360 == wanted,
                  f"a turn of {turned} on a file Resolve shows as {shown} is a rotation angle of {wanted}")

        # 12. A reopened project: the plug-in has let go of its RAW until its input is connected again.
        shown = []

        def asleep(broken=False):
            comp = Comp()
            node = helper.add_mcraw_ofx_in_fusion(FusionItem(comp))[1]
            node.ID, node.found = helper.MCRAW_OFX, False
            node.values.update(wbMode=6, wbTemperature=5200, exposure=-0.38)
            join = node.ConnectInput

            def connect(name, source):
                shown.append(shelf.shown)
                node.found = source is not None and not broken
                node.values["wbTemperature"] = 4800  # it fills in the as-shot value as it opens
                return join(name, source)

            node.ConnectInput = connect
            node.Output = type("Output", (), {"GetValue": lambda _s, _t: "picture" if node.found else None})()
            node.Source = type("Input", (), {"GetConnectedOutput": lambda _s: type("O", (), {"GetTool": lambda _o: node.source})()})()
            return comp, node

        class Woken:
            def __init__(self, comp):
                self.comp = comp

            def GetFusionCompCount(self):
                return 1 if self.comp else 0

            def GetFusionCompByIndex(self, _n):
                return self.comp

            def GetName(self):
                return "clip"

        class Reel:
            def __init__(self, items):
                self.items = items

            def GetTrackCount(self, _kind):
                return 1

            def GetItemListInTrack(self, _kind, _n):
                return self.items

            def GetName(self):
                return "reel"

        (one, first), (two, second), (three, _) = asleep(), asleep(), asleep(broken=True)
        second.found = True
        before = second.source
        reel = Reel([Woken(one), Woken(two), Woken(three), Woken(None)])
        steps = []

        class Shelf:
            """A project that notes which timeline is on screen."""

            def __init__(self):
                self.shown = reel

            def GetTimelineCount(self):
                return 1

            def GetTimelineByIndex(self, _n):
                return reel

            def GetCurrentTimeline(self):
                return self.shown

            def SetCurrentTimeline(self, timeline):
                self.shown = timeline
                return True

            def GetMediaPool(self):
                return self

            def GetCurrentFolder(self):
                return "bin"

            def SetCurrentFolder(self, folder):
                steps.append(folder)

            def CreateEmptyTimeline(self, _name):
                return "empty"

            def DeleteTimelines(self, timelines):
                steps.append(timelines)

        shelf = Shelf()
        reel.GetCurrentTimecode = lambda: "01:00:05:00"
        reel.SetCurrentTimecode = steps.append
        woken, fine, lost = helper.wake(shelf)
        check(set(shown) == {"empty"}, "no clip is touched while it is on screen")
        check(shelf.shown is reel and steps == ["01:00:05:00", ["empty"], "bin"], "the timeline, playhead and bin come back")
        check((woken, fine, len(lost)) == (1, 1, 1), "clips without a picture are woken, and one that stays black is named")
        check(first.values["wbTemperature"] == 5200 and first.source is one.tools["MediaIn1"], "their settings and wiring stay")
        check(second.values["wbTemperature"] == 5200 and second.source is before, "a clip that is fine is left alone")
        check(first.values["UseGPU"] == second.values["UseGPU"] == 0, "and the project can be opened again")
    print("resolve-send selftest: all passed")


if __name__ == "__main__":
    main()
