# S2 — NDK decoder matrix

Status: ✅ GO for the platform decoders; WAV needs a caveat (below)
Box: 3 sessions · Spec: docs/03-engine-spec.md §4, docs/08 §3 · Risk: R2

## Method

- `packages/engine/tool/ffigen_mediandk.dart` generates the bindings for
  `NdkMediaExtractor.h`, `NdkMediaCodec.h`, `NdkMediaFormat.h` and
  `NdkMediaError.h` into `packages/engine/lib/src/bindings/mediandk.dart`
  (regenerate with `tool/gen_bindings.sh`).
- `packages/engine/lib/src/mediandk/decoder.dart`: `MediaCodecDecoder` owns
  the extractor and codec (idempotent `close()`, handle counter), opens the
  first audio track from an fd (`AMediaExtractor_setDataSourceFd`, the same
  call the `content://` path uses), requests float PCM, handles
  `INFO_OUTPUT_FORMAT_CHANGED` and end of stream.
- Matrix runner (`runS2` in the engine, driven by `S2_DIR` in the app):
  decodes every fixture from `test_assets/`, dumps raw PCM, records the track
  and output formats, decode time, a seek test, and writes JSON lines.
- Host comparison: each dump is decoded again with ffmpeg at the
  NDK-reported rate and channels and compared sample by sample (RMS in dBFS,
  max absolute difference).
- Device: Nothing Phone (4a), Android 17 (API 37), arm64. The POCO M3 was not
  connected; the host emulator crashes (docs/dev-environment.md, section 4).

## Results (all fixtures from M0.5)

Decoded at offset 0 (the platform applies priming trimming itself):

| Fixture | mime | Output | Frames (NDK/ffmpeg) | RMS vs reference | Max diff |
|---|---|---|---|---|---|
| sine-16-44100.flac | audio/flac | float | 44100/44100 | exact | 0 |
| sine-24-96000.flac | audio/flac | float | 96000/96000 | exact | 0 |
| sine-aac.m4a | audio/mp4a-latm | 16-bit | 45056/44100 | −99.2 dB | 0.00014 |
| gapless-aac-a/b.m4a | audio/mp4a-latm | 16-bit | 22528/22050 | −97.6 dB | 0.00014 |
| sine-mp3-cbr.mp3 | audio/mpeg | 16-bit | 44100/44100 | −100.7 dB | 0.00003 |
| sine-mp3-vbr.mp3 | audio/mpeg | 16-bit | 44100/44100 | −100.8 dB | 0.00002 |
| sine-mp3-noxing.mp3 | audio/mpeg | 16-bit | 47232/46080 | **−24.4 dB** | 0.087 |
| sine-opus.ogg | audio/opus | 16-bit | 48648/48000 | −97.6 dB | 0.00005 |
| sine-vorbis.ogg | audio/vorbis | 16-bit | 44100/43972 | −95.1 dB | 0.00003 |
| sine-16-44100.wav | audio/raw | **float (claimed) / 16-bit data** | 44100/44100 | **−26 dB at offset 0** | 0.14 |

All valid compressed fixtures decode. The full per-file log is reproduced by
running the matrix runner; the entries also record `decodeMs` and
`realtimeFactor` (e.g. FLAC 96 kHz: 13–70 ms for a 1 s file).

## Findings

1. **24-bit FLAC keeps full depth** through the platform decoder: float
   output, bit-exact against ffmpeg. D-004 is **not** triggered.
2. **The platform trims encoder priming by itself** on this device: AAC,
   Opus, Vorbis and MP3 with a LAME tag all match at offset 0. This answers
   half of the S3 question; trailing padding still remains (AAC 45056 vs
   44100 frames), so end trims are still needed.
3. **MP3 without a Xing/LAME tag is untrimmed** (−24 dB at offset 0, one
   granule of extra data): the engine must fall back to a heuristic trim for
   such files (S3).
4. **24-bit WAV is truncated to 16-bit**: `_source-96000-24.wav` is real
   pcm_s24le (ffprobe: `bits_per_raw_sample=24`) but the extractor reports
   `pcm-encoding=2` and the decoder emits 16-bit data. The engine should parse
   WAV itself (trivial PCM container) instead of trusting MediaCodec for it.
5. **WAV output is offset by 1152 frames** relative to the file (exact match
   at shift 1152, RMS ≈ 1 s16 LSB). Recorded, not explained; another reason
   to treat WAV with our own reader.
6. Weird files behave sanely: a 0-byte file is rejected at setDataSource,
   a truncated MP3 decodes up to the cut and fails the seek, a wrong extension
   is sniffed correctly (decoded as MP3), unicode and empty tags decode fine.
7. Seeking works on every format except short FLAC files (0.5 s fixture,
   seek to the middle returns `AMEDIA_ERROR_END_OF_STREAM`) and the truncated
   MP3 (expected).

## Supported-format list for P-01

Supported through the NDK on the target device: FLAC (16-bit and 24-bit),
WAV (16-bit; 24-bit only with our own reader), MP3 (CBR, VBR; untagged files
need a trim heuristic), AAC in M4A, Opus, Vorbis. Not decoded by the platform:
APE, WavPack, DSD, AIFF (out of scope for v1.0; the `Decoder` interface allows
plugins later).

## Exit

**GO.** The platform decoders cover the v1.0 formats, 24-bit FLAC is not
truncated, and no bundled C decoder is needed (D-004 stays untriggered). Two
follow-ups belong to the engine design, not to a new ADR: WAV should be read
by our own parser (depth and alignment), and S3 owns the trim heuristics.
