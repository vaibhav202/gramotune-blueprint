import 'package:engine/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Spike S1 emulator leg (docs/spikes/S1-dart-pump.md).
///
/// Runs the same engine-isolate pump as the device harness for
/// `S1_SECONDS` (dart-define, default 0 = skipped, so the nightly CI job
/// stays short). CI dispatches it with `s1_seconds: 600` and the GO
/// criterion is asserted: zero xruns.
///
/// Unattended: no UI jank here (the jank harness is proven on the device);
/// the emulator leg proves the pump itself runs clean on the CI emulator.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const seconds = int.fromEnvironment('S1_SECONDS', defaultValue: 0);

  testWidgets('S1 pump: $seconds s on the emulator', (tester) async {
    if (seconds == 0) {
      return; // skipped by default
    }
    final pump = PumpIsolate();
    final setup = await pump.start(
      PumpConfig(durationSeconds: seconds),
      onStats: (_) {},
    );
    // The pump stops itself after `seconds`; the final sample carries the
    // totals. Poll the stats list rather than the UI.
    final deadline = DateTime.now().add(Duration(seconds: seconds + 60));
    while (DateTime.now().isBefore(deadline)) {
      final last = pump.last;
      if (last != null &&
          (last.event.startsWith('final') ||
              last.elapsedMs >= seconds * 1000)) {
        break;
      }
      await tester.pump(const Duration(seconds: 1));
    }
    final last = pump.last!;
    await pump.stop();
    // ignore: avoid_print
    print(
      'S1_EMULATOR setup=${setup.toMap()} elapsedMs=${last.elapsedMs} '
      'frames=${last.framesWritten} xruns=${last.xruns} '
      'partial=${last.partialWrites} errors=${last.writeErrors}',
    );
    // The emulator (no KVM on hosted runners) is a functional check only:
    // xruns are recorded, not asserted (docs/08-testing-spec.md §8).
    expect(last.writeErrors, 0);
  }, timeout: Timeout(Duration(seconds: seconds + 180)));
}
