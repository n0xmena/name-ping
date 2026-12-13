# Changelog

## [0.2.0] - 2026-12-12

### New features

- **Quiet until my name** silences Zoom on this Mac while NamePing listens. Sound returns when someone says your name, even during the alert cooldown. Quiet also switches off if listening stops or audio is lost.

### Fixes

- Notifications no longer contain meeting speech. NamePing clears pending and delivered alerts on quit and at launch, including old alerts from earlier versions.
- Audio capture follows the Zoom desktop app and its own meeting helpers as they start, quit or restart.
- USB and duplex audio devices no longer confuse Zoom audio with microphone input.
- Listening recovers when you switch or unplug an audio device, or when capture stalls.
- A new meeting can trigger alerts even if the same name came up at the same time in the previous meeting.
- NamePing catches names split across transcript segments and distinguishes later mentions from overlapping revisions.
- Each name variant has its own alert cooldown.
- Alerts wait for an unfinished word to settle, and unrelated adjacent words are less likely to trigger a match.
- More Hindi and Bengali spelling variants match, including differences in nasal marks and invisible joining characters.
- The menu identifies speech and capture problems and offers a way to fix them. Temporary failures keep retrying with longer waits, up to one minute.
- Apple Speech can catch up after startup and restart a stalled language while the others keep listening.
- Whisper buffers incoming audio during loading and recognition, and reports when it falls behind.
- Speech processing waits for sound, keeps the first words and releases the engine after five quiet minutes. Ordinary pauses no longer reload the model.
- Cancelling a model download stays cancelled. Retrying a download cannot replace a working model with an incomplete file.
- NamePing checks the installed Whisper model each time Whisper loads it, and at launch when Whisper is in use (selected, or standing in for a language Apple Speech can't handle). If the model is damaged, it offers **Repair speech model**. The check reads the file in small pieces, so it adds almost no memory.
- Pausing or quitting during recognition or model loading no longer leaves late alerts or unfinished cleanup.
- The app and embedded Whisper framework now include both Apple Silicon and Intel binaries.
- Internal changes reduce audio processing on the real-time thread, limit memory use, reduce idle wake-ups, simplify language selection and isolate screenshot mode from live audio.

### Known limitations

- Whisper missed the Bengali name in both the fixed-language and automatic-language speech checks. English and Hindi passed.
- Whisper’s x86_64 build is untested on Intel Macs. In tests under Rosetta on Apple Silicon, some clips took longer to process than their playback time.

## [0.1.0]

First release.
