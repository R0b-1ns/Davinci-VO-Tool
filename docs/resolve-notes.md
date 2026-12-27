# Ce que Resolve 21.1 fait vraiment

Mesuré dans le projet `VO_TEST` (25 i/s, début à 01:00:00:00).

- `GetEndFrame()` : fin exclue. Le point Out de `GetMarkInOut()` est inclus.
- `SetRenderSettings` : `MarkIn` et `MarkOut` sont absolus, et `MarkOut` est inclus. In 250, Out 749 donne 500 images.
- Régler `MarkIn`/`MarkOut` ou appeler `LoadRenderPreset` efface les points In/Out du montage. L'app les remet.
- `LoadRenderPreset` ne remet pas le dossier d'export. L'app le lit dans le préréglage exporté.
- `ExportRenderPreset(nom, chemin)` crée un dossier `chemin` contenant `<nom>.xml`.
- `GetSetting("timelineFrameRate")` rend « 25.0 », pas « 25 ».
- Sur la page Deliver réglée sur « timeline entière », les points In/Out ne sont pas lisibles : l'aperçu couvre alors toute la timeline.

## Pose (`AppendToTimeline`)

- Pour un WAV, `startFrame` et `endFrame` comptent en images de la timeline. `endFrame` est exclu.
- La pose marche aussi depuis la page Deliver.
- `GetSourceStartFrame()` peut rendre une image de moins (112 pour 113) : c'est un arrondi, `GetSourceStartTime()` est juste.
- Un WAV est compté à la cadence du **projet**, pas de la timeline (mesuré : timeline 29,97 dans un projet 25). Sa propriété FPS ne se change pas. `startFrame` est arrondi à l'image du WAV : l'app cale donc chaque bloc sur une image du projet dans le fichier assemblé. Vérifié : le son posé tombe à l'instant attendu (écart < 1 ms).
