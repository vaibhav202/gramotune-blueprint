/// NDK media constants that ffigen does not generate.
///
/// The anonymous enums of NdkMediaCodec.h / NdkMediaExtractor.h are documented
/// values, and the PCM encodings come from android.media.MediaFormat (the NDK
/// header only names the `pcm-encoding` key). Transcribed here once.
library;

// android.media.MediaFormat audio encodings.
const int pcmEncoding16Bit = 2;
const int pcmEncodingFloat = 4;

// AMediACodec buffer flags / info codes (NdkMediaCodec.h).
const int bufferFlagKeyFrame = 1;
const int bufferFlagCodecConfig = 2;
const int bufferFlagEndOfStream = 4;
const int infoOutputBuffersChanged = -3;
const int infoOutputFormatChanged = -2;
const int infoTryAgainLater = -1;

// AMediaExtractor sample flags (NdkMediaExtractor.h).
const int extractorSampleFlagSync = 1;

/// Name of a PCM encoding for diagnostics.
String pcmEncodingName(int encoding) => switch (encoding) {
  pcmEncoding16Bit => 'pcm-16',
  pcmEncodingFloat => 'pcm-float',
  3 => 'pcm-8',
  21 => 'pcm-24',
  22 => 'pcm-32',
  _ => 'pcm-$encoding',
};
