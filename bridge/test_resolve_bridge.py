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


class FakeProject:
    def __init__(self, timeline, status="Complete", preset_saves=True):
        self.timeline = timeline
        self.status = status
        self.preset_saves = preset_saves
        self.calls = []
        self.jobs = ["job-user"]
        self.settings = None

    def GetName(self): return "Projet"
    def GetCurrentTimeline(self): return self.timeline
    def GetCurrentRenderFormatAndCodec(self): return {"format": "mov", "codec": "ProRes422HQ"}
    def GetCurrentRenderMode(self): return 0

    def SaveAsNewRenderPreset(self, name):
        self.calls.append(("SaveAsNewRenderPreset", name))
        return self.preset_saves

    def LoadRenderPreset(self, name):
        self.calls.append(("LoadRenderPreset", name))
        self.timeline.marks = {}  # comme Resolve 21.1
        return True

    def DeleteRenderPreset(self, name):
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

    def StartRendering(self, ids, isInteractiveMode=False):
        self.calls.append(("StartRendering", tuple(ids)))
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
    ("LoadRenderPreset", "VO_TMP_RESTORE"),
    ("SetCurrentRenderFormatAndCodec", "mov", "ProRes422HQ"),
    ("SetCurrentRenderMode", 0),
    ("SetRenderSettings", {"TargetDir": "/Users/moi/Exports"}),
    ("DeleteRenderPreset", "VO_TMP_RESTORE"),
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
        self.assertEqual(project.calls, [("SaveAsNewRenderPreset", "VO_TMP_RESTORE")])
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


if __name__ == "__main__":
    unittest.main()
