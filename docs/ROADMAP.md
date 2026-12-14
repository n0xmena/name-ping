# NamePing roadmap

Current: v0.2.0 (DMG, public repo github.com/n0xmena/name-ping).
Next: see **Later**. Tick each box when the fix is merged with a test. Details per item: [reviews/astra-review-1.md](reviews/astra-review-1.md).

Flow: Astra fixes in its own T3 worktree -> fresh read-only review -> CHANGELOG -> GitHub release v0.2.0.

## v0.2.0 - Fixes (from Astra review 1)

### Critical
- [x] 1. Notifications must not outlive the app: no meeting speech in Notification Center; clear old mention notifications.

### High
- [x] 2. Capture only the real Zoom app and its own audio helpers.
- [x] 3. Duplicate-check resets per listening session (second meeting no longer drops mentions).
- [x] 4. Follow Zoom audio helpers that appear or restart mid-meeting.
- [x] 5. Handle USB/duplex audio interfaces (no silently dropped audio).
- [x] 6. Recover when the output device changes or is unplugged mid-call.
- [x] 7. Whisper never loses audio while loading or thinking.
- [x] 8. A failed speech engine stops cleanly, shows the problem and recovers.
- [x] 9. Apple engine reports failed languages instead of going quiet.
- [x] 10. Keep the real-time audio path light (no locks or allocations).

### Medium
- [x] 11. Catch names split across two transcript pieces.
- [x] 12. Overlapping transcript windows no longer block later mentions.
- [x] 13. Cooldown per name variant, as in the design spec.
- [x] 14. Wait for a stable word before alerting (no "Ann" from "Anna").
- [x] 15. No false matches from joined words ("part in" -> "Martin").
- [x] 16. Hindi/Bengali spelling variants (ZWJ/ZWNJ, nasal forms) match.
- [x] 17. Cancelling the Whisper download stays cancelled.
- [x] 18. One clear retry policy; show actionable errors in the menu.
- [x] 19. Save battery: idle when Zoom is silent.
- [x] 20. Bounded memory per Apple speech language.
- [x] 21. Safe quit while the Whisper model is loading.
- [x] 22. Ignore late events from a stopped session.
- [x] 23. Safe model download when retried or run twice.
- [x] 24. Verify the installed model file, offer repair.
- [x] 25. DMG runs on Intel and Apple Silicon Macs.

### Low
- [x] 26. Screenshot mode can never capture real speech.
- [x] 27. Download cancel race.
- [x] 28. Simplify engine/language selection.

## v0.2.0 - New features
- [x] **Quiet until my name**: one menu switch silences Zoom for you while NamePing keeps listening; sound returns on a mention, with banner + chime.

## Later
- [ ] **Optional replay**: on a mention, replay the last ~10 s (memory only, never saved).
- [ ] **Silent listening**: keep detecting mentions while Zoom's own speaker is muted.

## Release v0.2.0
- [x] Final read-only review (Claude Opus 5.5), review-2 fixes made
- [x] Re-check (review 3) done; F1, F2 fixed with tests; F3 docs
- [x] CHANGELOG.md written
- [x] Performance baseline ([metrics/baseline-v0.2.md](metrics/baseline-v0.2.md)); idle-memory regression fixed
- [x] DMG built and GitHub release published

## Ideas
- (add here)

## Not planned
- Muting one specific speaker: Zoom gives one mixed audio stream, so it is unreliable.
