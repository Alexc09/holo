// Q3 #20: a long recorder title read from its end after typing, even once the
// field lost focus. Out of focus it must show the start.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/features/recording/widgets/recorder_title_field.dart';

void main() {
  testWidgets('a long title scrolls back to its start when the field loses focus', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.fromMode(HoloThemeId.light),
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 200, child: RecorderTitleField(initialTitle: '', onChanged: (_) {})),
        ),
      ),
    ));
    await tester.enterText(find.byType(EditableText), 'Quarterly planning offsite with the whole product and design team');
    await tester.pumpAndSettle();
    final scrollable = tester.state<ScrollableState>(find.descendant(of: find.byType(EditableText), matching: find.byType(Scrollable)));
    expect(scrollable.position.pixels, greaterThan(0), reason: 'while typing, the caret (end) is in view');

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(scrollable.position.pixels, 0);
  });
}
