import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/transcription/widgets/recording_trays.dart';

Future<BuildContext> host(WidgetTester tester) async {
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Builder(
        builder: (c) {
          ctx = c;
          return const Scaffold(body: SizedBox.expand());
        },
      ),
    ),
  );
  return ctx;
}

void main() {
  group('recording page ⋮ → Delete (no undo, D8)', () {
    testWidgets('asks first in the confirm tray, names the recording, Keep it → false', (tester) async {
      final ctx = await host(tester);
      final f = confirmDeleteRecording(ctx, title: 'Weekly product sync');
      await tester.pumpAndSettle();
      expect(find.text('Delete this recording?'), findsOneWidget);
      expect(find.textContaining('“Weekly product sync”'), findsOneWidget);
      expect(find.textContaining('This can’t be undone.'), findsOneWidget);
      expect(find.text('Keep it'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(await f, isFalse);
    });

    testWidgets('Delete → true', (tester) async {
      final ctx = await host(tester);
      final f = confirmDeleteRecording(ctx, title: 'Weekly product sync');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(await f, isTrue);
    });
  });
}
