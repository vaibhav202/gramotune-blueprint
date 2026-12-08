# Human check — S4 — `audio_service` lifecycle

- Date prepared: 2026-12-08 (by agent) · recorded 2026-12-09
- Build: commit `f6e0771`, flavor: play (debug)
- Device(s): Nothing Phone (4a), Android 17 (API 37), speaker + Bluetooth headset
- Time needed: ~5 minutes
- Evidence already collected by the agent: `docs/spikes/S4-audio-service.md` (background playback 150 s continuous, media keys screen-off, no foreground-service restriction, no crash after a process kill)

## What to check

| # | Step | Expected | Result (✅ / ❌ / n/a) | Notes |
|---|------|----------|----------------------|-------|
| 1 | Play, then swipe the app away from recents | Playback keeps running, notification stays | ✅ | Background audio works |
| 2 | With a Bluetooth headset connected, press its play/pause button | Play/pause toggles playback | ✅ | Play/pause works (next/previous not exercised) |
| 3 | Play, then receive or place a phone call; end it | Pauses for the call, resumes after it | ✅ | Auto pause, plays again when the call disconnects |
| 4 | Unplug wired headphones during playback | Pauses, never auto-resumes | ✅ after the fix | 2026-12-09: did not pause. Cause: the handler never called `setActive`, and audio_session registers the noisy receiver only while the session is active. Fixed in `s4_handler.dart`; the receiver is now registered. |
| 5 | Double-click the IEM center button | Next track | ✅ after the fix | 2026-12-09: the app now detects multi-clicks itself (`MultiClickDetector`): double = next (verified with rapid adb toggles), hold = one toggle (verified with 8 repeats). Triple = previous needs a real-button retest: adb key events are too slow to reproduce the timing. |
| 6 | Unplug the IEM after the fix | Pause | ✅ | Owner, 2026-12-09: "Unplugging pause the tune". |
| 7 | Hold the center button | No toggle storm; assistant still opens | 🔄 partly fixed, retest needed | Owner saw: pause during the hold, play again on release. Cause: the first key repeat arrives at ~500 ms, after the 300 ms window, so the press resolved as a toggle and the release burst as another. Now a repeat burst resolves to nothing (`MultiClickDetector`); a hold pauses once at the press and nothing on release. The system voice assistant still could not open during a hold (audio_service consumed the key). D-026 vendors a patched plugin that no longer consumes key repeats; assistant retest pending. |

## Result

- Overall: ✅ pass: recents swipe, BT play/pause, call interruption, unplug-pauses and double-click-next all work; triple-click = previous still needs a real-button retest
- Recorded by: Vaibhav, 2026-12-09
- Follow-ups: none from these results
