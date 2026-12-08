/// AAudio constants from AAudio.h.
///
/// ffigen cannot parse the header's cast-style macros
/// (`#define AAUDIO_OK ((aaudio_result_t)0)`), so the values used by the engine
/// are transcribed here. They are plain C enum values and never change.
/// Source: NDK AAudio.h, enum blocks at the top of the file.
library;

// aaudio_result_t
const int aaudioOk = 0;
const int aaudioErrorBase = -900;
const int aaudioErrorDisconnected = -899;
const int aaudioErrorIllegalArgument = -898;
const int aaudioErrorInternal = -896;
const int aaudioErrorInvalidState = -895;
const int aaudioErrorInvalidHandle = -892;
const int aaudioErrorUnimplemented = -890;
const int aaudioErrorUnavailable = -889;
const int aaudioErrorNoMemory = -887;
const int aaudioErrorNull = -886;
const int aaudioErrorTimeout = -885;
const int aaudioErrorWouldBlock = -884;
const int aaudioErrorInvalidFormat = -883;
const int aaudioErrorOutOfRange = -882;
const int aaudioErrorNoService = -881;
const int aaudioErrorInvalidRate = -880;

// aaudio_direction_t
const int aaudioDirectionOutput = 0;

// aaudio_format_t
const int aaudioFormatPcmI16 = 1;
const int aaudioFormatPcmFloat = 2;

// aaudio_stream_state_t
const int aaudioStreamStateUninitialized = 0;
const int aaudioStreamStateUnknown = 1;
const int aaudioStreamStateOpen = 2;
const int aaudioStreamStateStarting = 3;
const int aaudioStreamStateStarted = 4;
const int aaudioStreamStatePausing = 5;
const int aaudioStreamStatePaused = 6;
const int aaudioStreamStateFlushing = 7;
const int aaudioStreamStateFlushed = 8;
const int aaudioStreamStateStopping = 9;
const int aaudioStreamStateStopped = 10;
const int aaudioStreamStateClosing = 11;
const int aaudioStreamStateClosed = 12;
const int aaudioStreamStateDisconnected = 13;

// aaudio_sharing_mode_t
const int aaudioSharingModeExclusive = 0;
const int aaudioSharingModeShared = 1;

// aaudio_performance_mode_t
const int aaudioPerformanceModeNone = 10;
const int aaudioPerformanceModePowerSaving = 11;
const int aaudioPerformanceModeLowLatency = 12;

// aaudio_usage_t / aaudio_content_type_t
const int aaudioUsageMedia = 1;
const int aaudioContentTypeMusic = 2;

/// Human-readable name for an AAudio result (diagnostics only).
String aaudioResultName(int result) => switch (result) {
  aaudioOk => 'OK',
  aaudioErrorDisconnected => 'DISCONNECTED',
  aaudioErrorIllegalArgument => 'ILLEGAL_ARGUMENT',
  aaudioErrorInternal => 'INTERNAL',
  aaudioErrorInvalidState => 'INVALID_STATE',
  aaudioErrorInvalidHandle => 'INVALID_HANDLE',
  aaudioErrorUnimplemented => 'UNIMPLEMENTED',
  aaudioErrorUnavailable => 'UNAVAILABLE',
  aaudioErrorNoMemory => 'NO_MEMORY',
  aaudioErrorNull => 'NULL',
  aaudioErrorTimeout => 'TIMEOUT',
  aaudioErrorWouldBlock => 'WOULD_BLOCK',
  aaudioErrorInvalidFormat => 'INVALID_FORMAT',
  aaudioErrorOutOfRange => 'OUT_OF_RANGE',
  aaudioErrorNoService => 'NO_SERVICE',
  aaudioErrorInvalidRate => 'INVALID_RATE',
  _ => 'error $result',
};
