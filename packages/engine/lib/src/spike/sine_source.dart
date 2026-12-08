import 'dart:typed_data';
import 'dart:math' as math;

/// Allocation-free stereo sine generator.
///
/// Preallocates its output buffer at construction; [fill] writes interleaved
/// frames without allocating (AGENTS.md §6.2). The phase is continuous across
/// calls so the output is sample-continuous.
final class SineSource {
  SineSource({
    required this.sampleRate,
    required this.channels,
    required this.framesPerChunk,
    this.frequency = 440,
    this.amplitude = 0.5,
  }) : _buffer = Float32List(framesPerChunk * channels) {
    _phaseStep = 2 * math.pi * frequency / sampleRate;
  }

  final int sampleRate;
  final int channels;
  final int framesPerChunk;
  final double frequency;
  final double amplitude;

  final Float32List _buffer;
  double _phase = 0;
  late final double _phaseStep;

  /// Fills the internal buffer and returns it (length framesPerChunk*channels).
  Float32List fill() {
    var p = _phase;
    final step = _phaseStep;
    final a = amplitude;
    final b = _buffer;
    final ch = channels;
    var i = 0;
    for (var f = 0; f < framesPerChunk; f++) {
      final v = a * math.sin(p);
      for (var c = 0; c < ch; c++) {
        b[i++] = v;
      }
      p += step;
      if (p > math.pi) p -= 2 * math.pi;
    }
    _phase = p;
    return b;
  }

  /// Converts the last [fill] output to interleaved 16-bit PCM in [out].
  void toInt16(Int16List out) {
    final b = _buffer;
    for (var i = 0; i < b.length; i++) {
      out[i] = (b[i] * 32767).round().clamp(-32768, 32767);
    }
  }
}
