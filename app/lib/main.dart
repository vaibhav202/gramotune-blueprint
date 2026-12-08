import 'package:audio_service/audio_service.dart';
import 'package:engine/engine.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import 'spike/s1_screen.dart';
import 'spike/s4_handler.dart';
import 'spike/s4_screen.dart';
import 'spike/spike_runner_screen.dart';

// Milestone reference for the missing pieces in this placeholder:
// M3.1 adds the skin, M3.2 the real screens, M3.3 routing and state.
// Strings move to ARB files when the first real screen lands (M3.2).

/// Spike S2/S3 output directories (dart-define, default empty = not running).
const String s2Dir = String.fromEnvironment('S2_DIR');
const String s3Dir = String.fromEnvironment('S3_DIR');

/// Spike S4: run the audio_service lifecycle harness.
const bool s4Mode = bool.fromEnvironment('S4');

Future<void> main() async {
  if (s4Mode) {
    final handler = await AudioService.init(
      builder: S4AudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.gramotune.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: false,
      ),
    );
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: S4Screen(handler: handler),
      ),
    );
    return;
  }
  if (s3Dir.isNotEmpty) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: SpikeRunnerScreen(
          title: 'S3 · Gapless boundaries',
          dir: s3Dir,
          runner: runS3,
        ),
      ),
    );
    return;
  }
  if (s2Dir.isNotEmpty) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: SpikeRunnerScreen(
          title: 'S2 · NDK decoder matrix',
          dir: s2Dir,
          runner: runS2,
        ),
      ),
    );
    return;
  }
  runApp(const GramotuneApp());
}

/// The composition root.
///
/// The only package allowed to import every other package (AGENTS.md §5).
class GramotuneApp extends StatelessWidget {
  /// Creates the app shell.
  const GramotuneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gramotune',
      debugShowCheckedModeBanner: false,
      home: S1Screen.autoSeconds > 0
          ? const S1Screen()
          : Scaffold(
              body: SafeArea(
                child: Column(
                  children: <Widget>[
                    const Expanded(
                      child: PlaceholderView(
                        title: 'Gramotune',
                        subtitle: 'M0.2 placeholder',
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Builder(
                        builder: (context) => TextButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const S1Screen(),
                            ),
                          ),
                          child: const Text('S1 spike · Dart pump under jank'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
