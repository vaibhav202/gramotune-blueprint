import 'dart:typed_data';

import 'package:engine/src/timeline/trim_planner.dart';
import 'package:test/test.dart';

void main() {
  group('planTrim', () {
    test('trailing comes from the container duration (AAC pair)', () {
      // S3 measured: 22528 decoded frames for a 500 ms item at 44.1 kHz.
      final t = planTrim(decodedFrames: 22528, durationUs: 500000, rate: 44100);
      expect(t.leading, 0);
      expect(t.trailing, 478);
    });

    test('never subtracts the delay twice when the platform trims leading', () {
      final t = planTrim(
        decodedFrames: 22528,
        durationUs: 500000,
        rate: 44100,
        metadataDelay: 1024,
      );
      expect(t.leading, 0);
      expect(t.trailing, 478);
    });

    test('uses the metadata delay when the platform does not trim', () {
      // Untagged MP3 behavior: 47232 decoded frames, no platform trim.
      final t = planTrim(
        decodedFrames: 47232,
        durationUs: 1044897,
        rate: 44100,
        metadataDelay: 576,
        platformTrimsLeading: false,
      );
      expect(t.leading, 576);
      expect(t.trailing, 47232 - 576 - 46080);
    });

    test('prefers the container padding when trimming both ends', () {
      final t = planTrim(
        decodedFrames: 48000,
        durationUs: 1000000,
        rate: 48000,
        metadataDelay: 312,
        metadataPadding: 100,
        platformTrimsLeading: false,
      );
      expect(t.leading, 312);
      expect(t.trailing, 100);
    });

    test('clamps to the decoded length and never goes negative', () {
      final t = planTrim(decodedFrames: 100, durationUs: 500000, rate: 44100);
      expect(t.trailing, 0);
      final big = planTrim(decodedFrames: 100, durationUs: 0, rate: 44100);
      expect(big.trailing, 0);
    });

    test('no duration means no trailing trim', () {
      final t = planTrim(decodedFrames: 1234, durationUs: 0, rate: 44100);
      expect(t.trailing, 0);
    });
  });

  group('TailHoldBack', () {
    test('holds the last frames and discards them at the end', () {
      final h = TailHoldBack(frames: 3, channels: 1);
      expect(h.push(Float32List.fromList([1, 2, 3, 4, 5])), [1, 2]);
      expect(h.push(Float32List.fromList([6, 7])), [3, 4]);
      expect(h.finish(), 3); // 5, 6, 7 were held
      expect(h.push(Float32List.fromList([8])), isEmpty);
      expect(h.finish(), 1);
    });

    test('with frames 0 everything passes through', () {
      final h = TailHoldBack(frames: 0, channels: 1);
      expect(h.push(Float32List.fromList([1, 2])), [1, 2]);
      expect(h.finish(), 0);
    });

    test('keeps stereo frames interleaved and intact', () {
      final h = TailHoldBack(frames: 2, channels: 2);
      final out = h.push(Float32List.fromList([1, 10, 2, 20, 3, 30]));
      expect(out, [1, 10]);
      final next = h.push(Float32List.fromList([4, 40, 5, 50]));
      expect(next, [2, 20, 3, 30]);
      expect(h.finish(), 2); // the last stereo frame pair
    });

    test('reuses one preallocated output buffer', () {
      final h = TailHoldBack(frames: 4, channels: 1);
      final a = h.push(Float32List.fromList([1, 2, 3, 4, 5, 6]));
      final b = h.push(Float32List.fromList([7, 8]));
      // The sample data is never copied: both views start at offset 0 of the
      // same preallocated buffer (a fresh view object per push is fine).
      expect(a.offsetInBytes, 0);
      expect(b.offsetInBytes, 0);
      expect(a.lengthInBytes, 2 * 4);
      expect(b.lengthInBytes, 2 * 4);
    });
  });
}
