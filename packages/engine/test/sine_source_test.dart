import 'dart:math' as math;
import 'dart:typed_data';

import 'package:engine/engine.dart';
import 'package:test/test.dart';

void main() {
  group('SineSource', () {
    test('is continuous across chunk boundaries', () {
      // 44.1 kHz stereo, chunks of 441 frames (10 ms), 437 Hz so the
      // boundary never lands on a zero-crossing by construction.
      final sine = SineSource(
        sampleRate: 44100,
        channels: 2,
        framesPerChunk: 441,
        frequency: 437,
        amplitude: 0.5,
      );
      final first = sine.fill();
      final lastSampleOfChunk1 = first[first.length - 2];
      final second = sine.fill();

      // The last sample of chunk 1 and the first of chunk 2 are adjacent
      // samples of the same sine, so their difference is one step at most.
      final maxStep = 2 * math.pi * 437 / 44100 * 0.5 * 1.01;
      final delta = (second[0] - lastSampleOfChunk1).abs();
      expect(delta, lessThan(maxStep));
    });

    test('fills the whole chunk and keeps the buffer identity', () {
      final sine = SineSource(
        sampleRate: 48000,
        channels: 2,
        framesPerChunk: 480,
      );
      final a = sine.fill();
      final b = sine.fill();
      expect(a.length, 960);
      expect(identical(a, b), isTrue, reason: 'preallocated buffer is reused');
    });

    test('toInt16 maps the float range', () {
      final sine = SineSource(
        sampleRate: 48000,
        channels: 1,
        framesPerChunk: 480,
        amplitude: 1.0,
      );
      sine.fill();
      final out = Int16List(sine.framesPerChunk);
      sine.toInt16(out);
      expect(out.every((v) => v >= -32768 && v <= 32767), isTrue);
      expect(out.any((v) => v.abs() > 30000), isTrue);
    });
  });
}
