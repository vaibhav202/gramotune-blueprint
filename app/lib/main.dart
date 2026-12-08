import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import 'spike/s1_screen.dart';
import 'spike/s2_screen.dart';

// Milestone reference for the missing pieces in this placeholder:
// M3.1 adds the skin, M3.2 the real screens, M3.3 routing and state.
// Strings move to ARB files when the first real screen lands (M3.2).

/// Spike S2 output directory (dart-define, default empty = not running).
const String s2Dir = String.fromEnvironment('S2_DIR');

void main() {
  if (s2Dir.isNotEmpty) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: S2Screen(dir: s2Dir),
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
