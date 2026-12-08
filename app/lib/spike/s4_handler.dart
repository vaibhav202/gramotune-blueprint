import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:engine/engine.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;

/// Spike S4 handler (docs/05-android-platform-spec.md §5, §6, §9):
/// a thin `audio_service` adapter over the S1 engine isolate.
///
/// It proves the lifecycle contract with real platform audio in the engine
/// isolate: notification, media buttons, headset events, focus, and
/// background survival.
final class S4AudioHandler extends BaseAudioHandler {
  S4AudioHandler() {
    unawaited(_configureSession());
    _broadcast(playing: false, processing: AudioProcessingState.idle);
    mediaItem.add(_queue.first);
  }

  final PumpIsolate _pump = PumpIsolate();
  bool _started = false;
  bool _playing = false;
  int _index = 0;
  Timer? _ticker;
  bool _pausedForInterruption = false;

  static const List<MediaItem> _queue = <MediaItem>[
    MediaItem(
      id: 's4-1',
      title: 'S4 · Lifecycle tone A',
      artist: 'Gramotune spike',
      album: 'S4',
      duration: Duration(hours: 1),
    ),
    MediaItem(
      id: 's4-2',
      title: 'S4 · Lifecycle tone B',
      artist: 'Gramotune spike',
      album: 'S4',
      duration: Duration(hours: 1),
    ),
    MediaItem(
      id: 's4-3',
      title: 'S4 · Lifecycle tone C',
      artist: 'Gramotune spike',
      album: 'S4',
      duration: Duration(hours: 1),
    ),
  ];

  Future<void> _configureSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    session.interruptionEventStream.listen((event) {
      if (event.begin) {
        switch (event.type) {
          case AudioInterruptionType.duck:
            // No software gain in the spike; record it.
            _log('duck');
          case AudioInterruptionType.pause:
          case AudioInterruptionType.unknown:
            // Remember whether we resume when the interruption ends.
            _pausedForInterruption = _playing;
            unawaited(_pauseNow());
        }
      } else if (_pausedForInterruption) {
        // Resume only if we paused because of a transient loss.
        _pausedForInterruption = false;
        unawaited(_playNow());
      }
    });
    session.becomingNoisyEventStream.listen((_) {
      _log('becoming noisy');
      unawaited(_pauseNow());
    });
  }

  void _log(String message) {
    // Visible in logcat under the flutter tag during the spike.
    debugPrintSynchronously('S4_EVENT $message');
    playbackState.add(playbackState.value.copyWith(errorMessage: message));
  }

  void _broadcast({
    required bool playing,
    AudioProcessingState processing = AudioProcessingState.ready,
    Duration position = Duration.zero,
  }) {
    _playing = playing;
    playbackState.add(
      PlaybackState(
        controls: <MediaControl>[
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const <MediaAction>{MediaAction.seek},
        androidCompactActionIndices: const <int>[0, 1, 2],
        processingState: processing,
        playing: playing,
        updatePosition: position,
      ),
    );
  }

  // ---- multi-click handling -------------------------------------------------
  // The platform sends every center-button press as one play/pause toggle, so
  // double click (next), triple click (previous) and hold are detected here.
  final MultiClickDetector _multiClick = MultiClickDetector();
  Timer? _clickTimer;
  bool _firstClickWantsPlay = false;

  @override
  Future<void> play() async {
    _mediaClick(playRequested: true);
  }

  @override
  Future<void> pause() async {
    _mediaClick(playRequested: false);
  }

  void _mediaClick({required bool playRequested}) {
    if (!_multiClick.pending) _firstClickWantsPlay = playRequested;
    _multiClick.click();
    _log('click (want play: $playRequested)');
    _clickTimer?.cancel();
    _clickTimer = Timer(_multiClick.window, () {
      final gesture = _multiClick.resolve();
      _log('gesture: $gesture');
      switch (gesture) {
        case Gesture.toggle:
          unawaited(_firstClickWantsPlay ? _playNow() : _pauseNow());
        case Gesture.next:
          unawaited(skipToNext());
        case Gesture.previous:
          unawaited(skipToPrevious());
        case null:
          break;
      }
    });
  }

  Future<void> _playNow() async {
    // Activate the session: becoming-noisy events are only delivered while it
    // is active (audio_session registers its receiver on activation).
    final session = await AudioSession.instance;
    await session.setActive(true);
    if (!_started) {
      await _pump.start(
        const PumpConfig(durationSeconds: 0),
        onStats: (s) {
          // Update the notification position once per second.
          if (_playing) {
            _broadcast(
              playing: true,
              position: Duration(
                milliseconds: (s.framesWritten * 1000) ~/ 48000,
              ),
            );
          }
        },
      );
      _started = true;
    } else {
      _pump.command('start');
    }
    mediaItem.add(_queue[_index]);
    _broadcast(playing: true);
    _ticker ??= Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_playing) return;
      final s = _pump.last;
      if (s != null) {
        _broadcast(
          playing: true,
          position: Duration(milliseconds: (s.framesWritten * 1000) ~/ 48000),
        );
      }
    });
  }

  Future<void> _pauseNow() async {
    if (_started) _pump.command('pause');
    _broadcast(playing: false);
    final session = await AudioSession.instance;
    await session.setActive(false);
  }

  @override
  Future<void> stop() async {
    await _pump.stop();
    _started = false;
    _ticker?.cancel();
    _ticker = null;
    _broadcast(playing: false, processing: AudioProcessingState.idle);
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    if (_started) _pump.command('seek');
  }

  @override
  Future<void> skipToNext() async {
    _index = (_index + 1) % _queue.length;
    _log('skipToNext -> ${_queue[_index].title}');
    mediaItem.add(_queue[_index]);
  }

  @override
  Future<void> skipToPrevious() async {
    _index = (_index - 1 + _queue.length) % _queue.length;
    mediaItem.add(_queue[_index]);
  }
}
