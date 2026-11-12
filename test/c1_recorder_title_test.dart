// Q3 #20: a long recorder title read from its end after typing, even once the
// field lost focus. Out of focus it must show the start.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/recording/widgets/recorder_title_field.dart';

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

  // QA 1.1.2, font scale 2.0: the default title was hard-clipped
  // ("Recording Nov 13, 1:39 A"). Out of focus it now ends in "…".
  testWidgets('a title too long for the field ends in an ellipsis out of focus, in full while editing', (tester) async {
    const title = 'Recording Nov 13, 1:39 AM';
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(2)),
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 240, child: RecorderTitleField(initialTitle: title, onChanged: (_) {})),
          ),
        ),
      ),
    ));
    Text? shown() {
      final texts = tester.widgetList<Text>(find.byWidgetPredicate((w) => w is Text && w.data == title));
      return texts.isEmpty ? null : texts.single;
    }

    expect(shown()?.overflow, TextOverflow.ellipsis);
    expect(shown()?.maxLines, 1);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(EditableText));
    await tester.pump();
    expect(shown(), isNull, reason: 'while editing, the field itself shows the whole title');

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(shown()?.overflow, TextOverflow.ellipsis);
  });
}
