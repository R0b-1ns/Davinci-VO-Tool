"""Lien entre VO et DaVinci Resolve.

Usage : resolve_bridge.py <info|export|place>, paramètres JSON sur stdin.
Répond une ligne JSON par message : {"progress": n}, {"ok": ...} ou {"error": code, "detail": ...}.
"""
import json
import os
import signal
import sys
import tempfile
import time
import xml.etree.ElementTree as ElementTree

RESTORE_PRESET = "VO_TMP_RESTORE"
PREVIEW_LONG_SIDE = 1280
RUNNING = ("Ready", "Ready for background render", "Rendering")


class BridgeError(Exception):
    def __init__(self, code, detail=""):
        super().__init__(f"{code}: {detail}")
        self.code = code
        self.detail = detail


def current(resolve):
    if resolve is None:
        raise BridgeError("resolve_unavailable")
    project = resolve.GetProjectManager().GetCurrentProject()
    timeline = project.GetCurrentTimeline() if project else None
    if timeline is None:
        raise BridgeError("no_timeline")
    return project, timeline


def info(resolve):
    project, timeline = current(resolve)
    start, end = timeline.GetStartFrame(), timeline.GetEndFrame()
    marks = timeline.GetMarkInOut() or {}
    marks = marks.get("video") or marks.get("audio") or {}
    return {
        "projectName": project.GetName(),
        "timelineName": timeline.GetName(),
        "timelineID": timeline.GetUniqueId(),
        "fps": str(timeline.GetSetting("timelineFrameRate")),
        "mediaFps": str(project.GetSetting("timelineFrameRate")),
        "startFrame": start,
        "endFrame": end,
        # Fin exclue, comme GetEndFrame ; le point Out de Resolve est inclus.
        "rangeStart": start + marks["in"] if "in" in marks else start,
        "rangeEnd": start + marks["out"] + 1 if "out" in marks else end,
    }


def preview_size(timeline):
    width = int(timeline.GetSetting("timelineResolutionWidth"))
    height = int(timeline.GetSetting("timelineResolutionHeight"))
    scale = min(1, PREVIEW_LONG_SIDE / max(width, height))
    return tuple(max(2, round(side * scale / 2) * 2) for side in (width, height))


def saved_target_dir(resolve, preset):
    """Dossier d'export de l'utilisateur : un préréglage le contient, mais Resolve ne le recharge pas."""
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "preset")
        resolve.ExportRenderPreset(preset, path)
        try:
            root = ElementTree.parse(os.path.join(path, preset + ".xml"))
        except (OSError, ElementTree.ParseError):
            raise BridgeError("render_failed", "Impossible de relire tes réglages d'export.")
        return root.findtext(".//RecordTargetDir") or ""


def restore_after_crash(resolve, project, preset):
    """Un export coupé net (Resolve fermé, Mac éteint) laisse le préréglage : on le remet avant d'en refaire un."""
    if preset not in (project.GetRenderPresetList() or []):
        return
    target = saved_target_dir(resolve, preset)
    if not project.LoadRenderPreset(preset):
        raise BridgeError("render_failed", f"Tes réglages d'export sont gardés dans le préréglage « {preset} ». "
                          "Recharge-le sur la page Deliver, puis supprime-le.")
    if target:
        project.SetRenderSettings({"TargetDir": target})
    project.DeleteRenderPreset(preset)


def restore_marks(timeline, marks):
    """Régler une plage d'export ou recharger un préréglage efface les points In/Out."""
    last = timeline.GetEndFrame() - timeline.GetStartFrame() - 1
    for kind in ("video", "audio"):
        saved = marks.get(kind) or {}
        if saved:
            timeline.SetMarkInOut(saved.get("in", 0), saved.get("out", last), kind)


def stop_render(project, job, timeout=15):
    """Export interrompu : arrête notre rendu, jamais celui d'un autre, avant de remettre les réglages."""
    if project.GetRenderJobStatus(job).get("JobStatus") != "Rendering" or not project.IsRenderingInProgress():
        return
    project.StopRendering()
    deadline = time.monotonic() + timeout
    while project.IsRenderingInProgress() and time.monotonic() < deadline:
        time.sleep(0.1)


def export(resolve, target_dir, emit, poll=0.5):
    project, timeline = current(resolve)
    if project.IsRenderingInProgress():
        raise BridgeError("render_busy")
    details = info(resolve)
    page = resolve.GetCurrentPage()
    marks = timeline.GetMarkInOut() or {}
    # Un nom par projet : ne jamais remettre les réglages d'un autre.
    preset = f"{RESTORE_PRESET}_{project.GetUniqueId()}"
    restore_after_crash(resolve, project, preset)
    codec = project.GetCurrentRenderFormatAndCodec()
    mode = project.GetCurrentRenderMode()
    if not project.SaveAsNewRenderPreset(preset):
        restore_marks(timeline, marks)
        raise BridgeError("render_failed", "Impossible de sauvegarder tes réglages d'export.")

    job, target = None, ""
    try:
        target = saved_target_dir(resolve, preset)
        name = f"apercu-{time.strftime('%Y%m%d-%H%M%S')}"
        width, height = preview_size(timeline)
        settings = {
            "SelectAllFrames": False,
            "MarkIn": details["rangeStart"],
            "MarkOut": details["rangeEnd"] - 1,
            "TargetDir": target_dir,
            "CustomName": name,
            "ExportVideo": True,
            "ExportAudio": True,
            "FormatWidth": width,
            "FormatHeight": height,
            "AudioCodec": "aac",
        }
        ready = (
            project.SetCurrentRenderMode(1)
            and project.SetCurrentRenderFormatAndCodec("mp4", "H264")
            and project.SetRenderSettings(settings)
        )
        if not ready:
            raise BridgeError("render_failed", "Resolve a refusé les réglages de l'aperçu.")
        job = project.AddRenderJob()
        if not job or not project.StartRendering([job]):
            raise BridgeError("render_failed", "Resolve n'a pas lancé l'export.")
        while True:
            status = project.GetRenderJobStatus(job)
            emit(int(status.get("CompletionPercentage", 0)))
            if status.get("JobStatus") not in RUNNING:
                break
            time.sleep(poll)
        if status.get("JobStatus") != "Complete":
            raise BridgeError("render_failed", status.get("Error") or status.get("JobStatus", ""))
        return {"info": details, "previewPath": os.path.join(target_dir, name + ".mp4")}
    finally:
        if job:
            stop_render(project, job)
            project.DeleteRenderJob(job)
        restored = project.LoadRenderPreset(preset)
        if codec.get("codec"):  # vide quand l'API ne connaît pas le codec : le préréglage l'a déjà remis
            project.SetCurrentRenderFormatAndCodec(codec["format"], codec["codec"])
        project.SetCurrentRenderMode(mode)
        if target:
            project.SetRenderSettings({"TargetDir": target})
        if restored:  # sinon c'est la seule copie de ses réglages
            project.DeleteRenderPreset(preset)
        resolve.OpenPage(page)
        restore_marks(timeline, marks)


def source_frames(clip):
    """Durée demandée à AppendToTimeline : endFrame est exclu."""
    return clip["endFrame"] - clip["startFrame"]


def check_timeline(found, request):
    expected, previous = request["expected"], request.get("previous") or {}
    if found["timelineID"] != expected["timelineID"]:
        raise BridgeError("wrong_timeline", expected["timelineName"])
    # Une VO qui dépasse la fin allonge le montage : ce n'est pas un changement de l'utilisateur.
    same = (
        found["fps"] == expected["fps"]
        and found["startFrame"] == expected["startFrame"]
        and found["endFrame"] in (expected["endFrame"], previous.get("endFrame"))
    )
    if not same and not request.get("force"):
        raise BridgeError("timeline_changed")


def disable_tracks(timeline, item_ids, last):
    """Coupe les pistes 1 à `last` qui ne contiennent que ces clips."""
    for index in range(1, last + 1):
        found = {item.GetUniqueId() for item in timeline.GetItemListInTrack("audio", index) or []}
        if found and found <= set(item_ids):
            timeline.SetTrackEnable("audio", index, False)


def place(resolve, request):
    project, timeline = current(resolve)
    details = info(resolve)
    check_timeline(details, request)
    pool = project.GetMediaPool()
    media = pool.ImportMedia([request["file"]])
    if not media:
        raise BridgeError("place_failed", "Resolve n'a pas importé le fichier de la VO.")

    clips = request["clips"]
    existing = timeline.GetTrackCount("audio")
    try:
        for lane in range(max(clip["lane"] for clip in clips) + 1):
            if not timeline.AddTrack("audio", "mono") or timeline.GetTrackCount("audio") != existing + lane + 1:
                raise BridgeError("place_failed", "Resolve n'a pas créé la piste VO.")
            timeline.SetTrackName("audio", existing + lane + 1, "VO" if lane == 0 else f"VO {lane + 1}")
        items = pool.AppendToTimeline([{
            "mediaPoolItem": media[0],
            "startFrame": clip["sourceStart"],
            "endFrame": clip["sourceStart"] + clip["sourceFrames"],
            "mediaType": 2,
            "trackIndex": existing + clip["lane"] + 1,
            "recordFrame": clip["recordFrame"],
        } for clip in clips]) or []
        wanted = [(clip["recordFrame"], clip["frames"]) for clip in clips]
        found = [(item.GetStart(), item.GetDuration()) for item in items if item]
        # Cadences différentes : la durée posée ne peut pas toujours tomber juste.
        slack = 0 if details["fps"] == details["mediaFps"] else 1
        if len(found) != len(wanted) or any(
            start != at or abs(length - frames) > slack
            for (start, length), (at, frames) in zip(found, wanted)
        ):
            raise BridgeError("place_failed", f"Positions obtenues : {found}. Attendues : {wanted}.")
    except Exception:
        for index in range(timeline.GetTrackCount("audio"), existing, -1):
            timeline.DeleteTrack("audio", index)
        raise
    disable_tracks(timeline, (request.get("previous") or {}).get("itemIDs", []), existing)
    return {
        "timelineID": timeline.GetUniqueId(),
        "itemIDs": [item.GetUniqueId() for item in items],
        "endFrame": timeline.GetEndFrame(),
    }


def send(message):
    print(json.dumps(message, ensure_ascii=False), flush=True)


def main():
    # L'app annule par SIGTERM : on le note, et l'export s'arrête à sa prochaine étape puis nettoie.
    cancelled = []
    signal.signal(signal.SIGTERM, lambda *_: cancelled.append(True))

    def progress(percent):
        if cancelled:
            raise BridgeError("cancelled")
        send({"progress": percent})

    try:
        params = json.loads(sys.stdin.read() or "{}")
        import DaVinciResolveScript

        resolve = DaVinciResolveScript.scriptapp("Resolve")
        command = sys.argv[1]
        if command == "info":
            result = info(resolve)
        elif command == "export":
            result = export(resolve, params["targetDir"], progress)
        elif command == "place":
            result = place(resolve, params)
        else:
            raise BridgeError("unknown_command", command)
        send({"ok": result})
    except BridgeError as error:
        send({"error": error.code, "detail": error.detail})
    except Exception as error:
        send({"error": "unexpected", "detail": f"{type(error).__name__}: {error}"})


if __name__ == "__main__":
    main()
