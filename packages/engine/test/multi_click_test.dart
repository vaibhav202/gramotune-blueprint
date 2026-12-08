import 'package:engine/src/timeline/multi_click.dart';
import 'package:test/test.dart';

void main() {
  group('MultiClickDetector', () {
    test('single click resolves to toggle', () {
      final d = MultiClickDetector();
      expect(d.click(), isNull);
      expect(d.pending, isTrue);
      expect(d.resolve(), Gesture.toggle);
      expect(d.pending, isFalse);
    });

    test('double click resolves to next', () {
      final d = MultiClickDetector();
      d.click();
      d.click();
      expect(d.resolve(), Gesture.next);
    });

    test('triple click resolves to previous', () {
      final d = MultiClickDetector();
      d.click();
      d.click();
      d.click();
      expect(d.resolve(), Gesture.previous);
    });

    test('a held button (key repeats) is one toggle, never a storm', () {
      final d = MultiClickDetector();
      for (var i = 0; i < 50; i++) {
        d.click();
      }
      expect(d.resolve(), Gesture.toggle);
      expect(d.resolve(), isNull); // reset: no second gesture
    });

    test('separate windows are separate gestures', () {
      final d = MultiClickDetector();
      d.click();
      expect(d.resolve(), Gesture.toggle);
      d.click();
      expect(d.resolve(), Gesture.toggle);
    });

    test('resolve without clicks is a no-op', () {
      expect(MultiClickDetector().resolve(), isNull);
    });
  });
}
