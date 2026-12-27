import os
import tempfile
import unittest

import resolve_bridge as bridge


class FakeTimeline:
    def __init__(self, marks=None, width="1920", height="1080"):
        self.marks = marks or {}
        self.settings = {
            "timelineFrameRate": "25",
            "timelineResolutionWidth": width,
            "timelineResolutionHeight": height,
        }

    def GetName(self): return "Montage"
    def GetUniqueId(self): return "tl-1"
    def GetStartFrame(self): return 90000
    def GetEndFrame(self): return 91500
    def GetMarkInOut(self): return self.marks

    def SetMarkInOut(self, first, last, kind="all"):
        kinds = ("video", "audio") if kind == "all" else (kind,)
        self.marks = {**self.marks, **{k: {"in": first, "out": last} for k in kinds}}
        return True
    def GetSetting(self, key): return self.settings[key]


PRESET = "VO_TMP_RESTORE_p1"


class FakeProject:
    def __init__(self, timeline, status="Complete", preset_saves=True):
        self.timeline = timeline
        self.status = status
        self.preset_saves = preset_saves
        self.calls = []
        self.jobs = ["job-user"]
        self.settings = None
        self.rendering = False
        self.codec = "ProRes422HQ"
        self.presets = ["YouTube"]
        self.preset_loads = True

    def GetName(self): return "Projet"
    def GetUniqueId(self): return "p1"
    def GetRenderPresetList(self): return list(self.presets)
    def GetSetting(self, key): return self.media_fps
    media_fps = "25"
    def GetCurrentTimeline(self): return self.timeline
    def GetCurrentRenderFormatAndCodec(self): return {"format": "mov", "codec": self.codec}
    def GetCurrentRenderMode(self): return 0

    def SaveAsNewRenderPreset(self, name):
        self.calls.append(("SaveAsNewRenderPreset", name))
        if not self.preset_saves or name in self.presets:
            return False
        self.presets.append(name)
        return True

    def LoadRenderPreset(self, name):
        self.calls.append(("LoadRenderPreset", name))
        self.timeline.marks = {}  # comme Resolve 21.1
        return self.preset_loads

    def DeleteRenderPreset(self, name):
        self.presets.remove(name)
        self.calls.append(("DeleteRenderPreset", name))
        return True

    def SetCurrentRenderFormatAndCodec(self, fmt, codec):
        self.calls.append(("SetCurrentRenderFormatAndCodec", fmt, codec))
        return True

    def SetCurrentRenderMode(self, mode):
        self.calls.append(("SetCurrentRenderMode", mode))
        return True

    def SetRenderSettings(self, settings):
        if "MarkIn" in settings:
            self.settings = settings
            self.timeline.marks = {}  # comme Resolve 21.1
        else:
            self.calls.append(("SetRenderSettings", settings))
        return True

    def AddRenderJob(self):
        self.jobs.append("job-vo")
        return "job-vo"

    def IsRenderingInProgress(self): return self.rendering

    def StopRendering(self):
        self.calls.append(("StopRendering",))
        self.rendering = False

    def StartRendering(self, ids, isInteractiveMode=False):
        self.calls.append(("StartRendering", tuple(ids)))
        self.rendering = self.status == "Rendering"
        return True

    def GetRenderJobStatus(self, job):
        return {"JobStatus": self.status, "CompletionPercentage": 100, "Error": "disque plein"}

    def DeleteRenderJob(self, job):
        self.jobs.remove(job)
        return True


class FakeResolve:
    def __init__(self, project):
        self.project = project

    def GetProjectManager(self): return self

    def ExportRenderPreset(self, name, path):
        # Resolve crée un dossier à ce chemin et y range <nom>.xml
        os.makedirs(path)
        with open(os.path.join(path, name + ".xml"), "w") as f:
            f.write("<P><RecordTargetDir>/Users/moi/Exports</RecordTargetDir></P>")
        return True

    def GetCurrentProject(self): return self.project
    def GetCurrentPage(self): return "edit"

    def OpenPage(self, page):
        self.project.calls.append(("OpenPage", page))
        return True


RESTORED = [
    ("LoadRenderPreset", PRESET),
    ("SetCurrentRenderFormatAndCodec", "mov", "ProRes422HQ"),
    ("SetCurrentRenderMode", 0),
    ("SetRenderSettings", {"TargetDir": "/Users/moi/Exports"}),
    ("DeleteRenderPreset", PRESET),
    ("OpenPage", "edit"),
]


class InfoTests(unittest.TestCase):
    def info(self, marks=None):
        return bridge.info(FakeResolve(FakeProject(FakeTimeline(marks))))

    def test_range_uses_in_out_relative_to_start(self):
        i = self.info({"video": {"in": 240, "out": 480}})
        self.assertEqual((i["rangeStart"], i["rangeEnd"]), (90240, 90481))

    def test_range_defaults_to_whole_timeline(self):
        i = self.info()
        self.assertEqual((i["rangeStart"], i["rangeEnd"]), (90000, 91500))

    def test_only_in_mark_runs_to_the_end(self):
        i = self.info({"video": {"in": 240}})
        self.assertEqual((i["rangeStart"], i["rangeEnd"]), (90240, 91500))

    def test_no_timeline(self):
        with self.assertRaises(bridge.BridgeError) as caught:
            bridge.info(FakeResolve(FakeProject(None)))
        self.assertEqual(caught.exception.code, "no_timeline")

    def test_resolve_closed(self):
        with self.assertRaises(bridge.BridgeError) as caught:
            bridge.info(None)
        self.assertEqual(caught.exception.code, "resolve_unavailable")


class ExportTests(unittest.TestCase):
    def export(self, project):
        self.progress = []
        with tempfile.TemporaryDirectory() as folder:
            return bridge.export(FakeResolve(project), folder, self.progress.append, poll=0)

    def test_export_restores_render_state_on_success(self):
        project = FakeProject(FakeTimeline())
        result = self.export(project)
        self.assertEqual(project.calls[-6:], RESTORED)
        self.assertTrue(result["previewPath"].endswith(".mp4"))
        self.assertEqual(self.progress[-1], 100)

    def test_export_restores_render_state_on_failure(self):
        project = FakeProject(FakeTimeline(), status="Failed")
        with self.assertRaises(bridge.BridgeError) as caught:
            self.export(project)
        self.assertEqual(caught.exception.code, "render_failed")
        self.assertIn("disque plein", caught.exception.detail)
        self.assertEqual(project.calls[-6:], RESTORED)

    def test_interrupted_export_stops_its_render_then_restores(self):
        # Annuler, ou fermer l'app : l'écriture de la progression échoue.
        for error in (bridge.BridgeError("cancelled"), BrokenPipeError()):
            project = FakeProject(FakeTimeline(), status="Rendering")

            def emit(_):
                raise error

            with self.assertRaises(type(error)), tempfile.TemporaryDirectory() as folder:
                bridge.export(FakeResolve(project), folder, emit, poll=0)
            self.assertEqual(project.calls[-7:], [("StopRendering",)] + RESTORED)
            self.assertEqual(project.jobs, ["job-user"])

    def test_settings_left_by_a_crash_are_restored_first(self):
        project = FakeProject(FakeTimeline())
        project.presets.append(PRESET)
        self.export(project)
        self.assertEqual(project.calls[:4], [
            ("LoadRenderPreset", PRESET), ("SetRenderSettings", {"TargetDir": "/Users/moi/Exports"}),
            ("DeleteRenderPreset", PRESET), ("SaveAsNewRenderPreset", PRESET)])
        self.assertEqual(project.presets, ["YouTube"])

    def test_saved_settings_are_kept_when_they_cannot_be_reloaded(self):
        project = FakeProject(FakeTimeline())
        project.preset_loads = False
        self.export(project)
        self.assertIn(PRESET, project.presets)

    def test_refuses_to_start_during_another_render(self):
        project = FakeProject(FakeTimeline())
        project.rendering = True
        with self.assertRaises(bridge.BridgeError) as caught:
            self.export(project)
        self.assertEqual(caught.exception.code, "render_busy")
        self.assertEqual(project.calls, [])

    def test_codec_unknown_to_the_api_is_left_to_the_preset(self):
        project = FakeProject(FakeTimeline())
        project.codec = ""
        self.export(project)
        self.assertNotIn(("SetCurrentRenderFormatAndCodec", "mov", ""), project.calls)

    def test_export_restores_in_out_marks(self):
        marks = {"video": {"in": 240, "out": 480}, "audio": {"in": 250, "out": 490}}
        for status in ("Complete", "Failed"):
            timeline = FakeTimeline(marks)
            try:
                self.export(FakeProject(timeline, status=status))
            except bridge.BridgeError:
                pass
            self.assertEqual(timeline.marks, marks)

    def test_export_leaves_no_marks_when_there_were_none(self):
        timeline = FakeTimeline()
        self.export(FakeProject(timeline))
        self.assertEqual(timeline.marks, {})

    def test_export_deletes_only_its_own_job(self):
        project = FakeProject(FakeTimeline())
        self.export(project)
        self.assertEqual(project.jobs, ["job-user"])
        self.assertIn(("StartRendering", ("job-vo",)), project.calls)

    def test_nothing_is_changed_when_state_cannot_be_saved(self):
        project = FakeProject(FakeTimeline(), preset_saves=False)
        with self.assertRaises(bridge.BridgeError):
            self.export(project)
        self.assertEqual(project.calls, [("SaveAsNewRenderPreset", PRESET)])
        self.assertIsNone(project.settings)

    def test_vertical_timeline_keeps_its_shape(self):
        project = FakeProject(FakeTimeline(width="1080", height="1920"))
        self.export(project)
        self.assertEqual(
            (project.settings["FormatWidth"], project.settings["FormatHeight"]), (720, 1280))

    def test_export_covers_the_range(self):
        project = FakeProject(FakeTimeline({"video": {"in": 240, "out": 480}}))
        self.export(project)
        self.assertEqual((project.settings["MarkIn"], project.settings["MarkOut"]), (90240, 90480))
        self.assertFalse(project.settings["SelectAllFrames"])


class FakeItem:
    def __init__(self, uid, start, frames):
        self.uid, self.start, self.frames = uid, start, frames

    def GetUniqueId(self): return self.uid
    def GetStart(self): return self.start
    def GetDuration(self): return self.frames


class FakeEdit(FakeTimeline):
    """Timeline avec des pistes audio, et le Media Pool qui va avec."""

    def __init__(self, shift=0, refuse=False):
        super().__init__()
        self.tracks = [{"name": "Audio 1", "sub": "stereo", "on": True, "items": [FakeItem("musique", 90000, 1500)]}]
        self.frames = bridge.source_frames
        self.shift, self.refuse, self.count, self.end = shift, refuse, 0, 91500

    def GetEndFrame(self): return self.end
    def GetTrackCount(self, kind): return len(self.tracks)

    def AddTrack(self, kind, sub):
        self.tracks.append({"name": "", "sub": sub, "on": True, "items": []})
        return True

    def DeleteTrack(self, kind, index):
        del self.tracks[index - 1]
        return True

    def SetTrackName(self, kind, index, name):
        self.tracks[index - 1]["name"] = name
        return True

    def SetTrackEnable(self, kind, index, on):
        self.tracks[index - 1]["on"] = on
        return True

    def GetItemListInTrack(self, kind, index): return self.tracks[index - 1]["items"]

    def ImportMedia(self, paths): return [paths[0]]

    def AppendToTimeline(self, clips):
        if self.refuse:
            return []
        added = []
        for clip in clips:
            assert clip["mediaType"] == 2
            self.count += 1
            item = FakeItem(f"vo-{self.count}", clip["recordFrame"] + self.shift, self.frames(clip))
            self.tracks[clip["trackIndex"] - 1]["items"].append(item)
            self.end = max(self.end, item.start + item.frames)
            added.append(item)
        return added


CLIPS = [
    {"block": 0, "sourceStart": 0, "sourceFrames": 100, "frames": 100, "recordFrame": 90000, "lane": 0},
    {"block": 1, "sourceStart": 113, "sourceFrames": 150, "frames": 150, "recordFrame": 90100, "lane": 1},
    {"block": 2, "sourceStart": 276, "sourceFrames": 50, "frames": 50, "recordFrame": 90200, "lane": 0},
]


class PlaceTests(unittest.TestCase):
    def setUp(self):
        self.edit = FakeEdit()

    def place(self, previous=None, force=False, clips=CLIPS, media_fps="25", **changed):
        project = FakeProject(self.edit)
        project.media_fps = media_fps
        project.GetMediaPool = lambda: self.edit
        resolve = FakeResolve(project)
        expected = {**bridge.info(resolve), **changed}
        return bridge.place(resolve, {
            "file": "/x/vo.wav", "clips": clips, "expected": expected, "previous": previous, "force": force})

    def names(self): return [track["name"] for track in self.edit.tracks]

    def test_creates_one_mono_track_per_lane(self):
        placed = self.place()
        self.assertEqual(self.names(), ["Audio 1", "VO", "VO 2"])
        self.assertEqual([t["sub"] for t in self.edit.tracks[1:]], ["mono", "mono"])
        self.assertEqual([i.start for i in self.edit.tracks[1]["items"]], [90000, 90200])
        self.assertEqual([i.start for i in self.edit.tracks[2]["items"]], [90100])
        self.assertEqual(placed, {"timelineID": "tl-1", "itemIDs": ["vo-1", "vo-2", "vo-3"], "endFrame": 91500})

    def test_other_project_rate_uses_source_frames(self):
        # 100 images à 25 i/s = 119,88 à 29,97 : Resolve arrondit, à une image près
        self.edit.frames = lambda clip: bridge.source_frames(clip) * 25 // 30
        clips = [{**CLIPS[0], "sourceFrames": 120}]
        self.place(clips=clips, media_fps=30.0)
        self.assertEqual(self.edit.tracks[1]["items"][0].frames, 100)

    def test_one_frame_off_is_refused_at_the_same_rate(self):
        self.edit.frames = lambda clip: bridge.source_frames(clip) + 1
        with self.assertRaises(bridge.BridgeError):
            self.place()

    def test_one_frame_off_is_accepted_when_rates_differ(self):
        self.edit.frames = lambda clip: bridge.source_frames(clip) + 1
        self.place(media_fps=30.0)

    def test_media_rate_is_the_project_rate(self):
        project = FakeProject(self.edit)
        project.media_fps = 29.97
        self.assertEqual(bridge.info(FakeResolve(project))["mediaFps"], "29.97")

    def test_never_appends_to_existing_track(self):
        self.edit.tracks[0]["name"] = "VO"
        self.place()
        self.assertEqual(len(self.edit.tracks[0]["items"]), 1)
        self.assertEqual(len(self.edit.tracks), 3)

    def test_wrong_timeline_refused_even_with_force(self):
        with self.assertRaises(bridge.BridgeError) as caught:
            self.place(force=True, timelineID="autre", timelineName="Bonne")
        self.assertEqual((caught.exception.code, caught.exception.detail), ("wrong_timeline", "Bonne"))
        self.assertEqual(len(self.edit.tracks), 1)

    def test_changed_duration_or_fps_needs_force(self):
        for changed in ({"endFrame": 91000}, {"startFrame": 0}, {"fps": "30.0"}):
            with self.assertRaises(bridge.BridgeError) as caught:
                self.place(**changed)
            self.assertEqual(caught.exception.code, "timeline_changed")
        self.assertEqual(len(self.edit.tracks), 1)
        self.place(force=True, endFrame=91000)
        self.assertEqual(len(self.edit.tracks), 3)

    def test_own_overrun_is_not_a_change(self):
        late = [{**CLIPS[0], "recordFrame": 91450}]
        previous = self.place(clips=late)
        self.assertEqual(previous["endFrame"], 91550)
        self.place(previous=previous, endFrame=91500)

    def test_disables_previous_vo_only_after_success(self):
        previous = self.place()
        self.edit.refuse = True
        with self.assertRaises(bridge.BridgeError):
            self.place(previous=previous)
        self.assertEqual([t["on"] for t in self.edit.tracks], [True, True, True])
        self.edit.refuse = False
        self.place(previous=previous)
        self.assertEqual([t["on"] for t in self.edit.tracks], [True, False, False, True, True])

    def test_previous_track_found_by_item_ids(self):
        previous = self.place()
        self.edit.tracks[1]["name"] = "Ma voix"
        self.edit.tracks.insert(0, self.edit.tracks.pop(1))
        self.place(previous=previous)
        self.assertEqual([t["on"] for t in self.edit.tracks], [False, True, False, True, True])

    def test_previous_track_with_foreign_clips_left_alone(self):
        previous = self.place()
        self.edit.tracks[1]["items"].append(FakeItem("bruitage", 91000, 10))
        self.place(previous=previous)
        self.assertEqual([t["on"] for t in self.edit.tracks], [True, True, False, True, True])

    def test_failure_removes_only_new_tracks(self):
        for edit in (FakeEdit(shift=1), FakeEdit(refuse=True)):
            self.edit = edit
            with self.assertRaises(bridge.BridgeError) as caught:
                self.place()
            self.assertEqual(caught.exception.code, "place_failed")
            self.assertEqual(self.names(), ["Audio 1"])


if __name__ == "__main__":
    unittest.main()
