<p align="center"><img src="docs/images/app-icon.svg" width="128" alt="NamePing app icon"></p>

# NamePing

A macOS menu-bar app that taps you on the shoulder when someone says your name in a Zoom meeting.

## What it is and why

- Sayantan has ADHD. He zones out in calls and misses the moment someone says his name.
- [meetingmention.com](https://meetingmention.com) solves this for Google Meet and Teams in the browser. Nothing did it for the **native macOS Zoom app**, so NamePing does.
- It is not tied to one person. Anyone can use it with their own name, nicknames and spellings.

<p align="center"><img src="docs/images/menu.png" width="380" alt="NamePing menu with recent mentions"></p>

## Features

- **Listens to Zoom only.** It captures audio from the Zoom app (`us.zoom.xos`) through a Core Audio process tap. It ignores other apps and your microphone, and listens only while Zoom is running.
- **Your name in any script.** Add your name plus nicknames and other spellings (e.g. `Sayan`, `সায়ন্তন`, `सायंतन`).
  - Matching ignores case and accents.
  - It tolerates small misspellings in longer names.
  - It catches a name the speech engine split into two words ("say Anton").
- **Languages:** English, Hindi, Bengali (pick one or more).
- **Two speech engines, both on-device:**
  - Apple Speech, built into macOS 26.
  - Whisper (`ggml-small` via whisper.cpp), an optional one-time download.
- **Alerts:** a banner (`Someone said "Sayan"` · Zoom · a short snippet) with an optional chime. Clicking it brings Zoom to the front.
- **Menu-bar icon** with three states: listening, paused, and mentioned. The mentioned state lasts 10 seconds after a hit.
- **Recent mentions:** the last 5 mentions in the menu, with the matched word in bold and how long ago it was heard.
- **Pause switch** in the menu (⌘P).
- **Quiet period:** after an alert, the same mention isn't repeated for 20 s by default (adjustable 0–300 s).
- **Open at login:** on by default.
- **First-run onboarding** and a **Settings** window with Name and Listening tabs.

## Privacy

- Speech-to-text runs **on your Mac**. Nothing is sent to a server.
- It hears **only Zoom's audio**, not your mic or other apps.
- Audio and transcripts are **never saved or sent anywhere**. They stay in memory while being processed, and transcript text is never logged.
- Recent mentions (a short snippet and a time) live **in memory only** and are cleared when you quit.
- The only network access:
  - the one-time Whisper model download, if you choose Whisper;
  - Apple's own on-device speech asset install for the Apple engine.

## Requirements

- **macOS 14.2 or later** (needed for Core Audio process taps).
- The native **Zoom** desktop app. Zoom in a browser is not supported.
- **Speech engines:**

  | Engine | Needs | Download | Languages |
  |---|---|---|---|
  | Apple (built in) | macOS 26 | none from NamePing (macOS may install its on-device speech assets) | English. Hindi and Bengali only if Apple Speech supports them on your Mac (it did not on macOS 26.6 when tested). |
  | Whisper (`ggml-small`, multilingual) | macOS 14.2+ | **488 MB** one time (487,601,967 bytes), SHA-256 checked | English, Hindi, Bengali (Bengali accuracy is limited, see Troubleshooting) |

- If you pick Apple but a selected language isn't supported, or you're on macOS 14 or 15, NamePing uses Whisper instead. The setup screen tells you when that happens.

## Install

### Download the DMG

1. Download `NamePing-<version>.dmg` from this repo's Releases page. No release is published yet; until then, build the DMG yourself with `scripts/make-dmg.sh` (see below).
2. Open the DMG and drag **NamePing** onto **Applications**.
3. Open NamePing from Applications.

**First launch of an unsigned build:**
- macOS will say it can't verify the developer.
- Click **Done**, then go to *System Settings → Privacy & Security*, scroll to *Security* and click **Open Anyway** next to NamePing. Confirm with your password.
- Why: this build is ad-hoc signed, not signed with an Apple Developer ID or notarized, so Gatekeeper can't check who made it.
- You only need to do this once.

### Build from source

The Command Line Tools are enough; Xcode is not needed.

```sh
xcode-select --install            # if you don't have the Command Line Tools yet
git clone <this repo> name-ping && cd name-ping
scripts/test.sh                   # unit tests (Swift Testing)
scripts/bundle.sh                 # builds build/NamePing.app
mv build/NamePing.app /Applications/
open /Applications/NamePing.app
```

- The first build downloads the whisper.cpp XCFramework (a SwiftPM binary target) from GitHub.
- The app is ad-hoc signed. After rebuilding, macOS may ask for permissions again.
- Make the DMG yourself: `scripts/make-dmg.sh` → `dist/NamePing-<version>.dmg`.
  - The version comes from `CFBundleShortVersionString` in `Support/Info.plist`.
  - With `SIGN_IDENTITY="Developer ID Application: …"` set, it signs the app (hardened runtime) and the DMG.
  - Adding `NOTARY_PROFILE=<keychain profile from xcrun notarytool store-credentials>` also notarizes and staples it.
  - Credentials stay in your keychain, never in the repo.
- Optional end-to-end speech check (synthesizes test clips with `say`, offline after the model download): `NAMEPING_E2E=1 scripts/test.sh --filter EndToEnd`

## First run

Onboarding has four steps:

1. **Your name:** your name, plus nicknames and other spellings. Press Return after each one.
2. **How it listens:** pick languages and a speech engine. Choosing Whisper starts the 488 MB download, which keeps going in the background.
3. **Two permissions:**
   - **Hear Zoom's audio (System Audio capture).** Re-grant it in *System Settings → Privacy & Security → Screen & System Audio Recording* (the exact name varies by macOS version). The menu's "Allow audio access in Settings…" link opens it.
   - **Show alerts (Notifications).** Re-grant it in *System Settings → Notifications → NamePing*.
4. **You're all set:** choose whether NamePing opens at login (on by default). You can change this later in *Settings*, or in *System Settings → General → Login Items*.

<p align="center"><img src="docs/images/onboarding-listening.png" width="520" alt="Onboarding: languages and speech engine"></p>

## Usage

- **Menu-bar icon.** Click it to see the status (Listening to Zoom / Waiting for Zoom / Paused / Getting ready…), your languages and engine, and recent mentions.
- **Pause.** Use the switch in the menu, or ⌘P while the menu is open. Pause isn't remembered: NamePing always starts listening on launch.
- **Name variants.** *Settings… → Name.* Add every way people say or spell your name, in any script. Changes save instantly.
- **Settings.**
  - *Listening* tab: languages, engine, permissions, open at login.
  - Alert options: quiet period, chime on or off.

## Troubleshooting

**No alerts**
- The menu says *Can't hear Zoom*: allow audio capture (see First run).
- The menu says *Alerts are off*: turn on notifications for NamePing in System Settings → Notifications. Mentions still show in the menu.
- The menu says *Waiting for Zoom*: the native Zoom app isn't running. Browser Zoom isn't supported.
- The menu says *Paused*: turn the switch back on.
- **Wrong engine or language:**
  - Make sure the spoken language is selected.
  - Hindi and Bengali usually need Whisper.
  - Bengali recognition with `ggml-small` is unreliable, so add the spellings Whisper is likely to produce (including a romanized one).
- **Focus modes** can hide banners. Allow NamePing in your Focus settings.

**False alerts**
- Remove short or common-word variants. Very short names only match exactly, but they can still collide with ordinary words.
- Raise the *quiet period* in Settings to get fewer repeat alerts.

**Whisper download problems**
- The menu shows *Downloading Whisper · N%* while it runs. If it fails, use *Try again* in Settings → Listening.
- The model is saved to `~/Library/Application Support/NamePing/models/ggml-small.bin`, but only after its SHA-256 matches.
  - A partial or corrupt download is discarded and shows as failed. *Try again* starts a fresh download.
  - If the model file was damaged later, delete it and NamePing downloads it again.
- Behind a proxy or firewall, allow `huggingface.co`.

## License

TBD
