import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Location of the synthetic fixtures, relative to the workspace root where
/// `dart test` is invoked (tool/check.sh runs `dart test` here).
const _assetsDir = 'test_assets';

void main() {
  group('fixtures manifest', () {
    late Map<String, dynamic> manifest;

    setUp(() {
      final manifestFile = File('$_assetsDir/manifest.json');
      expect(
        manifestFile.existsSync(),
        isTrue,
        reason:
            'test_assets/manifest.json must exist (run tool/gen_fixtures.sh)',
      );
      manifest =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
    });

    test('manifest has a non-empty files array', () {
      final files = manifest['files'];
      expect(files, isA<List<dynamic>>());
      expect((files as List).isNotEmpty, isTrue);
    });

    test('every manifest entry references an existing, non-empty file', () {
      final files = manifest['files'] as List;
      final zeroByte = <String>{'weird/weird-zero.m4a'};
      for (final entry in files) {
        final e = entry as Map<String, dynamic>;
        final fileName = e['file'] as String;
        final file = File('$_assetsDir/$fileName');
        expect(file.existsSync(), isTrue, reason: 'missing fixture: $fileName');
        if (!zeroByte.contains(fileName)) {
          expect(
            file.lengthSync(),
            greaterThan(0),
            reason: 'empty fixture: $fileName',
          );
        }
      }
    });

    test('every manifest entry has the required fields', () {
      final required = <String>[
        'file',
        'format',
        'rate',
        'depth',
        'channels',
        'delay',
        'padding',
        'expected_frames',
      ];
      final files = manifest['files'] as List;
      for (final entry in files) {
        final e = entry as Map<String, dynamic>;
        for (final field in required) {
          expect(
            e.containsKey(field),
            isTrue,
            reason: 'manifest entry ${e['file']} missing field $field',
          );
        }
      }
    });

    test(
      'every AAC/M4A fixture that should carry iTunSMPB has the injected atom',
      () {
        // iTunSMPB is written by the generator (no available encoder emits it).
        final withItunSmpb = <String>[
          'sine-aac.m4a',
          'gapless-aac-a.m4a',
          'gapless-aac-b.m4a',
        ];
        for (final fileName in withItunSmpb) {
          final file = File('$_assetsDir/$fileName');
          expect(
            file.existsSync(),
            isTrue,
            reason: 'missing fixture: $fileName',
          );
          final text = String.fromCharCodes(file.readAsBytesSync());
          expect(
            text,
            contains('iTunSMPB'),
            reason: '$fileName lacks the injected iTunSMPB atom',
          );
        }
      },
    );

    test('total fixture size is under the 5 MB budget', () {
      final files = manifest['files'] as List;
      var total = 0;
      for (final entry in files) {
        final e = entry as Map<String, dynamic>;
        final file = File('$_assetsDir/${e['file']}');
        if (file.existsSync()) total += file.lengthSync();
      }
      expect(
        total,
        lessThan(5 * 1024 * 1024),
        reason: 'fixtures exceed ~5 MB budget ($total bytes)',
      );
    });
  });
}
