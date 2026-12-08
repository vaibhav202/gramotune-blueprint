import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';

import '../bindings/mediandk.dart';
import 'constants.dart';

/// One NDK media decoder: extractor + codec for the first audio track.
///
/// Owner of every native handle (AGENTS.md §6.6): [close] is idempotent and
/// [openHandles] returns to zero. Only `engine` calls MediaCodec (AGENTS §6.1).
final class MediaCodecDecoder {
  MediaCodecDecoder._(this._lib, this._extractor, this._codec, this._info);

  final MediaNdkLib _lib;
  Pointer<AMediaExtractor>? _extractor;
  Pointer<AMediaCodec>? _codec;
  final Pointer<AMediaCodecBufferInfo> _info;

  static int openHandles = 0;

  String mime = '';
  int trackSampleRate = 0;
  int trackChannels = 0;
  int trackPcmEncoding = 0;
  int durationUs = 0;

  /// The extractor track format as text (AMediaFormat_toString), for the
  /// delay/padding probe.
  String trackFormatString = '';

  /// Encoder delay/padding in frames when the extractor exposes them
  /// (`encoder-delay` / `encoder-padding`), otherwise null.
  int? encoderDelay;
  int? encoderPadding;

  /// Output format, updated on INFO_OUTPUT_FORMAT_CHANGED.
  int outputSampleRate = 0;
  int outputChannels = 0;
  int outputPcmEncoding = 0;

  bool _inputDone = false;
  bool _eosQueued = false;
  bool _eosSeen = false;
  bool _closed = false;

  /// Opens [path] (or an fd with [offset]/[length]) and configures a decoder
  /// for the first audio track, requesting float PCM where the codec offers it.
  static MediaCodecDecoder open({
    String? path,
    int? fd,
    int offset = 0,
    int length = 0,
    bool requestFloat = true,
  }) {
    final lib = MediaNdkLib(DynamicLibrary.open('libmediandk.so'));
    final extractor = lib.AMediaExtractor_new();
    if (extractor == nullptr) {
      throw StateError('AMediaExtractor_new failed');
    }
    try {
      if (path != null) {
        final cPath = path.toNativeUtf8();
        try {
          _check(
            lib.AMediaExtractor_setDataSource(extractor, cPath.cast()),
            'setDataSource',
          );
        } finally {
          malloc.free(cPath);
        }
      } else if (fd != null) {
        _check(
          lib.AMediaExtractor_setDataSourceFd(extractor, fd, offset, length),
          'setDataSourceFd',
        );
      } else {
        throw ArgumentError('path or fd required');
      }

      // First audio track.
      var track = -1;
      for (var i = 0; i < lib.AMediaExtractor_getTrackCount(extractor); i++) {
        final format = lib.AMediaExtractor_getTrackFormat(extractor, i);
        final mimePtr = calloc<Pointer<Char>>();
        try {
          if (lib.AMediaFormat_getString(
            format,
            lib.AMEDIAFORMAT_KEY_MIME,
            mimePtr,
          )) {
            final m = mimePtr.value.cast<Utf8>().toDartString();
            if (m.startsWith('audio/')) {
              track = i;
              break;
            }
          }
        } finally {
          calloc.free(mimePtr);
          lib.AMediaFormat_delete(format);
        }
      }
      if (track < 0) throw StateError('no audio track in ${path ?? 'fd $fd'}');
      _check(lib.AMediaExtractor_selectTrack(extractor, track), 'selectTrack');

      final format = lib.AMediaExtractor_getTrackFormat(extractor, track);
      Pointer<AMediaCodec>? codec;
      try {
        final mime =
            _formatString(lib, format, lib.AMEDIAFORMAT_KEY_MIME) ?? '';
        if (requestFloat) {
          // Ask for float PCM; read back what the codec really produces.
          lib.AMediaFormat_setInt32(
            format,
            lib.AMEDIAFORMAT_KEY_PCM_ENCODING,
            pcmEncodingFloat,
          );
        }
        final cMime = mime.toNativeUtf8();
        try {
          codec = lib.AMediaCodec_createDecoderByType(cMime.cast());
        } finally {
          malloc.free(cMime);
        }
        if (codec == nullptr) throw StateError('no decoder for $mime');
        _check(
          lib.AMediaCodec_configure(codec, format, nullptr, nullptr, 0),
          'configure',
        );
        _check(lib.AMediaCodec_start(codec), 'start');
      } catch (_) {
        if (codec != null) lib.AMediaCodec_delete(codec);
        rethrow;
      } finally {
        lib.AMediaFormat_delete(format);
      }

      final decoder = MediaCodecDecoder._(
        lib,
        extractor,
        codec,
        calloc<AMediaCodecBufferInfo>(),
      );
      openHandles++;
      // Track format fields (the output format may differ; updated later).
      final trackFormat = lib.AMediaExtractor_getTrackFormat(extractor, track);
      try {
        decoder.mime =
            _formatString(lib, trackFormat, lib.AMEDIAFORMAT_KEY_MIME) ?? '';
        decoder.trackSampleRate =
            _formatInt32(lib, trackFormat, lib.AMEDIAFORMAT_KEY_SAMPLE_RATE) ??
            0;
        decoder.trackChannels =
            _formatInt32(
              lib,
              trackFormat,
              lib.AMEDIAFORMAT_KEY_CHANNEL_COUNT,
            ) ??
            0;
        decoder.trackPcmEncoding =
            _formatInt32(lib, trackFormat, lib.AMEDIAFORMAT_KEY_PCM_ENCODING) ??
            0;
        decoder.durationUs =
            _formatInt64(lib, trackFormat, lib.AMEDIAFORMAT_KEY_DURATION) ?? 0;
        decoder.trackFormatString = lib.AMediaFormat_toString(trackFormat)
            .cast<Utf8>()
            .toDartString();
        decoder.encoderDelay = _formatInt32(
          lib,
          trackFormat,
          lib.AMEDIAFORMAT_KEY_ENCODER_DELAY,
        );
        decoder.encoderPadding = _formatInt32(
          lib,
          trackFormat,
          lib.AMEDIAFORMAT_KEY_ENCODER_PADDING,
        );
      } finally {
        lib.AMediaFormat_delete(trackFormat);
      }
      decoder.outputSampleRate = decoder.trackSampleRate;
      decoder.outputChannels = decoder.trackChannels;
      decoder.outputPcmEncoding = decoder.trackPcmEncoding;
      return decoder;
    } catch (_) {
      lib.AMediaExtractor_delete(extractor);
      rethrow;
    }
  }

  Pointer<AMediaCodec> get _c => _codec!;
  Pointer<AMediaExtractor> get _e => _extractor!;

  /// Bytes per output frame (sample) for the current output encoding.
  int get bytesPerSample => switch (outputPcmEncoding) {
    pcmEncodingFloat => 4,
    pcmEncoding16Bit => 2,
    21 => 3,
    22 => 4,
    _ => 2,
  };

  /// Feeds as much input as the codec accepts. Returns false at end of input.
  bool _feedInput() {
    if (_inputDone) return false;
    while (true) {
      final idx = _lib.AMediaCodec_dequeueInputBuffer(_c, 0);
      if (idx < 0) return true; // no input buffer right now
      final sizePtr = calloc<Size>();
      try {
        final buf = _lib.AMediaCodec_getInputBuffer(_c, idx, sizePtr);
        final capacity = sizePtr.value;
        final n = _lib.AMediaExtractor_readSampleData(_e, buf, capacity);
        if (n < 0) {
          _inputDone = true;
          _lib.AMediaCodec_queueInputBuffer(
            _c,
            idx,
            0,
            0,
            0,
            bufferFlagEndOfStream,
          );
          _eosQueued = true;
          return false;
        }
        final pts = _lib.AMediaExtractor_getSampleTime(_e);
        _lib.AMediaCodec_queueInputBuffer(_c, idx, 0, n, pts, 0);
        _lib.AMediaExtractor_advance(_e);
      } finally {
        calloc.free(sizePtr);
      }
    }
  }

  Pointer<Size>? _outSize;
  Pointer<Size> get _size => _outSize ??= calloc<Size>();

  /// Decodes into [out] (capacity [maxBytes]). Returns bytes written (>0),
  /// 0 at end of stream, -1 on error, -2 when the caller should retry.
  int readInto(Pointer<Uint8> out, int maxBytes) {
    if (_eosSeen) return 0;
    var attempts = 0;
    while (attempts++ < 200) {
      _feedInput();
      final idx = _lib.AMediaCodec_dequeueOutputBuffer(_c, _info, 10000);
      if (idx >= 0) {
        final info = _info.ref;
        final buf = _lib.AMediaCodec_getOutputBuffer(_c, idx, _size);
        final size = _size.value;
        final offset = math.min(info.offset, size);
        final n = math.min(info.size, maxBytes);
        if (n > 0 && buf != nullptr) {
          out
              .asTypedList(n)
              .setAll(0, buf.asTypedList(size).sublist(offset, offset + n));
        }
        final flags = info.flags;
        _lib.AMediaCodec_releaseOutputBuffer(_c, idx, false);
        if ((flags & bufferFlagEndOfStream) != 0) _eosSeen = true;
        if (n > 0) return n;
        if (_eosSeen) return 0;
        continue;
      }
      if (idx == infoOutputFormatChanged) {
        final format = _lib.AMediaCodec_getOutputFormat(_c);
        try {
          outputSampleRate =
              _formatInt32(_lib, format, _lib.AMEDIAFORMAT_KEY_SAMPLE_RATE) ??
              outputSampleRate;
          outputChannels =
              _formatInt32(_lib, format, _lib.AMEDIAFORMAT_KEY_CHANNEL_COUNT) ??
              outputChannels;
          outputPcmEncoding =
              _formatInt32(_lib, format, _lib.AMEDIAFORMAT_KEY_PCM_ENCODING) ??
              outputPcmEncoding;
        } finally {
          _lib.AMediaFormat_delete(format);
        }
        continue;
      }
      if (idx == infoOutputBuffersChanged) {
        // Deprecated informational event; buffers are fetched by index.
        continue;
      }
      if (idx == infoTryAgainLater) {
        if (_eosQueued && _eosSeen) return 0;
        return -2;
      }
      // Any other negative code is a real error: pass it through untouched.
      return idx;
    }
    return -2;
  }

  /// Seeks to [us] and flushes the codec.
  void seekTo(int us) {
    _check(
      _lib.AMediaExtractor_seekTo(
        _e,
        us,
        SeekMode.AMEDIAEXTRACTOR_SEEK_PREVIOUS_SYNC,
      ),
      'seekTo',
    );
    _check(_lib.AMediaCodec_flush(_c), 'flush');
    _inputDone = false;
    _eosQueued = false;
    _eosSeen = false;
  }

  /// Idempotent: releases the codec, extractor and scratch memory once.
  void close() {
    if (_closed) return;
    _closed = true;
    final codec = _codec;
    if (codec != null) {
      _codec = null;
      _lib.AMediaCodec_stop(codec);
      _lib.AMediaCodec_delete(codec);
      openHandles--;
    }
    final extractor = _extractor;
    if (extractor != null) {
      _extractor = null;
      _lib.AMediaExtractor_delete(extractor);
    }
    final size = _outSize;
    if (size != null) {
      _outSize = null;
      calloc.free(size);
    }
    calloc.free(_info);
  }

  static void _check(media_status_t status, String what) {
    if (status != media_status_t.AMEDIA_OK) {
      throw MediaNdkException(what, status);
    }
  }

  static String? _formatString(
    MediaNdkLib lib,
    Pointer<AMediaFormat> format,
    Pointer<Char> key,
  ) {
    final out = calloc<Pointer<Char>>();
    try {
      if (!lib.AMediaFormat_getString(format, key, out)) return null;
      return out.value.cast<Utf8>().toDartString();
    } finally {
      calloc.free(out);
    }
  }

  static int? _formatInt32(
    MediaNdkLib lib,
    Pointer<AMediaFormat> format,
    Pointer<Char> key,
  ) {
    final out = calloc<Int32>();
    try {
      return lib.AMediaFormat_getInt32(format, key, out) ? out.value : null;
    } finally {
      calloc.free(out);
    }
  }

  static int? _formatInt64(
    MediaNdkLib lib,
    Pointer<AMediaFormat> format,
    Pointer<Char> key,
  ) {
    final out = calloc<Int64>();
    try {
      return lib.AMediaFormat_getInt64(format, key, out) ? out.value : null;
    } finally {
      calloc.free(out);
    }
  }
}

/// An NDK media call returned an error status.
final class MediaNdkException implements Exception {
  MediaNdkException(this.what, this.status);

  final String what;
  final media_status_t status;

  @override
  String toString() => 'MediaNDK $what failed: ${status.name}';
}

/// True when the file starts like a supported container (cheap pre-check;
/// the extractor is the authority).
bool looksLikeAudioFile(File file) {
  final raf = file.openSync();
  try {
    if (raf.lengthSync() == 0) return false;
    final head = raf.readSync(16);
    final text = String.fromCharCodes(head.where((b) => b >= 32 && b < 127));
    return text.contains('RIFF') ||
        text.contains('fLaC') ||
        text.contains('OggS') ||
        text.contains('ID3') ||
        text.contains('ftyp') ||
        head[0] == 0xFF; // MPEG frame sync
  } finally {
    raf.closeSync();
  }
}
