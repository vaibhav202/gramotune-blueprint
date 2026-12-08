# Patched `audio_service`

Vendored copy of `audio_service` **0.18.19** (MIT, see `LICENSE`), with one
local patch. Decision and rationale: **D-026** in `DECISIONS.md`.

The app uses this copy through `dependency_overrides` in the workspace root
`pubspec.yaml`. Do not edit anything else here; when a released version of the
plugin includes the patch, delete this directory and the override.

## Patch: do not consume key repeats

`android/src/main/java/com/ryanheise/audioservice/AudioService.java`, in
`MediaSessionCompat.Callback.onMediaButtonEvent`:

```diff
             @SuppressWarnings("deprecation")
             final KeyEvent event = (KeyEvent)mediaButtonEvent.getExtras().getParcelable(Intent.EXTRA_KEY_EVENT);
+            // Gramotune patch (D-026): do not consume key repeats, so a long
+            // press can still reach Android's voice-assistant gesture.
+            if (event.getRepeatCount() > 0) return false;
             if (event.getAction() == KeyEvent.ACTION_DOWN) {
```

Why: the receiver consumed every event, including the repeats of a held
headset button, so the long press never reached the system assistant gesture
(S4 report, `docs/spikes/S4-audio-service.md`). Returning false for repeats
lets the platform handle the hold while single, double and triple clicks keep
their normal path.

## Re-applying after an update

1. Copy the new version over this directory (keep this file).
2. Re-apply the diff above (it is two lines).
3. Update the version in this file, in `ARCHITECTURE.md` §12 and in the D-026
   entry if the patch is still needed.
