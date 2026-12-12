# NamePing review 1: GPT-6.3 Astra (read-only, commit 54ae980)

Read-only review of 54ae980. The highest priority is to keep transcript excerpts out of Notification Center. Other major risks are stale tap membership and device state, dropped audio during inference, deduplication across sessions and silent engine failures. swift build and bash scripts/test.sh passed. Swift Testing reported 30 tests with the opt-in speech suite skipped. In-memory probes reproduced matcher failures, queue eviction and the mono buffer mismatch. The local model matched the pinned SHA-256 and size. The download uses a fixed HTTPS URL and an ephemeral session. I found no production transcript logging or transcript writes to UserDefaults. Both property lists linted and the existing ad-hoc bundle passed strict signature verification. I did not capture live Zoom audio, run the opt-in speech suite, rebuild the DMG or exercise Developer ID signing, notarization or hardened-runtime permissions. The tracked checkout remained clean.

## 1. [critical] privacy: `Sources/NamePing/Notifier.swift:17`

**Problem:** The notification body copies meeting speech into macOS Notification Center. Each request has a fresh identifier and delivered notifications can outlive the app. This violates the in-memory-only requirement even though the banner design requests a snippet.

**Fails when:** Allow notifications, receive a mention while another app is active, then quit NamePing. The delivered notification can still show the surrounding conversation, including on the lock screen, after the menu history is gone.

**Fix:** Use a generic notification with no snippet, heard text or variant in any field. Keep the excerpt in the in-process menu or a transient app-owned panel. Clear old delivered mention notifications on upgrade and revise the banner spec.

**Test:** Build a request with unique sentinel values for all three fields and verify none appears anywhere in the serialized request. Deliver it in the background, quit and inspect Notification Center.

## 2. [high] privacy: `Sources/NamePing/ZoomAudioTap.swift:197`

**Problem:** The process filter accepts every bundle identifier starting with us.zoom. The check that the main Zoom app is open does not establish that the selected audio processes belong to it.

**Fails when:** With Zoom open, a separate audio process named us.zoomother.player or us.zoom.unrelated is included in the mono mix. Its speech can generate alerts even while the meeting is silent.

**Fix:** Restrict capture to the running us.zoom.xos client and explicitly identified audio helpers belonging to that installation. Check process identity and helper ownership when building the tap.

**Test:** Inject main-client, verified helper, unrelated prefix match and missing-ID process records. Assert that only the first two IDs reach CATapDescription.

## 3. [high] bug: `Sources/NamePingCore/MentionPipeline.swift:25`

**Problem:** The matcher survives every run, including its last 32 handled time ranges. New transcribers start their audio timeline at zero. A previous meeting's ranges have no expiry based on wall time.

**Fails when:** Receive a mention at 0–1 s, pause and resume or relaunch Zoom, then receive another at 0–1 s after the cooldown. The second is dropped. I reproduced this with two FakeTranscriber runs on one pipeline, even at zero cooldown.

**Fix:** Scope handled ranges and any pending words to a listening session. Retain the configured cooldown separately. Invalidate the previous run before allowing a replacement to process segments.

**Test:** Run the same pipeline twice with identical 0–1 s segments and a clock advanced by 60 s. Expect one event per run and only one for overlapping partial and final updates within either run.

## 4. [high] bug: `Sources/NamePing/ZoomAudioTap.swift:81`

**Problem:** The tap includes only the Core Audio object IDs present at startup. There is no process-list listener. AppModel.reconcile leaves any existing listenTask alone while the Zoom app remains open.

**Fails when:** Start with just the client audio object present. Join a meeting that creates a different audio helper, or let the audio helper restart with a new object ID. Audio from that new ID is absent from the running tap and no startup retry is pending.

**Fix:** Observe the Core Audio process list and reconcile the current verified IDs with the tap membership. Update or recreate the tap on changes and wait for a new object when the set becomes empty. Remove listeners on teardown.

**Test:** Simulate process sets [A], [A,B], [B], [], [C] with Zoom continuously running. Verify each current output reaches the pipeline once and retired objects, taps and listeners are released.

## 5. [high] bug: `Sources/NamePing/ZoomAudioTap.swift:139`

**Problem:** The entire aggregate input list is wrapped with the mono tap format. The aggregate also includes a physical subdevice at line 99. A duplex subdevice can contribute additional input streams. AVAudioPCMBuffer rejects mismatched buffer counts and the guard silently discards the callback.

**Fails when:** Use a USB interface with both capture and playback streams as the aggregate clock device. When the input list contains the device input plus the tap, every frame is dropped. I verified the mono initializer returns nil for a two-buffer list.

**Fix:** Prefer a tap-only aggregate where supported. Otherwise identify the tap stream in the aggregate configuration and pass only its buffer with the matching format. Reject unexpected layouts explicitly and never fall back to the first physical input.

**Test:** Feed a two-buffer fixture with distinct tones for hardware input and tap, then a mono tap-only fixture. Both must yield only the tap tone at 16 kHz. Exercise a real duplex interface as well.

## 6. [high] bug: `Sources/NamePing/ZoomAudioTap.swift:91`

**Problem:** The aggregate clock is fixed to the system sound-effects device. Its UID and the converter format are read only once. No device-alive, format or route listener rebuilds the session, and a stopped callback cannot finish the stream.

**Fails when:** Unplug the device used as the aggregate's main clock mid-call and continue Zoom playback on another device. If the old aggregate stops delivering frames, listenTask remains set indefinitely. The ten-second activity timeout also never runs without a new chunk.

**Fix:** Use an appropriate clock for the tap, monitor device availability and actual stream format, and rebuild on invalidation. Expire activity independently of arriving buffers. Serialize rebuilding with pause and quit.

**Test:** Switch from a 48 kHz external device to 44.1 kHz internal output with Zoom open. Simulate loss of callbacks and a format change. Check recovery, output duration, activity expiry and exactly one live tap.

## 7. [high] bug: `Sources/NamePingSpeech/WhisperTranscriber.swift:72`

**Problem:** The only reader of the live audio stream stops draining it during model loading and each inference. AppModel.monitorActivity keeps just 64 callbacks and ignores dropped yields. The 30-second limit inside the decoder cannot recover audio lost upstream.

**Fails when:** At 128 frames per 48 kHz callback the queue covers about 171 ms. In a 500 ms stall, 124 of 188 synthetic callbacks were evicted. A name spoken then can disappear, and bufferStart joins audio on opposite sides of the gap as if contiguous.

**Fix:** Drain live audio independently of inference into a bounded buffer sized in seconds. Use capture sample positions, preserve overlap, and explicitly handle discontinuities on overflow. Keep one inference in flight and avoid an unbounded work queue.

**Test:** Drive numbered callbacks at 128/48000 s while a fake loader and decoder each stall for 500 ms. Assert uninterrupted sample IDs and correct timestamps through a boundary name, then force overflow and verify a detectable gap.

## 8. [high] bug: `Sources/NamePing/AppModel.swift:313`

**Problem:** A completed pipeline leaves both listenTask and the tap installed. WhisperTranscriber finishes normally when context initialization returns nil, so the app has no live recognizer and still considers the session running.

**Fails when:** Use a present but unreadable or invalid model, or inject a failed context load. The transcript stream ends immediately. Subsequent reconciliation sees a non-nil task, the aggregate remains open and no further mentions are possible until a manual restart.

**Fix:** Propagate terminal engine failures, and on completion of the current run stop its tap, clear its task and surface a recoverable state. Guard cleanup by run identity and apply bounded retries for transient failures.

**Test:** Make a fake transcriber finish immediately while Zoom stays open. Assert teardown, visible failure and successful recovery. Finish a stale run after its replacement starts and verify the replacement survives.

## 9. [high] bug: `Sources/NamePingSpeech/AppleTranscriber.swift:57`

**Problem:** Format and startup failures skip a locale, and result-stream errors are swallowed at line 68. Even with zero working analyzers, the outer task continues consuming audio and never reports the loss of recognition.

**Fails when:** Fail analyzer.start for the only locale or throw from module.results mid-call. The menu can still show Listening to Zoom as sound arrives, but there is no reader producing mentions. A failed lane in a multilingual session silently loses that language.

**Fix:** Track analyzer startup and result-task completion. Propagate unavailable or failed locales to the session owner, close failed inputs, cancel sibling work as appropriate and retry or fall back with a visible explanation.

**Test:** Inject nil format, a throwing start and a results stream that fails after one result. Verify the affected locale is reported, input consumption stops for failed lanes and recovery restores recognition.

## 10. [high] concurrency: `Sources/NamePing/ZoomAudioTap.swift:134`

**Problem:** The Core Audio IO block is dispatched synchronously even with a custom dispatch queue. It takes NSLock, allocates PCM wrappers, an output buffer, a FedFlag and an Array, runs AVAudioConverter and yields into AsyncStream on the real-time path.

**Fails when:** At 128 frames and 48 kHz the callback budget is about 2.7 ms. Lock contention, allocation or a slow conversion can exceed that budget, causing discontinuities in the speech used for matching. The work repeats during silence.

**Fix:** Allocate a bounded single-producer/single-consumer audio ring before starting the device. Limit the IO block to copying the tap frames and sample position into reserved storage. Convert and publish on a worker, and reclaim storage after IO has stopped.

**Test:** Profile small-buffer capture under CPU and allocator pressure with real-time checks. Verify no blocking locks, allocation, conversion or stream yields on the IO thread, and count overruns without recording audio.

## 11. [medium] bug: `Sources/NamePingCore/MentionPipeline.swift:27`

**Problem:** Each transcript segment is matched in isolation. Whisper audio overlap helps some window cuts, but neither engine guarantees that every part of a name appears in a single text segment.

**Fails when:** With Mary Ann configured, consecutive final segments 'please ask Mary' and 'Ann to join' produce no event. I also reproduced the miss with Ananya split into 'an' and 'Anya' across adjacent segments.

**Fix:** Retain a short tail of committed words per session and recognition lane, with timing. Match across contiguous boundaries, accounting for revised or overlapping text. Reset on gaps and avoid joining separate locales or meetings.

**Test:** Split Mary Ann and an Anya across two adjacent final segments. Expect one event with the complete heard span. Repeat with a long pause, duplicate overlap and different lanes and expect no fabricated match.

## 12. [medium] bug: `Sources/NamePingCore/NameMatcher.swift:55`

**Problem:** Every overlapping or cooldown-suppressed match extends the handled history with the whole segment range. This makes overlap transitive, even when successive windows refer to distinct occurrences.

**Fails when:** Feed a matching 5 s result every 2.5 s for 30 s. I observed only the first alert with a 20 s cooldown. Every new result overlaps its predecessor even after the original mention is far outside the window.

**Fix:** Associate deduplication with the matched words' times or a stable utterance identity. Bound how far revisions can extend a single occurrence and keep cooldown suppression separate from occurrence identity.

**Test:** Replay overlapping windows containing different timed occurrences at 1, 4 and 24 s, including partial revisions. Expect alerts at 1 and 24 s with a 20 s cooldown, and all three at zero cooldown.

## 13. [medium] bug: `Sources/NamePingCore/NameMatcher.swift:59`

**Problem:** The cooldown is global. Design/spec.md section 4 specifies repeat suppression for the same variant. The existing profile-update test also assumes a global cooldown, so these expectations conflict.

**Fails when:** With Ananya and Anu configured, a final Ananya at 0–1 s suppresses an independent Anu at 10–11 s under the default cooldown, despite disjoint audio and different variants.

**Fix:** Align the behavior and tests with the variant-specific banner rule by keying the last alert by normalized variant. Keep cross-variant deduplication for revisions of the same utterance. If a global quiet period is intended, reconcile the spec explicitly.

**Test:** Verify disjoint Ananya then Anu within 20 s, a repeated Anu within 20 s, and overlapping Anu-to-Ananya revisions. Only the independent different variant should produce a second alert.

## 14. [medium] bug: `Sources/NamePingCore/NameMatcher.swift:51`

**Problem:** An unstable trailing word in a volatile result can immediately trigger a permanent alert. isFinal is never considered, even for short names whose exact match depends on the next syllable.

**Fails when:** I reproduced an alert for Ann from the partial 'can Ann' followed by the final 'can Anna'. The false alert also starts the cooldown before a genuine mention.

**Fix:** Hold a match at an unconfirmed word boundary until a following token, a stable revision or finalization confirms it. Preserve prompt alerts for stable interior matches and provide an explicit confirmation policy for rolling Whisper results.

**Test:** Feed partial 'can Ann' then final 'can Anna' and expect zero alerts. Feed partial 'can Ann' then 'can Ann speak' and expect one. Include an isolated name followed by silence to bound latency.

## 15. [medium] bug: `Sources/NamePingCore/NameMatcher.swift:107`

**Problem:** The two-word recovery pass both removes a word boundary and permits another edit. Common phrases can match unrelated names.

**Fails when:** With Martin as the sole name, I reproduced an alert on 'Can you take part in this discussion'. The join produces partin and one substitution turns that into martin.

**Fix:** Require exact concatenation for automatic two-word recovery, or gate the extra edit behind stronger speech evidence or an explicit variant. Preserve single-word fuzzy matching.

**Test:** Reject 'take part in this discussion' for Martin. Keep 'an Anya' for Ananya and 'ananyo' as a one-word mishearing.

## 16. [medium] bug: `Sources/NamePingCore/NameMatcher.swift:133`

**Problem:** Indic normalization removes the virama but leaves adjacent ZWJ and ZWNJ shaping controls. It also relies on the six-scalar fuzzy threshold to bridge a nasal conjunct and anusvara, which excludes shorter names.

**Fails when:** I verified that अनन्या fails against अनन्‍या with U+200D after the virama, and অনন্যা fails against অনন্‌যা with U+200C. अंकित versus अङ्कित and অঙ্কিত versus অংকিত also miss.

**Fix:** Normalize Indic shaping controls in their script context before deleting any virama. Canonicalize equivalent homorganic nasal conjuncts and anusvara before applying length thresholds. Preserve unrelated consonants and vowel signs.

**Test:** Add positive Hindi and Bengali cases with explicit U+200C and U+200D escapes and the short nasal pairs. Include negative tests for genuinely different short names and keep the existing nukta cases.

## 17. [medium] bug: `Sources/NamePing/AppModel.swift:204`

**Problem:** Cancelling the model download switches the profile to Apple, which immediately resolves back to Whisper when Apple is unavailable. There is no state recording that the user cancelled the fallback download.

**Fails when:** On macOS 14 or 15 with onboarding complete and Zoom open, select Whisper and press Cancel. The engine change restarts listening, resolves to Whisper and requests the 488 MB model again. Unsupported languages on macOS 26 have the same path.

**Fix:** Record cancellation separately from the requested engine. Prevent automatic installation until explicit retry or a supported engine choice. Check cancellation and run identity after asynchronous resolution and before initiating downloads.

**Test:** Stub Apple as unavailable, start a download with Zoom running, cancel it and deliver several workspace events. Verify zero new transfers until Try again, then exactly one transfer.

## 18. [medium] bug: `Sources/NamePing/AppModel.swift:296`

**Problem:** Preparation failure clears listenTask without scheduling recovery, while unrelated app launches, quits and activation can bypass retry delays. captureError is assigned but never displayed by statusLine. Tap failures of every kind are retried every five seconds.

**Fails when:** Fail an Apple asset install once and restore connectivity during the meeting. With no further app event, listening never restarts. Conversely, a failed model download can restart when an unrelated app launches, and a persistent invalid tap format repeats setup indefinitely.

**Fix:** Centralize retry policy. Distinguish waiting for Zoom audio, transient errors and failures needing user action. Gate reconciliation on pending backoff and explicit retry state, show actionable errors and avoid reinstalling speech assets on every tap probe.

**Test:** Use a fake clock and injected failures. Verify transient recovery without workspace events, no early retries during event bursts, no automatic redownload after a terminal failure and no retries while paused.

## 19. [medium] battery: `Sources/NamePing/AppModel.swift:343`

**Problem:** Zoom process existence starts the full speech pipeline. The activity check forwards every chunk before checking RMS. Apple converts and submits silence for every lane, and Whisper loads its full context before seeing any sound. Whisper's RMS gate saves inference work only.

**Fails when:** Keep Zoom open after a meeting with an idle audio object or zero-filled callbacks. NamePing can display Waiting for Zoom while retaining the model and processing every silent callback indefinitely.

**Fix:** Track actual Zoom output activity and use a lightweight silence gate with bounded pre-roll and a speech tail. Suspend idle analysis and release heavy contexts after sustained inactivity. Preserve timing and the first syllable on wake.

**Test:** Replay several minutes of zeros, then a quiet name beginning at the wake boundary. Measure analyzer submissions, model lifetime, wakeups and retained memory. Require bounded idle work and one complete mention.

## 20. [medium] memory: `Sources/NamePingSpeech/AppleTranscriber.swift:56`

**Problem:** Each analyzer gets an unbounded AsyncStream of AnalyzerInput. The forwarding loop eagerly allocates and enqueues a PCM buffer per chunk and locale without backpressure or checking yield results.

**Fails when:** Slow or stall one analyzer while the tap continues. Its pending PCM buffers can grow for the duration of the stall even while other lanes are current. The 64-element upstream limit does not cap this queue.

**Fix:** Bound per-lane audio in seconds or use demand-driven delivery. Detect overflows and termination, preserve discontinuity information and restart a stalled lane without retaining an entire meeting.

**Test:** Pause consumption in one fake lane while another drains normally. Pump many minutes of synthetic audio and assert bounded memory, timely delivery to the healthy lane and explicit recovery for the slow one.

## 21. [medium] concurrency: `Sources/NamePingSpeech/WhisperTranscriber.swift:140`

**Problem:** freeAll takes a snapshot of registered contexts before synchronizing with the serial queue. A context in whisper_init_from_file_with_params has not yet registered, and cancellation does not prevent a queued load from starting.

**Fails when:** Quit while the first model is loading. The live table can be empty, so releaseAll returns while initialization is still in flight. A context can be created after the exit cleanup intended to prevent the ggml Metal abort.

**Fix:** Serialize shutdown with initialization on the same queue, reject loads once shutdown starts and drain prior work before freeing registered pointers on that queue. Avoid calling queue.sync recursively through free().

**Test:** Block a fake loader before registration, initiate shutdown, then release it. Verify shutdown waits, frees the context exactly once and rejects a later queued load.

## 22. [medium] concurrency: `Sources/NamePing/AppModel.swift:314`

**Problem:** Cancellation does not invalidate already queued callbacks. record and the detached activity monitor publish to the main actor without checking which listening session produced the update.

**Fails when:** Let the matcher find a mention while the main actor handles Pause or an engine switch. The queued record call can still post a notification and highlight after the tap stops. An old activity update can also mark a replacement tap active.

**Fix:** Give each session an identity and invalidate it before cancellation. Check it on the main actor before applying events, activity and asynchronous preparation results. Reject cancelled pipeline work before it advances shared matcher state.

**Test:** Suspend delivery between matching and recording, pause or replace the session, then resume delivery. Assert no stale notification, highlight, cooldown change or activity update. Confirm the replacement still works.

## 23. [medium] security: `Sources/NamePingSpeech/WhisperModel.swift:44`

**Problem:** Concurrent installations share one .download pathname. Each attempt deletes that path on entry and exit, hashes through an open file handle and later renames by path. The bytes promoted need not be the bytes that attempt verified.

**Fails when:** Cancel and immediately retry while the first attempt is hashing, or start two app instances. Attempt B can unlink A's open file and stage its own bytes. A can then promote B's file using A's digest, or its deferred cleanup can delete B's staged download.

**Fix:** Use a unique temporary file per attempt in the model directory. Serialize publication, check cancellation after hashing, and atomically install the verified file without removing a valid winner. Clean up only the attempt's own staging file.

**Test:** Interleave two installers with a barrier after A opens its staging file. Give B a payload with an invalid hash. Assert that only verified bytes can appear at the final URL and neither installer deletes the other's file.

## 24. [medium] bug: `Sources/NamePingSpeech/WhisperModel.swift:42`

**Problem:** The installed-file shortcut trusts file existence alone. A truncated file, a directory named ggml-small.bin or a different model is considered ready and bypasses the pinned digest on every subsequent launch.

**Fails when:** Replace an installed model with a short invalid fixture. ensureInstalled returns it immediately and Settings reports Downloaded. A failed load leaves no usable in-app repair path.

**Fix:** Check regular-file type and size and validate the cached digest before first use or when file identity changes. Cache successful verification to avoid hashing 488 MB on every tap retry. Invalidate bad files and offer a verified repair.

**Test:** Inject a temporary model directory containing a directory, a truncated file, same-size wrong bytes and a valid fixture. Reject each invalid entry, verify repair and ensure repeat use of the unchanged valid file avoids another download.

## 25. [medium] packaging: `scripts/bundle.sh:7`

**Problem:** The release script builds only the host architecture, while the DMG name and requirements specify no architecture. The existing app executable is arm64 only even though the bundled Whisper framework contains both arm64 and x86_64.

**Fails when:** Build the distribution DMG on this Mac and install it on an Intel Mac running a supported macOS version. The main executable has no x86_64 slice, so it cannot launch.

**Fix:** Build both architectures for distribution and use the corresponding SwiftPM binary path, or publish separately labeled architecture-specific DMGs and state the supported architecture in the requirements.

**Test:** Check the executable and all embedded frameworks with lipo -archs before signing. For a universal release require both slices, verify the final signature and smoke-test both launch architectures.

## 26. [low] privacy: `Sources/NamePing/AppModel.swift:118`

**Problem:** The snapshot switch is independent of demo mode. A real snippet could reach a PNG if Apple returns a match during the short launch interval. I did not reproduce the timing. The supplied verification script does enable demo mode for menu captures.

**Fails when:** On an onboarded account, launch with NPOpenMenu and NPSnapshot while Zoom is playing speech, without NPDemoMentions. Reconciliation permits real capture before the menu is written to disk.

**Fix:** Disable live capture for every snapshot invocation and permit menu snapshots only with synthetic data. Consider excluding snapshot support from distribution builds.

**Test:** Exercise the launch-option matrix with a fake tap that immediately emits a sentinel. Verify the tap never starts when a snapshot path is present, even without the demo flag.

## 27. [low] concurrency: `Sources/NamePingSpeech/WhisperModel.swift:72`

**Problem:** The unchecked delegate's continuation is installed after the cancellation handler becomes active. A race is possible if cancellation completes the suspended URLSession task before installation. I have not confirmed that callback ordering on this macOS version.

**Fails when:** Cancel just before entering the handler. task.cancel() can run first. If didCompleteWithError observes nil before assignment, it drops completion and the later checked continuation waits forever.

**Fix:** Install and resume the task through a synchronized state machine that handles pre-cancellation and exactly-once completion, or use an async URLSession download API with a progress delegate.

**Test:** Inject a task that completes immediately on cancellation before resume. Repeatedly cancel before and during registration and require prompt cancellation with no lost or duplicate resume under Thread Sanitizer.

## 28. [low] simplification: `Sources/NamePing/AppModel.swift:273`

**Problem:** Engine selection and the unsupported-language warning independently enumerate the same locales. A settings change during listening also runs resolve again in prepareTranscriber. Pending resolutions are not shared.

**Fails when:** Select Apple and change languages during a meeting. The same set can trigger three supported-locale scans, with two separate asynchronous writers for resolvedEngine.

**Fix:** Return the unsupported languages alongside the effective engine from one resolver pass. Share that result for the current settings between the UI and transcription setup, discarding obsolete requests.

**Test:** Use a counting locale provider and delayed responses. Assert one lookup pass per settings generation, matching warning and engine, and no stale UI update after rapid language changes.
