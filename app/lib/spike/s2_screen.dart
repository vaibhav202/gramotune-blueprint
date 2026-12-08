import 'package:engine/engine.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';

/// Spike S2 runner screen: decodes the pushed fixture folder and writes the
/// report. Started automatically when `S2_DIR` is set (unattended runs).
class S2Screen extends StatefulWidget {
  const S2Screen({required this.dir, super.key});

  final String dir;

  @override
  State<S2Screen> createState() => _S2ScreenState();
}

class _S2ScreenState extends State<S2Screen> {
  String _status = 'running…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await runS2(widget.dir, log: debugPrintSynchronously);
        if (mounted) setState(() => _status = 'done');
      } on Object catch (e) {
        debugPrintSynchronously('S2_ERROR $e');
        if (mounted) setState(() => _status = 'error: $e');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('S2 · NDK decoder matrix')),
      body: Center(child: Text(_status)),
    );
  }
}
