import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../aaudio/constants.dart';
import '../aaudio/output.dart';
import 'sine_source.dart';

/// Configuration for the S1 pump spike.
final class PumpConfig {
  const PumpConfig({
    this.sampleRate = 48000,
    this.channels = 2,
    this.useFloat = true,
    this.bufferCapacityMs = 500,
    this.chunkMs = 100,
    this.performanceMode = aaudioPerformanceModePowerSaving,
    this.durationSeconds = 0,
    this.probe = false,
  });

  final int sampleRate;
  final int channels;
  final bool useFloat;
  final int bufferCapacityMs;
  final int chunkMs;
  final int performanceMode;

  /// Stops by itself after this many seconds (0 = until told to stop) and
  /// prints an `S1_SUMMARY` line. Runs unattended even if the UI thread janks.
  final int durationSeconds;

  /// Runs the timestamp probe: pause at 10 s, flush at 13 s, seek at 16 s,
  /// resume at 19 s, pause again at 22 s, resume at 25 s, recording the
  /// AAudio timestamp at each event. Runs inside the engine isolate, so it
  /// works unattended.
  final bool probe;

  int get framesPerChunk => sampleRate * chunkMs ~/ 1000;
  int get bufferCapacityFrames => sampleRate * bufferCapacityMs ~/ 1000;
}

/// What the stream actually granted (read back after open, 03 §6).
final class PumpSetup {
  const PumpSetup({
    required this.sampleRate,
    required this.channels,
    required this.format,
    required this.bufferCapacityFrames,
    required this.bufferSizeFrames,
    required this.framesPerBurst,
  });

  final int sampleRate;
  final int channels;
  final int format;
  final int bufferCapacityFrames;
  final int bufferSizeFrames;
  final int framesPerBurst;

  Map<String, Object> toMap() => {
    'sampleRate': sampleRate,
    'channels': channels,
    'format': format,
    'bufferCapacityFrames': bufferCapacityFrames,
    'bufferSizeFrames': bufferSizeFrames,
    'framesPerBurst': framesPerBurst,
  };

  static PumpSetup fromMap(Map<String, Object> m) => PumpSetup(
    sampleRate: m['sampleRate']! as int,
    channels: m['channels']! as int,
    format: m['format']! as int,
    bufferCapacityFrames: m['bufferCapacityFrames']! as int,
    bufferSizeFrames: m['bufferSizeFrames']! as int,
    framesPerBurst: m['framesPerBurst']! as int,
  );
}

/// One diagnostics sample from the pump.
final class PumpStats {
  const PumpStats({
    required this.elapsedMs,
    required this.framesWritten,
    required this.xruns,
    required this.state,
    required this.partialWrites,
    required this.writeErrors,
    required this.timestampFrame,
    required this.timestampNanos,
    required this.framesAtEvent,
    required this.event,
    this.eventLog = '',
  });

  final int elapsedMs;
  final int framesWritten;
  final int xruns;
  final int state;
  final int partialWrites;
  final int writeErrors;

  /// Last AAudio timestamp (frame position and monotonic time), or -1.
  final int timestampFrame;
  final int timestampNanos;

  /// Frames written when the last pause/flush/seek/start event happened.
  final int framesAtEvent;

  /// Last lifecycle event: start, pause, flush, seek, disconnected, final.
  final String event;

  /// Timestamp snapshots taken at each probe event (`event:w=..,ts=..`), ';'
  /// separated. Empty unless the probe ran.
  final String eventLog;

  Map<String, Object> toMap() => {
    'elapsedMs': elapsedMs,
    'framesWritten': framesWritten,
    'xruns': xruns,
    'state': state,
    'partialWrites': partialWrites,
    'writeErrors': writeErrors,
    'timestampFrame': timestampFrame,
    'timestampNanos': timestampNanos,
    'framesAtEvent': framesAtEvent,
    'event': event,
    'eventLog': eventLog,
  };

  static PumpStats fromMap(Map<String, Object> m) => PumpStats(
    elapsedMs: m['elapsedMs']! as int,
    framesWritten: m['framesWritten']! as int,
    xruns: m['xruns']! as int,
    state: m['state']! as int,
    partialWrites: m['partialWrites']! as int,
    writeErrors: m['writeErrors']! as int,
    timestampFrame: m['timestampFrame']! as int,
    timestampNanos: m['timestampNanos']! as int,
    framesAtEvent: m['framesAtEvent']! as int,
    event: m['event']! as String,
    eventLog: m['eventLog']! as String,
  );
}

/// Runs the pump in an engine isolate and reports diagnostics.
///
/// This is spike S1 (docs/03-engine-spec.md §3, §6): it measures whether the
/// Dart pump stays glitch-free under UI jank and how the AAudio timestamp
/// behaves across pause, flush and seek.
final class PumpIsolate {
  /// The running pump, if any: a second [start] stops the first, so a
  /// duplicated UI state can never open two streams.
  static PumpIsolate? _active;

  Isolate? _isolate;
  ReceivePort? _events;
  SendPort? _commands;
  final _stats = <PumpStats>[];

  List<PumpStats> get stats => List.unmodifiable(_stats);
  PumpStats? get last => _stats.isEmpty ? null : _stats.last;

  /// Starts the pump isolate; completes with the granted stream setup.
  Future<PumpSetup> start(
    PumpConfig config, {
    void Function(PumpStats)? onStats,
  }) async {
    final previous = _active;
    if (previous != null && previous != this) await previous.stop();
    _active = this;
    final ready = ReceivePort();
    _events = ReceivePort();
    _events!.listen((msg) {
      if (msg is SendPort) {
        _commands = msg;
      } else if (msg is Map<String, Object>) {
        final s = PumpStats.fromMap(msg);
        _stats.add(s);
        onStats?.call(s);
      }
    });
    _isolate = await Isolate.spawn(_pumpMain, [
      config,
      ready.sendPort,
      _events!.sendPort,
    ], debugName: 'engine-pump');
    final setup = PumpSetup.fromMap(await ready.first as Map<String, Object>);
    ready.close();
    return setup;
  }

  /// Sends a command: start | pause | flush | seek | stop.
  void command(String name) => _commands?.send(name);

  /// Stops the isolate and waits for it to exit.
  Future<void> stop() async {
    _commands?.send('stop');
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _events?.close();
    _events = null;
    if (_active == this) _active = null;
  }
}

/// The isolate entry point: open, pump, report, release.
Future<void> _pumpMain(List<Object> args) async {
  final config = args[0] as PumpConfig;
  final ready = args[1] as SendPort;
  final events = args[2] as SendPort;
  final commands = ReceivePort();
  events.send(commands.sendPort);

  final out = AAudioOutput.open(
    sampleRate: config.sampleRate,
    channelCount: config.channels,
    format: config.useFloat ? aaudioFormatPcmFloat : aaudioFormatPcmI16,
    bufferCapacityFrames: config.bufferCapacityFrames,
    performanceMode: config.performanceMode,
  );
  final setup = PumpSetup(
    sampleRate: out.sampleRate,
    channels: out.channelCount,
    format: out.format,
    bufferCapacityFrames: out.bufferCapacityFrames,
    bufferSizeFrames: out.bufferSizeFrames,
    framesPerBurst: out.framesPerBurst,
  );
  ready.send(setup.toMap());

  final framesPerChunk = config.framesPerChunk;
  final sampleCount = framesPerChunk * out.channelCount;
  final sine = SineSource(
    sampleRate: out.sampleRate,
    channels: out.channelCount,
    framesPerChunk: framesPerChunk,
  );

  // Preallocated write buffer (AGENTS §6.2): no allocation in the hot loop.
  final native = calloc<Uint8>(
    sampleCount * (out.format == aaudioFormatPcmFloat ? 4 : 2),
  );
  final floatView = native.cast<Float>().asTypedList(sampleCount);
  final int16View = native.cast<Int16>().asTypedList(sampleCount);
  final writePtr = native.cast<Void>();

  var running = true;
  var playing = true;
  var framesWritten = 0;
  var partialWrites = 0;
  var writeErrors = 0;
  var framesAtEvent = 0;
  var event = 'start';
  var eventLog = '';
  var probeStage = 0;
  final stopwatch = Stopwatch()..start();
  var lastReport = 0;

  void recordEvent(String name) {
    final ts = out.getTimestamp();
    event = name;
    framesAtEvent = framesWritten;
    eventLog = '$eventLog$name:w=$framesWritten,ts=${ts?.$1 ?? -1};';
  }

  commands.listen((cmd) {
    switch (cmd) {
      case 'stop':
        running = false;
      case 'pause':
        out.requestPause();
        playing = false;
        recordEvent('pause');
      case 'flush':
        out.requestFlush();
        playing = false;
        recordEvent('flush');
      case 'seek':
        out.requestFlush();
        playing = false;
        recordEvent('seek');
      case 'start':
        out.start();
        playing = true;
        recordEvent('start');
    }
  });

  out.start();

  // Probe stages driven by the engine isolate itself (docs/03 §6 timestamp
  // question): pause 10 s, flush 13 s, seek 16 s, resume 19 s, pause 22 s,
  // resume 25 s.
  const probeAt = <int>[10000, 13000, 16000, 19000, 22000, 25000];
  const probeNames = <String>[
    'pause',
    'flush',
    'seek',
    'start',
    'pause',
    'start',
  ];

  while (running) {
    if (playing) {
      final f = sine.fill();
      if (out.format == aaudioFormatPcmFloat) {
        floatView.setAll(0, f);
      } else {
        for (var i = 0; i < f.length; i++) {
          int16View[i] = (f[i] * 32767).round().clamp(-32768, 32767);
        }
      }
      var sent = 0;
      while (sent < framesPerChunk) {
        final n = out.write(writePtr, framesPerChunk - sent, 20 * 1000 * 1000);
        if (n < 0) {
          writeErrors++;
          if (n == aaudioErrorDisconnected) {
            event = 'disconnected';
            running = false;
          }
          break;
        }
        if (n == 0) {
          writeErrors++;
          break;
        }
        if (n < framesPerChunk - sent) partialWrites++;
        sent += n;
      }
      framesWritten += sent;
    }
    await Future<void>.delayed(Duration.zero);

    final elapsed = stopwatch.elapsedMilliseconds;

    if (config.probe &&
        probeStage < probeAt.length &&
        elapsed >= probeAt[probeStage]) {
      final name = probeNames[probeStage];
      switch (name) {
        case 'pause':
          out.requestPause();
          playing = false;
        case 'flush':
          out.requestFlush();
        case 'seek':
          out.requestFlush();
        case 'start':
          out.start();
          playing = true;
      }
      recordEvent(name);
      probeStage++;
    }

    if (config.durationSeconds > 0 &&
        elapsed >= config.durationSeconds * 1000) {
      running = false;
    }

    if (elapsed - lastReport >= 1000) {
      lastReport = elapsed;
      events.send(
        _sample(
          out,
          elapsed,
          framesWritten,
          partialWrites,
          writeErrors,
          framesAtEvent,
          event,
          eventLog,
        ),
      );
    }
  }

  events.send(
    _sample(
      out,
      stopwatch.elapsedMilliseconds,
      framesWritten,
      partialWrites,
      writeErrors,
      framesAtEvent,
      'final:$event',
      eventLog,
    ),
  );
  out.close();
  calloc.free(native);
  commands.close();
  Isolate.exit();
}

Map<String, Object> _sample(
  AAudioOutput out,
  int elapsedMs,
  int framesWritten,
  int partialWrites,
  int writeErrors,
  int framesAtEvent,
  String event,
  String eventLog,
) {
  final ts = out.getTimestamp();
  return {
    'elapsedMs': elapsedMs,
    'framesWritten': framesWritten,
    'xruns': out.xRunCount,
    'state': out.state,
    'partialWrites': partialWrites,
    'writeErrors': writeErrors,
    'timestampFrame': ts?.$1 ?? -1,
    'timestampNanos': ts?.$2 ?? -1,
    'framesAtEvent': framesAtEvent,
    'event': event,
    'eventLog': eventLog,
  };
}
