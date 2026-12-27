# VO

A Mac app for recording a voice-over on a DaVinci Resolve edit, block by block, while watching the video. The audio can be cleaned up by [Cleanvoice](https://cleanvoice.ai), then it is placed on a new track of your timeline.

The app's interface is in French. The French labels are quoted below with their meaning.

## Requirements

- macOS 15 or later
- DaVinci Resolve Studio 21.1
- To build: Xcode and a code signing certificate (a free one, created in Xcode with your Apple account, is enough)
- Optional: a Cleanvoice API key

## Install

```bash
packaging/build.sh && packaging/install.sh
```

In Resolve: `Workspace > Scripts > VO`. If the entry is missing, restart Resolve. You can also open the app from `~/Applications`.

## Use

1. In Resolve, open your timeline. Set In and Out points to work on just one section.
2. Launch VO. The preview is exported while you paste your script or import a `.txt` file. **An empty line separates two blocks.** Then click "Continuer" (Continue).
   A timecoded transcript (lines starting with `00:04`) also works: the timecodes are removed and each sentence becomes a block. A new sentence is a line that starts with a capital letter or follows a `.`, `!` or `?`. The timecodes are not used to place the voice.
3. Choose your microphone and check that the level bar moves.
4. Press **REC**, then speak after the countdown.
5. Click **Terminer…** (Finish), then either "Nettoyer et poser la VO" (clean with Cleanvoice and place; the billed minutes are shown first) or "Poser le son brut" (place the raw audio, free).

While recording:

| Key | Action |
|---|---|
| Space | Next block |
| R | Redo this block |
| Esc | Stop |

To redo an earlier block, select it in the list on the right, then press REC. The "Blocs" button hides the list.

To change the script during a session, click "Modifier le texte" (Edit script). Each take follows its block, even if you add, move or reword blocks. A reworded block is marked "Texte modifié" (text changed) so you can decide whether to record it again. No take is deleted: if you put a removed block back with the same text, its take comes back.

The script sits beside a vertical video and below a horizontal one.

### Headphones

- "Retour micro" (mic monitoring) lets you hear yourself. Wired headphones are best, because Bluetooth adds a delay. It does not affect the recording. It is off at every launch, turns off when the audio output changes, and is refused on the Mac's built-in speakers to avoid feedback.
- "Son vidéo" (video sound) also needs headphones, otherwise the microphone picks up the video.

### On the timeline

The voice-over goes on a new track named "VO". Your own tracks are not modified. If you place it a second time, the previous VO track is muted, not deleted. A block that is longer than its slot goes on a "VO 2" track.

Quitting the app during the export stops it and restores your export settings.

## Cleanvoice

Paste your API key on the final screen. It is stored in the macOS Keychain. Your voice is sent to Cleanvoice only when you choose "Nettoyer et poser la VO". Audio that has already been sent is not billed twice.

## Files

`~/Movies/VO/<project>/<date>/` holds every take (`prise-001.wav`…), the preview, the assembled audio and the cleaned audio. The app never deletes a take. Resolve reads the voice-over from this folder, so keep it as long as your edit uses it.

## Uninstall

First remove your API key with "Changer de clé" (Change key) in the app. Then delete `~/Applications/VO.app` and `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Utility/VO.lua`.

## Tests

```bash
swift test && python3 -m unittest discover bridge
```

## License

[MIT](LICENSE)
