# NamePing — build spec v1 (12 Dec 2026)

Source: Designer's own mockups (`mockups.html`, `screens/*.png`). Target: SwiftUI, macOS 14.2+, light + dark.
Rule of thumb: **system components and system colors everywhere**; the only custom things are the glyphs, the app icon and one "ping" color. If this file and the mockups disagree, this file wins.

---

## 0. Tokens

### Color
| Token | Value | Used in |
|---|---|---|
| `text.primary` | `Color.primary` | titles, menu items, snippets |
| `text.secondary` | `Color.secondary` | body copy, sub-lines, times |
| `text.tertiary` | `Color(nsColor: .tertiaryLabelColor)` | placeholders, shortcut hints |
| `separator` | `Color(nsColor: .separatorColor)` | dividers, onboarding footer line |
| `accent` | `Color.accentColor` (system; **do not** set a custom AccentColor) | primary buttons, checkboxes, radio, toggle, progress |
| `status.ok` | `Color.green` | "Allowed" |
| `status.problem` | `Color.red` | "Not allowed", errors |
| `ping` | light `#E8590C`, dark `#FF8A4C` (asset color `Ping`) | **only**: unread dot on the newest mention, app icon dot |
| `group.fill` | `.background.secondary` equivalent: `Color(nsColor: .controlBackgroundColor)` | grouped boxes in onboarding |

### Type (SF Pro, system text styles; no custom fonts)
| Token | SwiftUI | Size | Used in |
|---|---|---|---|
| `title` | `.title.weight(.semibold)` | 22 pt | onboarding screen titles |
| `body` | `.body` | 13 pt | body copy, menu items, snippets, option names |
| `label` | `.body.weight(.semibold)` → use `.headline` | 13 pt bold | field labels ("Your name") |
| `sub` | `.callout` | 12 pt | option descriptions |
| `meta` | `.subheadline` | 11 pt | times, status sub-line, notes, section header |

### Spacing (pt)
`s1 4 · s2 8 · s3 12 · s4 16 · s5 20 · s6 24 · s8 32`

### Radius
System controls keep their own. Grouped box: 8. Chip: capsule.

---

## 1. Icons

### 1a. Menu-bar glyph (custom template image)
Files: `assets/menubar-listening.svg`, `menubar-paused.svg`, `menubar-mentioned.svg` (18 × 18 pt, black on transparent, 1.5 pt stroke, round caps).
- Import each as an asset (Image Set, **Single Scale**, **Preserve Vector Data** on, **Render As: Template Image**). Names: `MenuBarListening`, `MenuBarPaused`, `MenuBarMentioned`. Convert SVG → PDF if your Xcode won't take SVG for template sets.
- Use in `MenuBarExtra { … } label: { Image(state.assetName) }`. Never tint; macOS handles light/dark/highlight.

| State | Asset | Look | When |
|---|---|---|---|
| Listening | `MenuBarListening` | outline speech bubble with 3 waveform bars | listening is on (incl. "waiting for Zoom") |
| Paused | `MenuBarPaused` | outline bubble with a diagonal slash | user paused, or a required permission is missing |
| Just mentioned | `MenuBarMentioned` | **filled** bubble, waveform knocked out | 10 s after a match, then back to the previous state. A new match restarts the 10 s. No blinking (respects Reduce Motion by design). |

Accessibility label on the label view: "NamePing, listening" / "NamePing, paused" / "NamePing, your name was just mentioned".

SF Symbol fallback (only if the custom asset fails): `waveform.circle` / `pause.circle` / `waveform.circle.fill`.

### 1b. App icon
File: `assets/app-icon-1024.svg` — macOS squircle (824 pt body inside a 1024 canvas, 100 pt margin, radius 185), ink-blue gradient `#26324F → #121A2E`, cream speech bubble `#FFF8EE → #F6E7D3` with 4 ink waveform bars `#1B2440`, orange ping dot `#FF6A3D` top right.
Export PNGs for `AppIcon.appiconset`: 16, 32, 64, 128, 256, 512, 1024 px (the usual 1x/2x pairs). Drop shadow is baked into the SVG; remove the `filter` if Xcode's icon tooling adds its own.

---

## 2. Onboarding (first launch only)

**Window:** 520 × 480 pt, fixed size, `.windowStyle(.hiddenTitleBar)`, traffic lights visible, centered, app activates (`NSApp.activate`). Closing the window = finish later: show it again on next launch until "Done" is pressed.
**Layout per screen:** content `VStack(alignment: .leading, spacing: s2)` with padding top 44 (below traffic lights), sides s8 (32). Title → s1 → body → s4 → content.
**Footer** (60 pt tall, top divider `separator`, side padding 32): left = page dots (4 × 6 pt circles, gap 6, current `text.primary` 70 %, others 20 %), right = buttons, gap s2. Primary button `.borderedProminent`, default action (Return). "Back" `.bordered`, Esc does nothing.

### Screen 1 — Name
- Hero: app icon 48 pt, then s3.
- **Title:** Who should NamePing listen for?
- **Body:** Add your name and the ways people say or spell it. Any script works.
- **Label:** Your name — `TextField`, placeholder `Your first name`, autofocus.
- **Label:** Nicknames and other spellings
  - Chips row (wrapping flow, gap 6): each chip = text + `xmark` button (accessibility "Remove Anu").
  - `TextField` below, placeholder `Add another, then press Return`. Return adds a chip and clears the field. Comma also splits. Duplicates (case-insensitive) are ignored silently. Max 20 entries, 40 chars each.
- Accept any Unicode (Latin, Devanagari, Bengali). No "suggestions" feature.
- **Footer:** `Continue` (disabled until "Your name" has non-space text).

### Screen 2 — Languages + engine
- **Title:** How should it listen?
- **Body:** Pick the languages spoken in your calls and a speech engine.
- **Label:** Languages — one grouped box, horizontal checkboxes, gap s5:
  `English` · `हिन्दी Hindi` · `বাংলা Bengali`. Default: English on. At least one must stay on (last one can't be unchecked).
- **Label:** Speech engine — grouped box, radio group (`Picker(.radioGroup)`), rows divided by `separator`, row padding 9 vertical:
  - `Apple (built in)` / sub: `No download. Light on battery.` — **default**.
  - `Whisper` / sub: `Better with accents, Indian names and mixed-language calls. One-time {size} download.`
    `{size}` = `466 MB` if Hindi or Bengali is on (multilingual small model), else `142 MB` (base model). Dev: confirm exact model files and sizes; keep the shown size in sync.
- **If Apple can't handle a checked language on this Mac** (check supported locales at runtime), show under the Apple row in `meta` + `status.problem`: `Not available for Bengali on this Mac. Choose Whisper for Bengali.` (name the actual language(s), joined with "and"). Apple stays selectable.
- **Whisper download** starts the moment Whisper is selected. Under its sub-line, s2:
  - `ProgressView(value:)` linear, full row width.
  - `meta` line: `Downloading… 210 of 466 MB · Cancel` (Cancel = link-style button → stops, deletes partial file, selects Apple again).
  - Done: `✓ Downloaded` in `status.ok`.
  - Error: `Download failed. Check your connection. · Try again` in `status.problem`.
  - Continue is allowed while downloading; the download keeps going in the background and the menu status shows it.
- Privacy note at bottom (`meta`, `text.secondary`, SF Symbol `lock.fill` 10 pt): `Audio is turned into text on this Mac. It is never saved or sent anywhere.`
- **Footer:** `Back` · `Continue`.

### Screen 3 — Permissions
- **Title:** Two permissions
- **Body:** NamePing needs these to hear Zoom and to tap you on the shoulder.
- Grouped box, 2 rows, each: SF Symbol 18 pt in `accent` (22 pt frame) · s3 · title (`body`) + sub (`sub`, secondary) · trailing control.
  1. Symbol `waveform` — **Hear Zoom's audio** — `Only sound coming from Zoom. Nothing is recorded.`
  2. Symbol `bell.badge` — **Show alerts** — `A banner and a chime when your name comes up.`
- Trailing control states:
  | State | Shows |
  |---|---|
  | not asked | `Allow…` (`.bordered`) → triggers the system prompt (audio: create the Zoom process tap; alerts: `requestAuthorization(options: [.alert, .sound])`) |
  | allowed | `✓ Allowed` (`status.ok`, `meta`+medium) |
  | denied | `Open Settings` (`.bordered`) + sub-line changes to `Turned off. Turn it on in System Settings → Privacy & Security.` in `status.problem` |
- Re-check status when the app becomes active again.
- **Footer:** `Back` · `Continue` (always enabled; missing audio permission is shown later in the menu).

### Screen 4 — Done
- Centered stack: app icon 88 pt · s3 · title · s2 · body (max width 380, centered) · s5 · checkbox.
- **Title:** You're all set
- **Body:** `Look for [MenuBarListening glyph inline, 14 pt] in the menu bar. When someone says your name in Zoom, you'll get a banner and a chime.`
- Checkbox: `Open NamePing at login` — default on (`SMAppService.mainApp`). This is the only "extra"; a menu-bar app is useless without it.
- **Footer:** `Done` → closes window, starts listening.

---

## 3. Menu dropdown

Use `.menuBarExtraStyle(.window)` (needed for two-line mention rows). Panel width **320 pt**, vertical padding 6, made to look like a native menu.

```
┌──────────────────────────────────────┐
│ [glyph] Listening to Zoom       (●═) │  status row: 8 v / 14 h padding
│         English, Hindi · Whisper     │
│ ──────────────────────────────────── │  divider, inset 14
│ Recent mentions                      │  meta, semibold, secondary
│ • "…so Ananya, can you take the…"    │  up to 5 rows, newest first
│   Just now                           │
│   "…I think Anu already sent…"       │
│   12 min ago                         │
│ ──────────────────────────────────── │
│ Settings…                        ⌘,  │  menu-style rows, hover = accent fill
│ Quit NamePing                    ⌘Q  │
└──────────────────────────────────────┘
```

### Status row
Glyph 18 pt (same asset as menu bar, `text.primary`) · s3 · two lines · trailing `Toggle` `.switch` `.controlSize(.mini)` = the pause toggle (accessibility "Listening"). ⌘P also toggles.

| Situation | Line 1 (`body`) | Line 2 (`meta`, secondary) | Toggle |
|---|---|---|---|
| Quiet mode armed | `Quiet - listening for your name` | same as listening | on |
| Listening, Zoom audio active | `Listening to Zoom` | `{Languages, comma} · {Apple or Whisper}` | on |
| Listening, Zoom not running / silent | `Waiting for Zoom` | same as above | on |
| Paused | `Paused` | `Turn on to listen again` | off |
| Whisper still downloading | `Getting ready…` | `Downloading Whisper · 45%` | on, disabled |
| Audio permission missing | `Can't hear Zoom` (`status.problem`) | `Allow audio access in Settings…` (click → System Settings pane) | off, disabled |
| Alerts permission missing (but listening) | normal line 1 | `Alerts are off. Mentions show only here.` | on |

Pause is not remembered across quits: app always launches listening (unless permission is missing).

### Quiet until my name
Place a second mini switch under the listening switch, with the same padding and a `speaker.slash` symbol. Use `Quiet until my name` above `Zoom stays silent until someone says your name.` When unavailable, disable the switch and show the reason in the second line. Keep the switch available to turn sound back on during a lull. A mention, lost audio, or the end of listening turns it off. Launch with it off.

### Recent mentions
- Header `Recent mentions` (`meta`, semibold, secondary), padding 4 top / 2 bottom, 14 h.
- Row: padding 5 v, left 26, right 14.
  - Line 1 snippet (`body`, max 2 lines, tail truncation): curly quotes, leading `…`, ~6 words before the match and ~4 after, trailing `…`. The matched word in **semibold**. Show text exactly as transcribed (any script).
  - Line 2 time (`meta`, secondary): `Just now` (< 1 min) · `N min ago` (< 60 min) · `HH:mm` today (user's 12/24 h setting) · `Yesterday HH:mm` · else `d MMM HH:mm`. Refresh while the panel is open.
  - Unread dot: 6 pt circle in `ping`, at x 12, aligned to line 1, on the newest row only, for the same 10 s as the menu-bar highlight. VoiceOver: "New".
- Rows are not clickable (no hover state).
- Max 5; the 6th pushes out the oldest. **In memory only**: cleared on quit. No audio, no full transcript kept.
- Empty: `No mentions yet. They show here until you quit.` (`body`, secondary).

### Footer items
`Settings…` ⌘, → opens Settings window. `Quit NamePing` ⌘Q. Row height 22, padding 4 v / 14 h, inner 5 h inset, radius 5; hover/keyboard focus = `accent` fill + white text.

### Settings window (reuse, no new UI)
Standard `Settings` scene, 2 tabs re-using onboarding content: **Name** (screen 1 fields) and **Listening** (screen 2 + the two permission rows from screen 3 + "Open NamePing at login"). Changes save instantly.

---

## 4. Notification banner

`UNMutableNotificationContent`:
| Field | Value |
|---|---|
| title | `Someone said your name` |
| body | `In Zoom. Open NamePing to see what was said.` |
| sound | `.default` if enabled |
| threadIdentifier | `mentions` |
| interruptionLevel | `.active` |

- Keep all speech and name variants in the menu only. Leave subtitle and userInfo empty.
- Clear pending and delivered alerts on launch and quit.
- One banner per match; suppress a repeat of the **same variant within 20 s** (one sentence often triggers twice).
- Click on banner → bring Zoom to front (`us.zoom.xos`). If Zoom isn't running, do nothing.
- Notifications are shown even when the app is frontmost (`willPresent` → `[.banner, .sound]`).

---

## States checklist
| Element | Default | Hover | Focus | Disabled | Loading | Empty | Error |
|---|---|---|---|---|---|---|---|
| Continue (s1) | ✓ | system | system | ✓ until name | — | — | — |
| Variant field / chips | ✓ | system | system | — | — | ✓ (no chips) | duplicates ignored |
| Language checkboxes | ✓ | system | system | ✓ last one | — | — | — |
| Engine radio | ✓ | system | system | — | ✓ download | — | ✓ download failed / Apple unsupported |
| Permission rows | ✓ | system | system | — | — | — | ✓ denied |
| Pause toggle | ✓ | system | system | ✓ | ✓ getting ready | — | ✓ can't hear Zoom |
| Mentions list | ✓ | none (not clickable) | — | — | — | ✓ | — |

Motion: none beyond system defaults. Menu-bar highlight is a static swap for 10 s.

## Open questions
1. Exact Whisper model files and sizes (shown copy assumes 142 MB base / 466 MB small) — ask: Dev.
2. Which languages Apple's on-device engine supports on macOS 14–15 vs 26 (drives the "Not available" note) — ask: Dev.
