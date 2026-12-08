import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../bindings/aaudio.dart';
import 'constants.dart';

/// Owns one AAudio output stream and its builder.
///
/// Every native handle has an owner and an idempotent [close] (AGENTS.md §6.6).
/// Blocking calls are never leaf calls; they stay plain FFI calls (AGENTS §6.3).
final class AAudioOutput {
  AAudioOutput._(this._lib, this._stream);

  final AAudioLib _lib;
  Pointer<AAudioStreamStruct>? _stream;

  /// Live instances, for leak checks in tests and diagnostics.
  static int openHandles = 0;

  int sampleRate = 0;
  int channelCount = 0;
  int format = 0;
  int bufferCapacityFrames = 0;
  int bufferSizeFrames = 0;
  int framesPerBurst = 0;

  /// Opens a shared output stream.
  ///
  /// [bufferCapacityFrames] is a request: always read the granted values back
  /// from the getters (docs/03-engine-spec.md §6).
  static AAudioOutput open({
    required int sampleRate,
    required int channelCount,
    required int format,
    required int bufferCapacityFrames,
    int performanceMode = aaudioPerformanceModePowerSaving,
  }) {
    final lib = AAudioLib(DynamicLibrary.open('libaaudio.so'));
    final builderOut = calloc<Pointer<AAudioStreamBuilderStruct>>();
    try {
      _check(lib.AAudio_createStreamBuilder(builderOut), 'createStreamBuilder');
      final builder = builderOut.value;
      lib
        ..AAudioStreamBuilder_setDirection(builder, aaudioDirectionOutput)
        ..AAudioStreamBuilder_setSampleRate(builder, sampleRate)
        ..AAudioStreamBuilder_setChannelCount(builder, channelCount)
        ..AAudioStreamBuilder_setFormat(builder, format)
        ..AAudioStreamBuilder_setPerformanceMode(builder, performanceMode)
        ..AAudioStreamBuilder_setUsage(builder, aaudioUsageMedia)
        ..AAudioStreamBuilder_setContentType(builder, aaudioContentTypeMusic)
        ..AAudioStreamBuilder_setBufferCapacityInFrames(
          builder,
          bufferCapacityFrames,
        );

      final streamOut = calloc<Pointer<AAudioStreamStruct>>();
      try {
        _check(
          lib.AAudioStreamBuilder_openStream(builder, streamOut),
          'openStream',
        );
        final output = AAudioOutput._(lib, streamOut.value);
        output
          ..sampleRate = lib.AAudioStream_getSampleRate(output._stream!)
          ..channelCount = lib.AAudioStream_getChannelCount(output._stream!)
          ..format = lib.AAudioStream_getFormat(output._stream!)
          ..bufferCapacityFrames = lib.AAudioStream_getBufferCapacityInFrames(
            output._stream!,
          )
          ..bufferSizeFrames = lib.AAudioStream_getBufferSizeInFrames(
            output._stream!,
          )
          ..framesPerBurst = lib.AAudioStream_getFramesPerBurst(
            output._stream!,
          );
        openHandles++;
        return output;
      } finally {
        calloc.free(streamOut);
        lib.AAudioStreamBuilder_delete(builder);
      }
    } finally {
      calloc.free(builderOut);
    }
  }

  Pointer<AAudioStreamStruct> get _s => _stream!;

  /// Blocking write of interleaved frames; returns frames written or a
  /// negative AAudio error. [timeoutNanoseconds] bounds the wait.
  int write(Pointer<Void> buffer, int numFrames, int timeoutNanoseconds) =>
      _lib.AAudioStream_write(_s, buffer, numFrames, timeoutNanoseconds);

  int requestPause() => _lib.AAudioStream_requestPause(_s);

  int requestFlush() => _lib.AAudioStream_requestFlush(_s);

  int start() => _lib.AAudioStream_requestStart(_s);

  int get state => _lib.AAudioStream_getState(_s);

  int get xRunCount => _lib.AAudioStream_getXRunCount(_s);

  int get framesWritten => _lib.AAudioStream_getFramesWritten(_s);

  /// Waits for a state change from [inputState]; returns the new state or a
  /// negative error (aaudioErrorTimeout on timeout).
  int waitForStateChange(int inputState, int timeoutNanoseconds) {
    final next = calloc<Int32>();
    try {
      final r = _lib.AAudioStream_waitForStateChange(
        _s,
        inputState,
        next,
        timeoutNanoseconds,
      );
      if (r != aaudioOk) return r;
      return next.value;
    } finally {
      calloc.free(next);
    }
  }

  /// Reads the presentation timestamp. Returns (framePosition, timeNanos) or
  /// null when AAudio has no timestamp yet.
  (int, int)? getTimestamp({int clockId = 1 /* CLOCK_MONOTONIC */}) {
    final frames = calloc<Int64>();
    final nanos = calloc<Int64>();
    try {
      final r = _lib.AAudioStream_getTimestamp(_s, clockId, frames, nanos);
      if (r != aaudioOk) return null;
      return (frames.value, nanos.value);
    } finally {
      calloc.free(frames);
      calloc.free(nanos);
    }
  }

  /// Idempotent: closes the stream exactly once.
  void close() {
    final stream = _stream;
    if (stream == null) return;
    _stream = null;
    _lib.AAudioStream_close(stream);
    openHandles--;
  }

  static void _check(int result, String what) {
    if (result != aaudioOk) {
      throw AaudioException(what, result);
    }
  }
}

/// An AAudio call returned a negative result.
final class AaudioException implements Exception {
  AaudioException(this.what, this.result);

  final String what;
  final int result;

  @override
  String toString() =>
      'AAudio $what failed: ${aaudioResultName(result)} ($result)';
}
