// Pins every word of "How to use holo": each page's title and demo, and each
// tip's icon, title, text and trick, in order. Written on the old Dart pages
// before the wording moved to assets/text/help_en.json, so the JSON must
// render exactly what the app showed before.
//
// Regenerate (only for an intended wording change): UPDATE_GOLDENS=1 flutter test test/help_golden_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/features/tutorial/help_pages.dart';

const _golden = 'test/fixtures/help_golden.json';

String _capture() => const JsonEncoder.withIndent('  ').convert([
      for (final p in helpPages)
        {
          'title': p.title,
          'demo': p.demo(false).runtimeType.toString(),
          'tips': [
            for (final t in p.tips)
              {
                'icon': t.icon?.name,
                'title': t.title,
                'text': t.text,
                'trick': t.trick?.name,
                if (t.picture != null) 'picture': t.picture!().runtimeType.toString(),
              },
          ],
        },
    ]);

void main() {
  test('Help pages match the golden word for word', () {
    final now = _capture();
    final file = File(_golden);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
