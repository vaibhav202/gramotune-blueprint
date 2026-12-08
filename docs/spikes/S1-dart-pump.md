# S1 — Dart pump under jank

Status: ✅ GO (device legs done 2026-12-08; the emulator leg runs in CI on demand)
Box: 3 sessions · Spec: docs/03-engine-spec.md §3, §6, §13 · Risk: R1

## Question

Does the Dart pump stay glitch-free (0 xruns) under UI jank for 10+ minutes,
and which AAudio performance mode is best for battery? How do the AAudio frame
counters behave across pause, flush and seek?

## Method

- `packages/engine/tool/ffigen_aaudio.dart` generates the AAudio FFI bindings
  from the NDK header into `packages/engine/lib/src/bindings/aaudio.dart`
  (regenerate with `tool/gen_bindings.sh`).
- `packages/engine/lib/src/aaudio/output.dart` owns one stream (idempotent
  `close()`, handle counter), requests 500 ms capacity at the item's rate, and
  reads every granted value back.
- `packages/engine/lib/src/spike/pump_isolate.dart` runs the pump in its own
  isolate exactly like docs/03 §3: fill 100 ms, blocking `AAudioStream_write`
  with a 20 ms timeout, then yield to the event loop. Buffers are preallocated
  (no allocation in the hot loop).
- Jank harness: `app/lib/spike/s1_screen.dart` scrolls a 100k-row list with
  expensive per-item builds every frame plus allocation churn, while the pump
  runs in the engine isolate.
- Device: Nothing Phone (4a), Android 17 (API 37), arm64. The host emulator
  crashes on this machine (docs/dev-environment.md, section 4), so the device
  leg runs on real hardware.

## Measurements

Device: Nothing Phone (4a), Android 17 (API 37), arm64. Stream: 48 kHz,
stereo, float, 500 ms requested capacity, chained writes of 100 ms with a
20 ms timeout, then an event-loop yield.

| Leg | Mode | Duration | xruns | partial writes | write errors | Notes |
|---|---|---|---|---|---|---|
| probe | POWER_SAVING | 40 s (pause/flush/seek/resume) | 0 | 0 | 0 | timestamp behavior below |
| none | NONE | 10 min, jank on | 0 | 0 | 0 | 28,819,200 frames, ts lag ≈ 470 ms, CPU ≈ 3.5–3.7 % steady |
| powersave | POWER_SAVING | 30 min, jank on | 0 | 0 | 0 | 86,404,800 frames, ts lag ≈ 409 ms |
| powersave (10 min, CPU) | POWER_SAVING | 10 min, jank on | 0 | 0 | 0 | 28,814,400 frames, CPU 3.5–7.4 % (one 17.8 % sample at stop) |

The 30-minute leg ran 18:59:54–19:29:56 device time (confirmed in the audio
server session record: one session, 1802 s), with the jank harness scrolling a
100k-row list with expensive builds every frame.

Harness note: on this device the app occasionally ends up with two live
`S1Screen` states (two Flutter views in one process after repeated `am start`;
each logged its own `S1_START`). `PumpIsolate` keeps a static singleton so at
most one stream can be open per start; the xrun counters above are per stream
and both streams reported 0.

### Timestamp behavior across pause, flush and seek

From the probe leg (`eventLog`, frames written vs AAudio frame position):

```
pause:  w=499200 ts=478608    flush: w=499200 ts=487680
seek:   w=499200 ts=487680    start: w=499200 ts=487680
pause2: w=648000 ts=628368    start2: w=648000 ts=637440
```

- `getTimestamp` keeps returning a **monotonic frame position that does not
  reset** on pause, flush or seek. After the flush it advanced by another
  9,072 frames (~189 ms) with no new writes: the hardware kept presenting what
  was already buffered.
- At pause the timestamp lags frames written by 20,592 frames (~429 ms),
  consistent with the requested 500 ms capacity.
- Therefore the engine must **record a new base at every pause, flush and
  seek** and derive position as `ts.frame - base + itemStart` (docs/03 §6).
  Treating the timestamp as stream-lifetime absolute is wrong; so is assuming it
  resets on flush.

## Exit

**GO.** The Dart pump wrote 86.4M frames over 30 continuous minutes under UI
jank on the device with **0 xruns**, 0 partial writes and 0 write errors; the
same held for 10-minute legs in both performance modes. No C pump is needed
(D-004 stays untriggered).

Recommendations:

- Keep the default `POWER_SAVING` mode: it produced the same 0 xruns and no
  measurable CPU difference against `NONE` in this harness (3.5–7.4 % vs
  3.5–3.7 % of the whole process, dominated by the jank harness). The real
  battery comparison belongs to the soak protocol (docs/08 §9).
- Keep 500 ms buffer capacity with a 200–400 ms buffered-ahead target: the
  timestamp lag at pause (≈ 409–470 ms) shows the stream runs nearly full, so
  a shallower buffer has no evidence behind it yet.
- Position must rebase on every pause/flush/seek (see above).

The emulator leg runs in CI on demand (`s1_seconds` dispatch input); the
KVM-less emulator records xruns without asserting them (docs/08 §8). Two
dispatches on 2026-12-08 could not complete it: the emulator failed to boot
within the timeout both times (600 s default, then 1200 s), while the same
runner booted it in 434 s on 2026-11-11. No emulator xrun number is recorded;
the device legs above are the evidence. The nightly emulator job has the same
intermittent boot-timeout issue on hosted runners.
