# NamePing performance baseline

> Update: the idle-memory regression found here (15 → 285 MB) is fixed in `6ad476f`. Idle footprint with Apple selected is now 14 MB (median of 3 launches, `footprint -p`, Zoom closed).

14 December 2026 (IST) · Mac17,3 · Apple M5, 10 cores · 16 GiB RAM · macOS 26.6.2 (25G83) · native arm64

Release builds from local `main` at `54ae980` (v0.1.0) and `v0.2-metrics` at `0ab7933` (v0.2.0). Zoom was installed and closed. The English speech assets and multilingual ggml-small model were already on disk. MB are decimal throughout.

## Regressions over 10%

- With Zoom closed, the app used about **19×** as much physical memory with either engine selected. Its launch-to-idle peak reached about **504 MB**. v0.2.0 checks the installed Whisper model's SHA-256 at launch even when Apple is selected. This run did not isolate how much that check contributed.
- With Whisper selected, idle app interrupt wakeups rose **24.7%** in the pooled median (+0.176/s). This small absolute change was sensitive to the batch. The first batch rose 12.4% and the second was effectively tied.
- The app grew **27.9%** and the DMG **21.7%**. The v0.1.0 executable was arm64 only. The v0.2.0 executable also includes x86_64.

## Results

The table gives sample counts per version. Timings, short-window costs and process peaks use the median of six individual observations from fresh processes, three from the full run and three from a separate quick run. Each eight-clip accuracy check gave identical counts in both runs. Sizes are from the full build. Each soak is one continuous memory series.

Active Whisper CPU rose 21.7% in the first batch and was effectively tied in the second, for a pooled increase of 3.7%. Apple idle wakeups rose 12.4% in the first batch and 6.7% overall. Use caution with startup comparisons too. Whisper load medians were 375.8 and 368.6 ms in the first batch, then 159.1 and 152.5 ms in the second. The pooled difference overstates the within-batch change.

| metric | engine (Apple / Whisper / n/a) | v0.1.0 | v0.2.0 | unit | runs (n) | how measured |
|---|---|---:|---:|---|---:|---|
| Cold start to clickable menu | Apple | not measured: no readiness signal | not measured: no readiness signal | ms | 0 | Status item absent from WindowServer listing |
| Cold start to clickable menu | Whisper | not measured: no readiness signal | not measured: no readiness signal | ms | 0 | Same limitation |
| Cold launch proxy | Apple | 148.9 | 134.5 | ms | 6 | Spawn to macOS launch completion |
| Cold launch proxy | Whisper | 122.3 | 105.7 | ms | 6 | Spawn to macOS launch completion |
| Engine preparation proxy | Apple | 128.3 | 127.0 | ms | 6 | SpeechAnalyzer creation through prepareToAnalyze |
| Model load | Whisper | 316.7 | 263.3 | ms | 6 | whisper.cpp GPU context initialization |
| Idle app footprint, no Zoom | Apple | 14.73 | 285.42 | MB | 6 | vmmap physical footprint |
| Idle app footprint, no Zoom | Whisper | 14.89 | 285.47 | MB | 6 | vmmap physical footprint |
| Launch-to-idle peak | Apple | 14.84 | 504.42 | MB | 6 | vmmap peak |
| Launch-to-idle peak | Whisper | 14.89 | 504.47 | MB | 6 | vmmap peak |
| Silent Zoom proxy footprint | Apple | 5.69 | 4.07 | MB | 6 | Zero PCM, pipeline vmmap |
| Silent Zoom proxy footprint | Whisper | 690.43 | 4.06 | MB | 6 | Zero PCM, pipeline vmmap |
| Active footprint | Apple | 6.66 | 6.77 | MB | 6 | Looped speech, pipeline vmmap |
| Active footprint | Whisper | 705.01 | 705.22 | MB | 6 | Looped speech, pipeline vmmap |
| Active peak | Apple | 6.66 | 6.77 | MB | 6 | Pipeline vmmap peak including load |
| Active peak | Whisper | 734.48 | 734.68 | MB | 6 | Pipeline vmmap peak including load |
| Soak start | Apple | 6.77 | 6.93 | MB | 1 | Physical footprint after warm-up |
| Soak start | Whisper | 732.27 | 733.04 | MB | 1 | Physical footprint after warm-up |
| Soak end | Apple | 11.22 | 11.50 | MB | 1 | Minute 60 |
| Soak end | Whisper | 646.64 | 647.23 | MB | 1 | Minute 60 |
| Soak maximum | Apple | 15.30 | 15.60 | MB | 1 | Largest of 61 samples |
| Soak maximum | Whisper | 732.28 | 733.46 | MB | 1 | Largest of 61 samples |
| Soak trend | Apple | +5.13 | +5.19 | MB/h | 1 | Least squares over 61 samples |
| Soak trend | Whisper | −16.09 | −17.01 | MB/h | 1 | Least squares over 61 samples |
| Idle app CPU, no Zoom | Apple | 0.12 | 0.12 | % | 6 | ps CPU time / wall time |
| Idle app CPU, no Zoom | Whisper | 0.12 | 0.00 | % | 6 | ps CPU time / wall time |
| Silent Zoom proxy CPU | Apple | 3.27 | 0.83 | % | 6 | Zero PCM, pipeline ps |
| Silent Zoom proxy CPU | Whisper | 1.31 | 0.77 | % | 6 | Zero PCM, pipeline ps |
| Active CPU | Apple | 3.44 | 3.27 | % | 6 | Looped speech, pipeline ps |
| Active CPU | Whisper | 4.86 | 5.04 | % | 6 | Looped speech, pipeline ps |
| Idle app wakeups, no Zoom | Apple | 0.833 | 0.889 | /s | 6 | Interrupt counter delta / elapsed time |
| Idle app wakeups, no Zoom | Whisper | 0.713 | 0.889 | /s | 6 | Interrupt counter delta / elapsed time |
| Silent Zoom proxy wakeups | Apple | 49.92 | 49.83 | /s | 6 | Zero PCM, pipeline interrupts |
| Silent Zoom proxy wakeups | Whisper | 202.12 | 50.00 | /s | 6 | Zero PCM, pipeline interrupts |
| Active wakeups | Apple | 49.70 | 49.89 | /s | 6 | Looped speech, pipeline interrupts |
| Active wakeups | Whisper | 199.88 | 202.39 | /s | 6 | Looped speech, pipeline interrupts |
| Mention callback latency | Apple | 3,687 | 3,688 | ms | 6 | First word onset to onMention |
| Mention callback latency | Whisper | 2,395 | 2,396 | ms | 6 | First word onset to onMention |
| Visible notification latency | n/a | not measured: no delivery signal | not measured: no delivery signal | ms | 0 | macOS controls presentation |
| Hits | Apple | 2 | 2 | alerts | 2 × 4 | Correct target on positive clips per script |
| Hits | Whisper | 3 | 3 | alerts | 2 × 4 | Correct target on positive clips per script |
| Misses | Apple | 2 | 2 | clips | 2 × 4 | Positives without a correct alert per script |
| Misses | Whisper | 1 | 1 | clips | 2 × 4 | Positives without a correct alert per script |
| False alerts | Apple | 1 | 0 | alerts | 2 × 8 | All extra or incorrect alerts per script |
| False alerts | Whisper | 1 | 0 | alerts | 2 × 8 | All extra or incorrect alerts per script |
| App size | n/a | 8,114,705 | 10,376,001 | bytes | 1 | Sum of regular file lengths |
| DMG size | n/a | 3,272,429 | 3,982,714 | bytes | 1 | stat on ad-hoc distribution image |
| Whisper model size | Whisper | 487,601,967 | 487,601,967 | bytes | 1 | stat on shared ggml-small.bin |
| Quiet-until-my-name switch | n/a | not measured: feature absent | not measured: no active tap | ms | 0 | Zoom closed, capture permission ungranted |

## How to repeat

Run `scripts/bench.sh` from the checkout with Zoom closed, then `scripts/bench.sh --quick` for the second batch without the soak. Pool the individual trials before taking each median. To repeat these exact revisions after branches move, run `NAMEPING_BASE=54ae980 NAMEPING_HEAD=0ab7933 scripts/bench.sh`. Use macOS 26 with Command Line Tools, the Samantha voice, en-US Speech assets, cached whisper.cpp framework and installed ggml-small. The script prints individual numeric observations and summaries.

Both trees were exported with `git archive` to a temporary directory and built with their own `scripts/make-dmg.sh`, which calls `scripts/bundle.sh`. Sizes precede launch isolation. The benchmark uses a separate bundle identifier per build and temporary defaults for each launch test. Demo mode suppresses capture and seeds sample mentions. The script checks `ps` before measurement, waits out Swift builds and tests, and rejects short CPU windows if a check finds interference. The reported soak has no missed minutes. An interrupted preliminary series was discarded.

### Measurement boundaries

- **Launch** uses a new process with normal OS caches. Polling `NSRunningApplication.isFinishedLaunching` every 5 ms gives a launch proxy. Neither revision exposes a clickable status-item timestamp. Both defer speech startup until a listening session, and v0.2.0 also waits for sound. Engine preparation was timed separately in fresh processes. Apple uses a standalone analyzer with the revision's reporting options. Whisper uses the same file initialization and GPU flag as the app. Adding these times would misrepresent startup.
- **Speech** uses an optimized helper linked to each build's release Core and Speech objects. It plays synthetic mono PCM into the pipeline at 16 kHz in 20 ms blocks. v0.2.0 also runs its actual SpeechGate. The silent proxy feeds zeros from a fresh session. No live Zoom audio, Core Audio capture, speaker output, app UI, external Speech services or GPU-wide costs are included in the pipeline numbers. The playback loop itself contributes wakeups. Compare like rows across releases. Adding app and helper footprints would double-count shared costs.
- **Sampling** starts after 3 s for the app or 6 s for speech. Each CPU window includes eight one-second waits and process checks. CPU is the change in `ps -o time` divided by actual elapsed time, with one core equal to 100%. The 10 ms resolution limits small differences. A zero median means CPU time fell below that resolution in most windows. Wakeups use the change in Darwin's `ri_interrupt_wkups` over the same window. `vmmap --summary` gives end-of-window and lifetime peak physical footprint.
- **Soak** runs four concurrent helper processes for memory only. Each loops the first clip, warms up for 30 s, then samples `ri_phys_footprint` every minute from 0 through 60. Alert counts advanced in every interval. The slope fits actual elapsed hours. Whisper's negative slope reflects an early drop by minute 2. Apple had a transient high at minute 58. A single hour cannot establish a leak.
- **Missing signals** would need timestamp-only instrumentation at status-button readiness, notification submission and around the Core Audio mute property write with an authorized synthetic tap. Submission and property-write completion still cannot prove visible banner or audible playback timing. No app hooks were added.

### Fixed English script and scoring

`say -v Samantha -r 165` generated temporary WAVs. The profile was Martin with Ann as a variant. Each clip ran once per batch, version and engine in its own process with 300 ms of leading silence, padding to 7 s and a final drain. Only alert IDs and timings were scored. The first four clips contain one target each.

1. Martin, can you share the sales report with us today?
2. Ann, please walk us through the next slide.
3. Martin, did you get the invitation?
4. Ann, could you check the notes before lunch?
5. Anna, please walk us through the next slide.
6. We will take part in the planning meeting.
7. The next train leaves in ten minutes.
8. Please share your screen when you are ready.

Both versions caught both Martin clips. Apple missed both Ann clips and Whisper missed the fourth clip. Neither engine fired on Anna. Both fired on “part in” only in v0.1.0. This is a small fixed regression check with one voice.

Latency uses three separate repetitions of clip 1 per batch, excluded from accuracy. Time starts at the first sample above 0.01 absolute amplitude on the playback timeline and ends at the first correct `MentionPipeline.onMention` callback. This includes recognition startup and buffering.
