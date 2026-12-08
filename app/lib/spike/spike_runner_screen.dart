import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/material.dart';

/// Generic spike runner screen: runs a matrix/measurement function once and
/// shows its status. Started automatically from `main` when the spike's
/// directory dart-define is set (unattended runs).
class SpikeRunnerScreen extends StatefulWidget {
  const SpikeRunnerScreen({
    required this.title,
    required this.dir,
    required this.runner,
    super.key,
  });

  final String title;
  final String dir;
  final Future<void> Function(String dir, {void Function(String)? log}) runner;

  @override
  State<SpikeRunnerScreen> createState() => _SpikeRunnerScreenState();
}

class _SpikeRunnerScreenState extends State<SpikeRunnerScreen> {
  String _status = 'running…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await widget.runner(widget.dir, log: debugPrintSynchronously);
        if (mounted) setState(() => _status = 'done');
      } on Object catch (e) {
        debugPrintSynchronously('SPIKE_ERROR $e');
        if (mounted) setState(() => _status = 'error: $e');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(child: Text(_status)),
    );
  }
}
