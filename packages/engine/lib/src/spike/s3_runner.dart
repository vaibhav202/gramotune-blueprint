import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../mediandk/decoder.dart';
import 's2_runner.dart' show openFd, closeFd;

/// Spike S3 runner (docs/03-engine-spec.md §5, docs/08-testing-spec.md §4).
///
/// For every continuous-sine pair in `<dir>/fixtures`:
///  1. dumps the extractor track format (the delay/padding sources),
///  2. decodes both halves to PCM,
///  3. measures the join discontinuity for every trailing trim of the first
///     half and reports the best trim and its residual,
///  4. reports whether the metadata could supply that trim.
/// Appends JSON lines to `<dir>/s3-report.jsonl` and logs `S3_DONE`.
Future<void> runS3(String dir, {void Function(String)? log}) async {
  final fixtures = Directory('$dir/fixtures');
  final runDir = '$dir/run-${DateTime.now().millisecondsSinceEpoch}';
  Directory(runDir).createSync(recursive: true);
  final report = File('$runDir/s3-report.jsonl').openWrite();
  const pairs = <String, List<String>>{
    'flac': ['gapless-flac-a.flac', 'gapless-flac-b.flac'],
    'mp3': ['gapless-mp3-a.mp3', 'gapless-mp3-b.mp3'],
    'aac': ['gapless-aac-a.m4a', 'gapless-aac-b.m4a'],
    'opus': ['gapless-opus-a.ogg', 'gapless-opus-b.ogg'],
  };

  for (final entry in pairs.entries) {
    final format = entry.key;
    final a = File('${fixtures.path}/${entry.value[0]}');
    final b = File('${fixtures.path}/${entry.value[1]}');
    final result = <String, Object>{'pair': format};
    MediaCodecDecoder? da;
    MediaCodecDecoder? db;
    int? fda;
    int? fdb;
    try {
      fda = openFd(a.path);
      da = MediaCodecDecoder.open(fd: fda, offset: 0, length: a.lengthSync());
      result['formatA'] = _formatString(da);
      final pcmA = _decodeAll(da);
      final metaA = _Meta(da);

      fdb = openFd(b.path);
      db = MediaCodecDecoder.open(fd: fdb, offset: 0, length: b.lengthSync());
      result['formatB'] = _formatString(db);
      final pcmB = _decodeAll(db);
      final metaB = _Meta(db);

      result
        ..['rate'] = metaA.rate
        ..['channels'] = metaA.channels
        ..['encodingA'] = metaA.encoding
        ..['framesA'] = pcmA.length ~/ (metaA.channels * metaA.bytesPerSample)
        ..['framesB'] = pcmB.length ~/ (metaB.channels * metaB.bytesPerSample)
        ..['metaDelayA'] = metaA.delay ?? -1
        ..['metaPaddingA'] = metaA.padding ?? -1
        ..['metaDelayB'] = metaB.delay ?? -1
        ..['metaPaddingB'] = metaB.padding ?? -1;

      // Join error per trailing trim of A, in frames.
      final fa = _toFloat(pcmA, metaA.encoding);
      final fb = _toFloat(pcmB, metaB.encoding);
      final ch = metaA.channels;
      final slope = _naturalSlope(metaA.rate);
      final framesA = fa.length ~/ ch;
      var bestTrim = 0;
      var bestErr = double.infinity;
      final curve = <String, Object>{};
      for (var trim = 0; trim <= math.min(4096, framesA - 1); trim++) {
        final last = fa[(framesA - 1 - trim) * ch];
        final err = (fb[0] - last).abs();
        if (trim % 512 == 0) curve['$trim'] = err;
        if (err < bestErr) {
          bestErr = err;
          bestTrim = trim;
        }
      }
      result
        ..['joinErrorNoTrim'] = (fb[0] - fa[(framesA - 1) * ch]).abs()
        ..['naturalSlope'] = slope
        ..['bestTrim'] = bestTrim
        ..['bestTrimError'] = bestErr
        ..['curve'] = curve
        ..['ok'] = true;
    } on Object catch (e) {
      result
        ..['ok'] = false
        ..['error'] = '$e';
    } finally {
      da?.close();
      db?.close();
      if (fda != null && fda >= 0) closeFd(fda);
      if (fdb != null && fdb >= 0) closeFd(fdb);
      report.writeln(jsonEncode(result));
    }
  }
  report.writeln('{"done": true}');
  await report.close();
  log?.call('S3_DONE $runDir');
}

Uint8List _decodeAll(MediaCodecDecoder d) {
  final out = calloc<Uint8>(1 << 20);
  try {
    final bytes = BytesBuilder(copy: true);
    var retries = 0;
    while (true) {
      final n = d.readInto(out, 1 << 20);
      if (n == 0) break;
      if (n == -2) {
        if (++retries > 2000) throw StateError('stalled');
        continue;
      }
      if (n < 0) throw StateError('decode error $n');
      bytes.add(out.asTypedList(n));
    }
    return bytes.takeBytes();
  } finally {
    calloc.free(out);
  }
}

String _formatString(MediaCodecDecoder d) => d.trackFormatString;

Float32List _toFloat(Uint8List pcm, int encoding) {
  if (encoding == 4) {
    final f = Float32List.view(
      pcm.buffer,
      pcm.offsetInBytes,
      pcm.lengthInBytes ~/ 4,
    );
    return f;
  }
  final s = Int16List.view(
    pcm.buffer,
    pcm.offsetInBytes,
    pcm.lengthInBytes ~/ 2,
  );
  final f = Float32List(s.length);
  for (var i = 0; i < s.length; i++) {
    f[i] = s[i] / 32768.0;
  }
  return f;
}

double _naturalSlope(int rate) => 2 * math.pi * 437 / rate * 0.5;

final class _Meta {
  _Meta(MediaCodecDecoder d)
    : rate = d.outputSampleRate,
      channels = d.outputChannels,
      encoding = d.outputPcmEncoding,
      delay = d.encoderDelay,
      padding = d.encoderPadding;

  final int rate;
  final int channels;
  final int encoding;
  final int? delay;
  final int? padding;

  int get bytesPerSample => encoding == 4 ? 4 : 2;
}
