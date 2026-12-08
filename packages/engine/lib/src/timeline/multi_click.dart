/// Multi-click detection for a single headset button (the IEM center button).
///
/// The platform delivers every press as one play/pause toggle: a double click
/// arrives as two toggles, a hold as a stream of repeats. This detector turns
/// that into the conventional gestures:
///
///  * 1 click  → toggle play/pause
///  * 2 clicks → next
///  * 3 clicks → previous
///  * 4 or more (a hold) → nothing: the burst is swallowed, so releasing a
///    held button never toggles a second time
///
/// Every click restarts the window, so a held button produces one gesture at
/// most, never a play/pause storm. The single click is resolved after [window]
/// so a second click can still upgrade it; that delay is the price of not
/// pausing audibly before skipping.
library;

enum Gesture { toggle, next, previous }

final class MultiClickDetector {
  MultiClickDetector({this.window = const Duration(milliseconds: 300)});

  /// Time from the last click to the resolution of the gesture.
  final Duration window;

  int _clicks = 0;

  /// Registers a click. Always returns null: the gesture is decided by
  /// [resolve] once the window expires.
  Gesture? click() {
    _clicks++;
    return null;
  }

  /// Called when the window has expired: returns the gesture and resets.
  Gesture? resolve() {
    final n = _clicks;
    _clicks = 0;
    return switch (n) {
      0 => null,
      1 => Gesture.toggle,
      2 => Gesture.next,
      3 => Gesture.previous,
      _ => null, // a held button: swallow the repeat burst
    };
  }

  /// True while a click is waiting for the window.
  bool get pending => _clicks > 0;
}
