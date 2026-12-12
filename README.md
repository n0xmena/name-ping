<p align="center"><img src="docs/images/app-icon.svg" width="128" alt="NamePing app icon"></p>

# NamePing

A macOS menu-bar app that taps you on the shoulder when someone says your name in a Zoom meeting.

See the [changelog](CHANGELOG.md) for what changed in each release.

## What it is and why

- For anyone who zones out in calls and misses the moment their name is said.
- [meetingmention.com](https://meetingmention.com) solves this for Google Meet and Teams in the browser. NamePing does it for the **native macOS Zoom app**.
- Use it with your own name, nicknames and spellings, in any script.

## Quick start

Install once, set up once, then it runs by itself during every Zoom call.

1. **Install.** Open the DMG, drag **NamePing** to **Applications**, and open it.
   - The build is unsigned, so the first launch is blocked once. Go to *System Settings → Privacy & Security* and click **Open Anyway** (details in [Install](#install)).
2. **Set up once.** A four-step welcome window opens:
   1. **Your name.** Your name plus nicknames and other spellings, in any script (`Anu`, `অনন্যা`, `अनन्या`). Press Return after each one.
   2. **Languages and speech engine.**
      - **English** works right away with **Apple** on macOS 26 (macOS may first install its own on-device speech files).
      - **Hindi and Bengali** need **Whisper**, a one-time **488 MB** download that keeps going in the background.
      - On macOS 14 or 15, Whisper is used for every language.
   3. **Two permissions.** Allow **Hear Zoom's audio** and **Show alerts** (notifications).
   4. **Done.** The speech-bubble icon appears in the menu bar. **Open NamePing at login** is on by default, so it starts with your Mac.
3. **Join Zoom calls as usual.**
4. **Optional Quiet mode.** When the menu says **Listening to Zoom**, turn on **Quiet until my name** to silence Zoom on this Mac.

<p align="center"><img src="docs/images/onboarding-listening.png" width="520" alt="Onboarding: languages and speech engine"></p>

### How it works during a call

- **Nothing to do per meeting:**
  - It needs no Zoom account, login, password or Zoom plugin.
  - You never open NamePing for a meeting.
- **It follows Zoom.** When the Zoom desktop app is running, NamePing attaches to Zoom's audio.
  - The menu reads **Waiting for Zoom** until the meeting plays sound, then **Listening to Zoom**.
  - When Zoom quits, NamePing stops listening.
- **When someone says your name:**
  - You get a banner (`Someone said your name`) and a chime. Click the banner to jump back to Zoom.
  - The menu-bar icon turns solid for about 10 seconds.
  - The menu keeps the last 5 mentions until you quit.
- **Pause any time** with the switch in the menu (or ⌘P while it's open). Pause isn't remembered: NamePing always starts listening on launch.

<p align="center"><img src="docs/images/menu.png" width="380" alt="NamePing menu with Quiet until my name and recent mentions"></p>

> [!IMPORTANT]
> NamePing only hears what Zoom plays to you, which is other people. It never hears your own microphone, so saying your own name won't trigger it. To test it, ask someone in the call to say your name.

> [!NOTE]
> - It works only with the **Zoom desktop app** (`us.zoom.xos`). Zoom in a web browser isn't supported.
> - **If nothing happens, check the menu's status line first.** It says what's wrong. For missing audio access or a failed Whisper download, click the line to jump to the fix.

## Features

- **Listens to Zoom only.** It captures the Zoom app's audio output through a Core Audio process tap. It ignores other apps and your microphone.
- **Your name in any script.** Add any number of nicknames and spellings.
  - Matching ignores case and accents.
  - It tolerates small misspellings in longer names.
  - It catches a name the speech engine split into two words ("say Anton").
- **Languages:** English, Hindi, Bengali (pick one or more).
- **Two on-device speech engines:**
  - Apple Speech, built into macOS 26.
  - Whisper (`ggml-small` via whisper.cpp), an optional one-time download.
- **Alerts** with an optional chime, plus a menu-bar icon with three states: listening, paused, and mentioned.
- **Quiet until my name.** NamePing keeps listening while Zoom is silent. Sound returns on a mention, when you switch it off, or when listening stops.
- **Quiet period:** after an alert, the same mention isn't repeated for 20 s by default (adjustable 0–300 s).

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
- The native **Zoom** desktop app.
- **Speech engines:**

  | Engine | Needs | Download | Languages |
  |---|---|---|---|
  | Apple (built in) | macOS 26 | none from NamePing (macOS may install its on-device speech assets) | English. Hindi and Bengali only if Apple Speech supports them on your Mac (it did not on macOS 26.6 when tested). |
  | Whisper (`ggml-small`, multilingual) | macOS 14.2+ | **488 MB** one time (487,601,967 bytes), SHA-256 checked | English, Hindi, Bengali (Bengali accuracy is limited, see [Troubleshooting](#troubleshooting)) |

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
- Optional end-to-end speech check (synthesizes test clips in memory, offline after the model download): `NAMEPING_E2E=1 scripts/test.sh --filter EndToEnd`
- Run the Whisper speech checks on Intel or under Rosetta with `bash scripts/test-whisper-x86_64.sh`. The reported real-time factor includes model loading and the silence added to each clip.

## Settings and permissions

Open **Settings…** (⌘,) from the menu. Changes save instantly.

- **Name tab:** your name and every way people say or spell it, in any script.
- **Listening tab:**
  - languages and speech engine;
  - the two permissions;
  - quiet period and chime;
  - Open NamePing at login (also in *System Settings → General → Login Items*).
- **Turning permissions back on:**
  - **Hear Zoom's audio:** *System Settings → Privacy & Security → Screen & System Audio Recording* (the name varies by macOS version). The menu's "Allow audio access in Settings…" link opens it.
  - **Show alerts:** *System Settings → Notifications → NamePing*.

## Troubleshooting

**No alerts**
- The menu says *Can't hear Zoom*: allow audio access (click the status line).
- The menu says *Alerts are off*: turn on notifications for NamePing in System Settings → Notifications. Mentions still show in the menu.
- The menu says *Waiting for Zoom*: either the Zoom desktop app isn't running or the meeting is silent. Browser Zoom isn't supported.
- The menu says *Paused*: turn the switch back on.
- **Testing alone:** your own voice isn't heard. Someone else in the call has to say your name.
- **Wrong engine or language:**
  - Make sure the spoken language is selected.
  - Hindi and Bengali usually need Whisper.
  - Bengali recognition with `ggml-small` is unreliable, so add the spellings Whisper is likely to produce (including a romanized one).
- **Focus modes** can hide banners. Allow NamePing in your Focus settings.

**False alerts**
- Remove short or common-word variants. Very short names only match exactly, but they can still collide with ordinary words.
- Raise the *quiet period* in Settings to get fewer repeat alerts.

**Whisper download problems**
- The menu shows *Getting ready… Downloading Whisper · N%* while it runs. If it fails, the menu says *Can't start Whisper*; use *Try again* in Settings → Listening.
- The model is saved to `~/Library/Application Support/NamePing/models/ggml-small.bin`, but only after its SHA-256 matches.
  - A partial or corrupt download is discarded and shows as failed. *Try again* starts a fresh download.
  - If the model file was damaged later, delete it and NamePing downloads it again.
- Behind a proxy or firewall, allow `huggingface.co`.

## License

TBD
