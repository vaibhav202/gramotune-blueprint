import 'dart:async';
import 'dart:math' as math;

import 'package:engine/engine.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

/// Spike S1 harness (docs/03-engine-spec.md §3, §6):
/// pump a sine through AAudio in an engine isolate while the UI is janked.
///
/// Unattended runs: pass
///   --dart-define=S1_SECONDS=600 --dart-define=S1_JANK=true
/// and the screen starts itself, logs a line per second to logcat under
/// the `S1_STATS` tag, and stops after the given time. Each run's summary is
/// printed as `S1_SUMMARY ...`.
class S1Screen extends StatefulWidget {
  const S1Screen({super.key});

  static const int autoSeconds = int.fromEnvironment(
    'S1_SECONDS',
    defaultValue: 0,
  );
  static const bool autoJank = bool.fromEnvironment(
    'S1_JANK',
    defaultValue: false,
  );
  static const int autoMode = int.fromEnvironment('S1_MODE', defaultValue: 0);
  static const bool autoProbe = bool.fromEnvironment(
    'S1_PROBE',
    defaultValue: false,
  );

  @override
  State<S1Screen> createState() => _S1ScreenState();
}

class _S1ScreenState extends State<S1Screen> {
  final PumpIsolate _pump = PumpIsolate();
  PumpSetup? _setup;
  PumpStats? _last;
  PumpStats? _atPause;
  PumpStats? _atFlush;
  PumpStats? _atSeek;
  bool _running = false;
  bool _jank = false;
  int _mode = 0;

  static const _modes = <String, int>{
    'power-saving': 0,
    'none': 1,
    'low-latency': 2,
  };
  static const _modeValues = <int>[
    11, // AAUDIO_PERFORMANCE_MODE_POWER_SAVING
    10, // AAUDIO_PERFORMANCE_MODE_NONE
    12, // AAUDIO_PERFORMANCE_MODE_LOW_LATENCY
  ];

  @override
  void initState() {
    super.initState();
    if (S1Screen.autoSeconds > 0) {
      _mode = S1Screen.autoMode;
      _jank = S1Screen.autoJank;
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoRun());
    }
  }

  Future<void> _autoRun() async {
    await _start();
    Timer(Duration(seconds: S1Screen.autoSeconds), () async {
      await _stop();
      debugPrintSynchronously(
        'S1_SUMMARY mode=${_modes.keys.elementAt(_mode)} '
        'jank=${S1Screen.autoJank} ${_summary()}',
      );
    });
  }

  String _summary() {
    final s = _last;
    if (s == null) return 'no stats';
    return 'elapsedMs=${s.elapsedMs} frames=${s.framesWritten} '
        'xruns=${s.xruns} partial=${s.partialWrites} errors=${s.writeErrors} '
        'tsFrame=${s.timestampFrame} eventLog=${s.eventLog}';
  }

  Future<void> _start() async {
    if (_running) return;
    setState(() => _running = true);
    debugPrintSynchronously(
      'S1_START state=${identityHashCode(this)} pump=${identityHashCode(_pump)}',
    );
    try {
      final setup = await _pump.start(
        PumpConfig(
          performanceMode: _modeValues[_mode],
          durationSeconds: S1Screen.autoSeconds,
          probe: S1Screen.autoProbe,
        ),
        onStats: (s) {
          if (!mounted) return;
          setState(() => _last = s);
          // Synchronous printing: not throttled like debugPrint, so a
          // 10-minute run keeps every sample in logcat.
          debugPrintSynchronously('S1_STATS ${s.toMap()}');
        },
      );
      if (mounted) setState(() => _setup = setup);
    } on Object catch (e) {
      if (mounted) {
        setState(() => _running = false);
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('open failed: $e')));
      }
      debugPrint('S1_ERROR $e');
    }
  }

  Future<void> _stop() async {
    await _pump.stop();
    if (mounted) setState(() => _running = false);
  }

  void _command(String name) {
    _pump.command(name);
    final s = _last;
    switch (name) {
      case 'pause':
        _atPause = s;
      case 'flush':
        _atFlush = s;
      case 'seek':
        _atSeek = s;
    }
  }

  @override
  void dispose() {
    unawaited(_pump.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _last;
    final setup = _setup;
    return Scaffold(
      appBar: AppBar(title: const Text('S1 · Dart pump under jank')),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _running ? null : _start,
                        child: const Text('Start pump'),
                      ),
                      FilledButton.tonal(
                        onPressed: _running ? _stop : null,
                        child: const Text('Stop'),
                      ),
                      FilterChip(
                        label: const Text('Jank'),
                        selected: _jank,
                        onSelected: (v) => setState(() => _jank = v),
                      ),
                      DropdownButton<int>(
                        value: _mode,
                        items: [
                          for (var i = 0; i < _modes.length; i++)
                            DropdownMenuItem(
                              value: i,
                              child: Text(_modes.keys.elementAt(i)),
                            ),
                        ],
                        onChanged: _running
                            ? null
                            : (v) => setState(() => _mode = v ?? 0),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _running ? () => _command('pause') : null,
                        child: const Text('Pause'),
                      ),
                      OutlinedButton(
                        onPressed: _running ? () => _command('flush') : null,
                        child: const Text('Flush'),
                      ),
                      OutlinedButton(
                        onPressed: _running ? () => _command('seek') : null,
                        child: const Text('Seek'),
                      ),
                      OutlinedButton(
                        onPressed: _running ? () => _command('start') : null,
                        child: const Text('Resume'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (setup != null)
                    Text(
                      'granted: ${setup.sampleRate} Hz · '
                      '${setup.channels} ch · fmt ${setup.format} · '
                      'capacity ${setup.bufferCapacityFrames} f · '
                      'buffer ${setup.bufferSizeFrames} f · '
                      'burst ${setup.framesPerBurst} f',
                    ),
                  const SizedBox(height: 8),
                  if (s != null)
                    Text(
                      'elapsed ${(s.elapsedMs / 1000).toStringAsFixed(0)} s · '
                      'frames ${s.framesWritten} · xruns ${s.xruns} · '
                      'state ${s.state} · partial ${s.partialWrites} · '
                      'errors ${s.writeErrors}\n'
                      'timestamp ${s.timestampFrame} f @ ${s.timestampNanos} ns · '
                      'framesAtEvent ${s.framesAtEvent} · ${s.event}',
                    ),
                  if (_atPause != null)
                    Text(
                      'at pause: ts=${_atPause!.timestampFrame} '
                      'written=${_atPause!.framesWritten}',
                    ),
                  if (_atFlush != null)
                    Text(
                      'at flush: ts=${_atFlush!.timestampFrame} '
                      'written=${_atFlush!.framesWritten}',
                    ),
                  if (_atSeek != null)
                    Text(
                      'at seek: ts=${_atSeek!.timestampFrame} '
                      'written=${_atSeek!.framesWritten}',
                    ),
                ],
              ),
            ),
          ),
          if (_jank) const Expanded(child: _JankBox()),
        ],
      ),
    );
  }
}

/// Induces UI jank: a rapidly scrolling long list with expensive builds plus
/// allocation churn. Runs only while mounted.
class _JankBox extends StatefulWidget {
  const _JankBox();

  @override
  State<_JankBox> createState() => _JankBoxState();
}

class _JankBoxState extends State<_JankBox>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ScrollController _scroll = ScrollController();
  final math.Random _random = math.Random(1);
  final List<String> _churn = [];
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      // Jump the list every frame: layout + build churn.
      _offset = (_offset + 37) % 4000;
      if (_scroll.hasClients) _scroll.jumpTo(_offset);
      // Allocation churn keeps the young generation busy.
      for (var i = 0; i < 200; i++) {
        _churn.add('jank-${_random.nextInt(1 << 30)}-pad-pad-pad-pad');
      }
      if (_churn.length > 20000) _churn.removeRange(0, 15000);
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: _scroll,
      itemExtent: 56,
      itemCount: 100000,
      itemBuilder: (context, i) {
        // Expensive per-item build: gradients and text shaping. Colors come
        // from the theme (the token rule forbids literals outside the skin).
        final scheme = Theme.of(context).colorScheme;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                scheme.primary.withValues(alpha: (i % 100) / 100),
                scheme.secondary.withValues(alpha: ((i * 7) % 100) / 100),
              ],
            ),
          ),
          child: Row(
            children: [
              for (var k = 0; k < 6; k++)
                Padding(
                  padding: const EdgeInsets.all(2),
                  child: Text(
                    'row $i col $k · ${i * k % 9973}',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
