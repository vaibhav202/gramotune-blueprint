/// The audio engine.
///
/// Decodes with the NDK media APIs, runs DSP, and pumps PCM into AAudio from a
/// dedicated engine isolate. Only this package may call AAudio or MediaCodec
/// (AGENTS.md §6).
///
/// Public API (also listed in `README.md`): the concrete `EngineHost` and the
/// AAudio `OutputBackend` are added in M1 (docs/03-engine-spec.md).
library;

export 'src/aaudio/output.dart' show AAudioOutput, AaudioException;
export 'src/mediandk/decoder.dart' show MediaCodecDecoder, MediaNdkException;
export 'src/spike/pump_isolate.dart'
    show PumpConfig, PumpIsolate, PumpSetup, PumpStats;
export 'src/spike/s2_runner.dart' show runS2;
export 'src/timeline/multi_click.dart' show Gesture, MultiClickDetector;
export 'src/spike/s3_runner.dart' show runS3;
export 'src/spike/sine_source.dart' show SineSource;
