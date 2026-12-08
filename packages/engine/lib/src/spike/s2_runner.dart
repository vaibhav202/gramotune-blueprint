import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../mediandk/decoder.dart';

/// Opens [path] read-only with libc `open` and returns the fd (the caller
/// closes it). Used by the spike to feed `AMediaExtractor_setDataSourceFd`,
/// the same call the content:// path uses.
int openFd(String path) {
  final libc = DynamicLibrary.process();
  final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Char>, Int32),
        int Function(Pointer<Char>, int)
      >('open');
  final cPath = path.toNativeUtf8();
  try {
    return open(cPath.cast(), 0 /* O_RDONLY */);
  } finally {
    malloc.free(cPath);
  }
}

/// Closes an fd opened with [openFd].
void closeFd(int fd) {
  final libc = DynamicLibrary.process();
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  close(fd);
}

/// Runs at most once per process: the app can end up with a second UI
/// instance on some devices, and two runs would share the report and PCM files.
bool _done = false;

/// Spike S2 matrix runner (docs/03-engine-spec.md §4, docs/08 §3).
///
/// Decodes every file under `<dir>/fixtures` with the NDK decoder, writes the
/// raw PCM to `<dir>/pcm/<name>.raw` (for host-side hash / RMS comparison), runs
/// a seek test (`<name>.seek.raw`), and appends one JSON object per file to
/// `<dir>/run-<epochMs>/s2-report.jsonl`. Ends with `{"done": true}` and
/// logs `S2_DONE <runDir>`.
Future<void> runS2(String dir, {void Function(String)? log}) async {
  if (_done) return;
  _done = true;
  await _runS2(dir, log: log);
}

Future<void> _runS2(String dir, {void Function(String)? log}) async {
  // One directory per run: a duplicated UI instance can run the matrix twice
  // in the same process, and shared output files would corrupt the evidence.
  final runDir = '$dir/run-${DateTime.now().millisecondsSinceEpoch}';
  final fixtures = Directory('$dir/fixtures');
  final pcmDir = Directory('$runDir/pcm')..createSync(recursive: true);
  final report = File('$runDir/s2-report.jsonl')
      .openWrite(mode: FileMode.write);
  final files =
      fixtures
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => !f.path.endsWith('manifest.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  for (final file in files) {
    final name = file.path.split('/').last;
    final entry = <String, Object>{'file': name};
    MediaCodecDecoder? decoder;
    int? fd;
    RandomAccessFile? sink;
    RandomAccessFile? seekSink;
    try {
      // fd-based source: the same call the content:// path uses (03 §4).
      fd = openFd(file.path);
      if (fd < 0) throw StateError('open failed: $fd');
      decoder = MediaCodecDecoder.open(
        fd: fd,
        offset: 0,
        length: file.lengthSync(),
      );
      entry
        ..['mime'] = decoder.mime
        ..['trackRate'] = decoder.trackSampleRate
        ..['trackChannels'] = decoder.trackChannels
        ..['trackEncoding'] = decoder.trackPcmEncoding
        ..['durationUs'] = decoder.durationUs;

      final out = calloc<Uint8>(1 << 20);
      try {
        sink = File('${pcmDir.path}/$name.raw').openSync(mode: FileMode.write);
        final sw = Stopwatch()..start();
        var bytes = 0;
        var retries = 0;
        while (true) {
          final n = decoder.readInto(out, 1 << 20);
          if (n == 0) break;
          if (n == -2) {
            if (++retries > 1000) throw StateError('stalled');
            continue;
          }
          if (n < 0) throw StateError('decode error $n');
          sink.writeFromSync(out.asTypedList(n));
          bytes += n;
          if (sw.elapsed > const Duration(minutes: 2)) {
            entry['truncated'] = true;
            break;
          }
        }
        sw.stop();
        final bps = decoder.bytesPerSample;
        final frames = bytes ~/ (bps * decoder.outputChannels);
        entry
          ..['outRate'] = decoder.outputSampleRate
          ..['outChannels'] = decoder.outputChannels
          ..['outEncoding'] = decoder.outputPcmEncoding
          ..['bytes'] = bytes
          ..['frames'] = frames
          ..['decodeMs'] = sw.elapsedMilliseconds
          ..['realtimeFactor'] = decoder.durationUs > 0
              ? (sw.elapsedMicroseconds / decoder.durationUs).toStringAsFixed(4)
              : 'n/a';

        // Seek test: 500 ms in (or the middle for short files), then 200 ms of
        // output dumped for comparison with the reference.
        final targetUs = decoder.durationUs > 1_000_000
            ? 500_000
            : decoder.durationUs ~/ 2;
        decoder.seekTo(targetUs);
        seekSink = File('${pcmDir.path}/$name.seek.raw')
            .openSync(mode: FileMode.write);
        var seekBytes = 0;
        retries = 0;
        while (seekBytes < 200 * 48 * 4) {
          final n = decoder.readInto(out, 1 << 20);
          if (n == 0) break;
          if (n == -2) {
            if (++retries > 1000) break;
            continue;
          }
          if (n < 0) break;
          seekSink.writeFromSync(out.asTypedList(n));
          seekBytes += n;
        }
        entry
          ..['seekTargetUs'] = targetUs
          ..['seekBytes'] = seekBytes
          ..['ok'] = true;
      } finally {
        calloc.free(out);
      }
    } on Object catch (e) {
      entry
        ..['ok'] = false
        ..['error'] = '$e';
    } finally {
      sink?.closeSync();
      seekSink?.closeSync();
      decoder?.close();
      if (fd != null && fd >= 0) closeFd(fd);
      entry['openHandles'] = MediaCodecDecoder.openHandles;
      report.writeln(jsonEncode(entry));
    }
  }

  report.writeln('{"done": true}');
  await report.close();
  log?.call('S2_DONE $runDir');
}
