import 'dart:typed_data';

/// Gapless trims for one item, in frames.
final class TrimInfo {
  const TrimInfo({this.leading = 0, this.trailing = 0});

  /// Frames to discard at the start (encoder delay not already removed).
  final int leading;

  /// Frames to discard at the end (encoder padding / tail hold-back).
  final int trailing;

  @override
  String toString() => 'TrimInfo(leading: $leading, trailing: $trailing)';
}

/// Derives per-item trims (docs/03-engine-spec.md §5).
///
/// Sources, in order:
/// 1. [metadataDelay] / [metadataPadding] from the extractor when it provides
///    them (`encoder-delay` / `encoder-padding`).
/// 2. Otherwise the container duration: trailing = decoded - leading - valid,
///    where valid = durationUs * rate / 1e6.
/// 3. [platformTrimsLeading] records that the decoder already drops the
///    encoder delay itself (measured in S2/S3 on the target device), so the
///    leading trim is zero then and the delay must not be subtracted twice.
TrimInfo planTrim({
  required int decodedFrames,
  required int durationUs,
  required int rate,
  int metadataDelay = 0,
  int metadataPadding = 0,
  bool platformTrimsLeading = true,
}) {
  if (decodedFrames <= 0 || rate <= 0) return const TrimInfo();
  final valid = durationUs > 0
      ? (durationUs * rate + 500000) ~/
            1000000 // round to nearest frame
      : decodedFrames;
  final leading = platformTrimsLeading ? 0 : metadataDelay;
  var trailing = decodedFrames - leading - valid;
  if (metadataPadding > 0 && !platformTrimsLeading) {
    // The container's padding is the more precise value when we trim both ends.
    trailing = metadataPadding;
  }
  if (trailing < 0) trailing = 0;
  if (trailing > decodedFrames - leading) {
    trailing = decodedFrames - leading;
  }
  return TrimInfo(leading: leading, trailing: trailing);
}

/// Holds back the last [frames] frames of a stream so a gapless join never
/// emits the encoder padding; [finish] discards them.
///
/// Allocation-free in the hot path: the ring and the output view are
/// preallocated at construction (AGENTS.md §6.2).
final class TailHoldBack {
  TailHoldBack({
    required this.frames,
    required this.channels,
    int maxChunkFrames = 4096,
  }) : assert(frames >= 0),
       _ring = Float32List((frames + 1) * channels),
       _out = Float32List(maxChunkFrames * channels);

  final int frames;
  final int channels;
  final Float32List _ring;
  final Float32List _out;
  int _start = 0; // oldest held frame
  int _count = 0; // frames currently held

  /// Pushes [input] (interleaved) and returns the frames that may be emitted
  /// now, as a view valid until the next call.
  Float32List push(Float32List input) {
    if (frames == 0) return input; // nothing to hold back
    final inFrames = input.length ~/ channels;
    final capacity = frames + 1;
    var o = 0;
    for (var f = 0; f < inFrames; f++) {
      if (_count == frames) {
        final slot = (_start % capacity) * channels;
        for (var c = 0; c < channels; c++) {
          _out[o++] = _ring[slot + c];
        }
        _start = (_start + 1) % capacity;
        _count--;
      }
      final slot = ((_start + _count) % capacity) * channels;
      for (var c = 0; c < channels; c++) {
        _ring[slot + c] = input[f * channels + c];
      }
      _count++;
    }
    return Float32List.view(_out.buffer, 0, o);
  }

  /// Discards the held frames at end of stream and returns how many.
  int finish() {
    final n = _count;
    _count = 0;
    _start = 0;
    return n;
  }
}
