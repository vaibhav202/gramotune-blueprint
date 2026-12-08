import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';

/// Spike S4 control surface: drives the handler and shows the session state.
class S4Screen extends StatelessWidget {
  const S4Screen({required this.handler, super.key});

  final AudioHandler handler;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('S4 · audio_service lifecycle')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StreamBuilder<MediaItem?>(
              stream: handler.mediaItem,
              builder: (context, snap) => Text(
                snap.data?.title ?? 'no item',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            StreamBuilder<PlaybackState>(
              stream: handler.playbackState,
              builder: (context, snap) {
                final s = snap.data;
                return Text(
                  'playing: ${s?.playing ?? false} · '
                  'state: ${s?.processingState.name ?? '-'} · '
                  'pos: ${s?.position.inSeconds ?? 0} s'
                  '${s?.errorMessage != null ? '\n${s!.errorMessage}' : ''}',
                );
              },
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: handler.play,
                  child: const Text('Play'),
                ),
                FilledButton.tonal(
                  onPressed: handler.pause,
                  child: const Text('Pause'),
                ),
                OutlinedButton(
                  onPressed: handler.skipToNext,
                  child: const Text('Next'),
                ),
                OutlinedButton(
                  onPressed: handler.skipToPrevious,
                  child: const Text('Previous'),
                ),
                OutlinedButton(
                  onPressed: handler.stop,
                  child: const Text('Stop'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Text(
              'Leave the app, press media keys, swipe it away and '
              'check the notification.',
            ),
          ],
        ),
      ),
    );
  }
}
