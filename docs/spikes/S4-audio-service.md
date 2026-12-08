# S4 — `audio_service` lifecycle

Status: ✅ GO (scenarios 2–5 verified by machine; 1 and Bluetooth buttons are human checks)
Box: 2 sessions · Spec: docs/05-android-platform-spec.md §5, §6, §9 · Risk: R4 · D-008

## Method

- `app/lib/spike/s4_handler.dart`: `S4AudioHandler extends BaseAudioHandler`
  (audio_service 0.18.19) as a thin adapter over the S1 engine isolate
  (`PumpIsolate`): play/pause/seek/skip map to engine commands, playback state
  and media item are mirrored back, a 3-item fake queue exercises skip, and
  `audio_session` is configured as music with interruption/noisy handling.
- `app/lib/spike/s4_screen.dart`: control surface plus live session state.
- Manifest: `com.ryanheise.audioservice.AudioServiceActivity` as the app
  activity, the `AudioService` foreground service
  (`foregroundServiceType="mediaPlayback"`) and `MediaButtonReceiver` (05 §5).
- Driven from adb: media keys (`input keyevent`), home/sleep/wake, `am kill`,
  and `dumpsys media_session` / `dumpsys notification` for evidence.
- Device: Nothing Phone (4a), Android 17 (API 37).

## Results per scenario (05 §5)

1. **Swipe from recents keeps playback** — ✅ (owner, 2026-12-09: background
   audio works). The recents card cannot be dismissed reliably from adb, so
   the owner checked it.
2. **Destroying/backgrounding the Activity does not stop playback** — ✅.
   HOME + screen off: the media session stayed `PLAYING` and its position moved
   from 30 s to 180 s over 150 s of screen-off time (continuous).
3. **OS kills the process** — ✅ with two findings. After `am kill` (paused,
   backgrounded): the process is gone; on relaunch there is no crash
   (0 `FATAL EXCEPTION`) and the session is idle, playing nothing. The queue
   index is not persisted yet (the spike has no storage; M2 owns that), and the
   **notification record lingered** after the kill on this device even though
   the spec expects it to disappear (follow-up for M4).
4. **Headset/Bluetooth buttons with the screen off** — ✅ for the wired/media
   key path: PAUSE → `PAUSED`, PLAY → `PLAYING`, NEXT → item B, PREVIOUS → item A,
   all with the screen off. Bluetooth play/pause: ✅ (owner, 2026-12-09);
   next/previous on Bluetooth were not exercised.
5. **Start playback from a media button after a long background** — ✅.
   After 60 s in the background, a PLAY media key resumed playback
   (`PLAYING`, position 5.3 s) with **no** `ForegroundServiceStartNotAllowed`
   in logcat.

## D-008

The manifest can name `AudioServiceActivity` directly: no plugin fork and no
Kotlin shim are needed, so the fallbacks in D-008 stay unused. (The existing
`MainActivity.kt` is now unreferenced; it can be removed once the owner signs
off on this structure.)

## Interruption (05 §6)

A phone call during playback pauses and resumes after the call ends: ✅
(owner, 2026-12-09). Headphone unplug is still open.

## Voice assistant on a long press

The Android convention is that holding the wired-remote button opens the voice
assistant. Our app overlaps it: `audio_service`'s `MediaButtonReceiver`
consumes the key (`onMediaButtonEvent` always returns true), so the long press
never reaches the system gesture and nothing in Dart can un-consume it. With
the current detector a hold does at most one toggle and the release burst does
nothing. Fully giving the long press back needs a plugin change (ignore
events with `repeatCount > 0`) - a fork or upstream patch, which D-008 makes an
ADR question for the owner. **D-026 accepted 2026-12-09**: the plugin is
vendored in `third_party/audio_service` with exactly that patch
(`PATCH.md`), and repeats are no longer consumed. Owner retest of the
assistant gesture pending.

## Open

- Headphone unplug (owner, 2026-12-09): **did not pause** before the fix. Root
  cause: the handler never activated the audio session, and audio_session
  registers `AUDIO_BECOMING_NOISY` only while the session is active. `play()`
  and `pause()` now call `setActive(true/false)`; the receiver is confirmed
  registered afterward. Retest needed.
- IEM center-button double-click (next): fixed. The platform sends each press
  as a separate play/pause toggle, so the app now detects the gestures itself
  (`MultiClickDetector` in the engine): 1 = toggle, 2 = next, 3 = previous,
  4+ (hold) = one toggle. Double-click and hold verified with rapid adb key
  events; triple-click needs a real-button retest (adb events are too slow to
  reproduce the timing). A hold still toggles once when the press resolves
  (the first repeat arrives at ~500 ms, after the 300 ms window), but the
  release burst now resolves to nothing, so it no longer toggles a second time.
- The lingering notification after a process kill (scenario 3).

## Exit

**GO.** All five scenarios pass or are reduced to a human check; D-008's
adapter design holds.
