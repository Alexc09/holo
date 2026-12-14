// Settings › Local inference: a model whose file is older than the one holo
// pins now reads "… · Ready · Update available" and offers Update (the old
// one keeps working, so Delete stays too).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/screens/phone/local_model_lines.dart';
import 'package:holo/features/settings/screens/phone/local_model_row.dart';

void main() {
  final qwen = phoneModelFacts.pack('qwen35_08b_ft')!;

  Future<int> pump(WidgetTester tester, LocalModelStatus s) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.pastel),
      home: Scaffold(
        body: SingleChildScrollView(
          child: LocalModelRowView(pack: qwen, status: s, onDownload: () => taps++, onDelete: (_) {}),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text(AppText.localModelUpdate));
    return taps;
  }

  const ready = LocalModelStatus(phase: LocalModelPhase.ready, diskBytes: 881710304, updateAvailable: true);

  testWidgets('Update available: the line says so, Update downloads, Delete stays', (tester) async {
    expect(await pump(tester, ready), 1);
    expect(find.text('882 MB · Ready · Update available'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('a failed update says why; Update tries again', (tester) async {
    const failed = LocalModelStatus(
        phase: LocalModelPhase.ready, diskBytes: 881710304, updateAvailable: true, error: 'Download interrupted.');
    expect(await pump(tester, failed), 1);
    expect(find.text('882 MB · Ready · Update failed: Download interrupted.'), findsOneWidget);
  });

  test('a current model: no update words', () {
    expect(localModelLine(qwen, const LocalModelStatus(phase: LocalModelPhase.ready, diskBytes: 890245584)),
        '890 MB · Ready');
  });
}
