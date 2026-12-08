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
| 4 | Unplug wired headphones during playback | Pauses, never auto-resumes | ⬜ not checked | |

## Result

- Overall: ✅ pass for the three checks recorded (the headphone-unplug check is still open)
- Recorded by: Vaibhav, 2026-12-09
- Follow-ups: none from these results
