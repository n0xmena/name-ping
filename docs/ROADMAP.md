# NamePing roadmap

Current: v0.1.0 (DMG, public repo github.com/n0xmena/name-ping).
Next: **v0.2.0**. Tick each box when the fix is merged with a test. Details per item: [reviews/astra-review-1.md](reviews/astra-review-1.md).

Flow: Astra fixes in its own T3 worktree -> fresh read-only Astra review -> CHANGELOG -> GitHub release v0.2.0.

## v0.2.0 - Fixes (from Astra review 1)

### Critical
- [x] 1. Notifications must not outlive the app: no meeting speech in Notification Center; clear old mention notifications.

### High
- [x] 2. Capture only the real Zoom app and its own audio helpers.
- [x] 3. Duplicate-check resets per listening session (second meeting no longer drops mentions).
- [x] 4. Follow Zoom audio helpers that appear or restart mid-meeting.
- [x] 5. Handle USB/duplex audio interfaces (no silently dropped audio).
- [ ] 6. Recover when the output device changes or is unplugged mid-call.
- [ ] 7. Whisper never loses audio while loading or thinking.
- [ ] 8. A failed speech engine stops cleanly, shows the problem and recovers.
- [ ] 9. Apple engine reports failed languages instead of going quiet.
- [ ] 10. Keep the real-time audio path light (no locks or allocations).

### Medium
- [ ] 11. Catch names split across two transcript pieces.
- [ ] 12. Overlapping transcript windows no longer block later mentions.
- [ ] 13. Cooldown per name variant, as in the design spec.
- [ ] 14. Wait for a stable word before alerting (no "Ann" from "Anna").
- [ ] 15. No false matches from joined words ("part in" -> "Martin").
- [ ] 16. Hindi/Bengali spelling variants (ZWJ/ZWNJ, nasal forms) match.
- [ ] 17. Cancelling the Whisper download stays cancelled.
- [ ] 18. One clear retry policy; show actionable errors in the menu.
- [ ] 19. Save battery: idle when Zoom is silent.
- [ ] 20. Bounded memory per Apple speech language.
- [ ] 21. Safe quit while the Whisper model is loading.
- [ ] 22. Ignore late events from a stopped session.
- [ ] 23. Safe model download when retried or run twice.
- [ ] 24. Verify the installed model file, offer repair.
- [ ] 25. DMG runs on Intel and Apple Silicon Macs.

### Low
- [ ] 26. Screenshot mode can never capture real speech.
- [ ] 27. Download cancel race.
- [ ] 28. Simplify engine/language selection.

## v0.2.0 - New features
- [ ] **Quiet until my name**: one menu switch silences Zoom for you while NamePing keeps listening; sound returns on a mention, with banner + chime.

## Later
- [ ] **Optional replay**: on a mention, replay the last ~10 s (memory only, never saved).
- [ ] **Silent listening**: keep detecting mentions while Zoom's own speaker is muted.

## Release v0.2.0
- [ ] Final read-only Astra review passes
- [ ] CHANGELOG.md written
- [ ] DMG built and GitHub release published

## Ideas
- (add here)

## Not planned
- Muting one specific speaker: Zoom gives one mixed audio stream, so it is unreliable.
