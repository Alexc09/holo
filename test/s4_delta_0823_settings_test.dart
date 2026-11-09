// Settings: S1 the theme card's "✓ In use" is one
// pill in the preview corner (gone from the name row); S2 custom-model prices
// use money format ("$5.40", not "$5.4"); I5 prompt editor tap targets are 44
// (chips: a 36 pill inside a 44 target, footer row 44, Done 44). Checked at
// 320 dp with 2.0× text in Light and Midnight.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/custom_models.dart';
import 'package:vesper/core/database/app_database.dart';
import 'package:vesper/core/theme/app_theme.dart';
import 'package:vesper/core/theme/holo_theme_ext.dart';
import 'package:vesper/core/theme/holo_tokens.dart';
import 'package:vesper/core/widgets/holo_icon.dart';
import 'package:vesper/core/widgets/prompt_editor.dart';
import 'package:vesper/features/home/providers/recordings_provider.dart';
import 'package:vesper/features/settings/providers/custom_models_provider.dart';
import 'package:vesper/features/settings/screens/custom_models_page.dart';
import 'package:vesper/features/settings/widgets/theme_card.dart';

import 'screens/harness.dart' show loadAppFonts;

const _themes = [HoloThemeId.light, HoloThemeId.midnight];

class _FakeCustomModels extends CustomModelsNotifier {
  _FakeCustomModels(this.models);
  final List<CustomModel> models;
  @override
  List<CustomModel> build() => models;
}

/// Real fonts (Inter, Figtree): the 2.0x checks measure what the phone draws,
/// not the square test glyphs.
Future<void> _phone(WidgetTester tester, {double width = 320, double height = 780}) async {
  await loadAppFonts();
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = Size(width * 3, height * 3);
  addTearDown(tester.view.reset);
}

Widget _app(Widget child, HoloThemeId theme, {double textScale = 2, List<Override> overrides = const []}) =>
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: AppTheme.fromMode(theme),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child,
          ),
        ),
      ),
    );

/// Two theme cards side by side, as the Appearance page lays them out at
/// [width] (page side 16, gap 12).
Widget _cards(double width) {
  final w = (width - 32 - HoloSpace.s3) / 2;
  return Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: HoloSpace.s3,
        children: [
          SizedBox(width: w, child: ThemeCard(id: HoloThemeId.pastelCandy, selected: true, onTap: () {})),
          SizedBox(width: w, child: ThemeCard(id: HoloThemeId.light, selected: false, onTap: () {})),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('S1 theme card "✓ In use"', () {
    for (final theme in _themes) {
      for (final scale in const [1.0, 2.0]) {
        testWidgets('one pill in the preview corner, none in the name row (${theme.name}, 320 dp, ${scale}x)',
            (tester) async {
          await _phone(tester);
          await tester.pumpWidget(_app(_cards(320), theme, textScale: scale));
          expect(tester.takeException(), isNull);
          expect(find.text('In use'), findsOneWidget, reason: 'only the selected card, only once');
          final pill = find.byKey(ThemeCard.inUseKey);
          expect(pill, findsOneWidget);
          expect(find.descendant(of: pill, matching: find.text('In use')), findsOneWidget);
          final check = find.descendant(
              of: pill, matching: find.byWidgetPredicate((w) => w is HoloIcon && w.icon == HoloIcons.check));
          expect(tester.widget<HoloIcon>(check).size, 14);

          final card = find.widgetWithText(ThemeCard, HoloThemeId.pastelCandy.label);
          final preview = tester.getRect(find.descendant(of: card, matching: find.byType(AspectRatio)));
          final p = tester.getRect(pill);
          // 8 inside the preview's 1 px border (CSS absolute = padding box).
          expect(p.right, moreOrLessEquals(preview.right - 1 - HoloSpace.s2, epsilon: .5), reason: 'top-right corner');
          expect(p.top, moreOrLessEquals(preview.top + 1 + HoloSpace.s2, epsilon: .5));
          // (At 1x on 320 dp the room beside "Aa" is a hair short: ~1 % smaller.)
          if (scale == 1) expect(p.height, moreOrLessEquals(24, epsilon: .5), reason: '24 tall');
          expect(p.left, greaterThan(tester.getRect(find.descendant(of: card, matching: find.text('Aa'))).right),
              reason: 'never covers "Aa", even at 2.0x on a 320 dp phone');

          final bg = AppTheme.fromMode(theme).extension<HoloTheme>()!;
          final deco = tester.widget<Container>(pill).decoration! as BoxDecoration;
          expect(deco.color, bg.accentInk, reason: 'accent-ink fill');
          final label = tester.widget<Text>(find.descendant(of: pill, matching: find.text('In use')));
          expect(label.style!.color, bg.background, reason: '`--bg` ink');
          expect(label.style!.fontWeight, FontWeight.w600);

          // "Pastel Candy" has the whole name row to itself and stays one line.
          final name = find.descendant(of: card, matching: find.text(HoloThemeId.pastelCandy.label));
          final style = tester.widget<Text>(name).style!;
          if (scale == 1) {
            expect(tester.getSize(name).height, moreOrLessEquals(style.fontSize! * style.height!, epsilon: .5));
          }
        });
      }
    }
  });

  group('S2 custom model prices', () {
    for (final theme in _themes) {
      testWidgets('"\$5.40 in · \$15.00 out per 1M tokens" (${theme.name}, 320 dp, 2.0x)', (tester) async {
        await _phone(tester);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        const m = CustomModel(
          id: 'us.deepseek.r1-v1:0',
          displayName: 'DeepSeek R1',
          inputPricePerMillion: 5.4,
          outputPricePerMillion: 15,
        );
        await tester.pumpWidget(_app(
          const CustomModelsPage(),
          theme,
          overrides: [
            databaseProvider.overrideWithValue(db),
            customModelsProvider.overrideWith(() => _FakeCustomModels(const [m])),
          ],
        ));
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
        expect(find.text('AWS Bedrock · \$5.40 in · \$15.00 out per 1M tokens'), findsOneWidget);
        expect(find.textContaining(r'$5.4 '), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        await tester.runAsync(db.close);
      });
    }
  });

  group('I5 prompt editor tap targets', () {
    for (final theme in _themes) {
      testWidgets('chips 44 (36 pill), footer 44, Done 44 (${theme.name}, 320 dp, 2.0x)', (tester) async {
        await _phone(tester);
        final saved = <String>[];
        await tester.pumpWidget(_app(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PromptEditor(value: 'Summarise.', onSaved: saved.add, title: 'Summary prompt', defaultValue: 'x'),
            ),
          ),
          theme,
        ));
        expect(tester.takeException(), isNull);
        for (final n in PromptPlaceholders.summary.where((n) => !PromptPlaceholders.legacy.contains(n))) {
          final target = find.byKey(ValueKey('prompt-chip-$n'));
          expect(tester.getSize(target).height, greaterThanOrEqualTo(44), reason: '{$n} target');
        }
        // At 1x the visible pill is 36 inside the 44 target.
        await tester.pumpWidget(_app(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: PromptEditor(value: 'Summarise.', onSaved: saved.add, title: 'Summary prompt', defaultValue: 'x'),
            ),
          ),
          theme,
          textScale: 1,
        ));
        final first = find.byKey(const ValueKey('prompt-chip-transcript'));
        expect(tester.getSize(first).height, 44);
        final pill = find.descendant(of: first, matching: find.byType(Container)).first;
        expect(tester.getSize(pill).height, 36);
        final field = tester.getRect(find.ancestor(of: find.byType(TextField), matching: find.byType(AnimatedContainer)).first);
        expect(tester.getRect(pill).left, moreOrLessEquals(field.left, epsilon: .5),
            reason: 'the first pill lines up with the field (margin-inline -4)');
        expect(tester.getSize(find.bySemanticsLabel('Expand Summary prompt editor')).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(find.bySemanticsLabel('Reset to default')).height, greaterThanOrEqualTo(44));

        await tester.tap(find.bySemanticsLabel('Expand Summary prompt editor'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.byKey(PromptEditor.doneKey)).height, greaterThanOrEqualTo(44));
        expect(find.text('10 characters'), findsOneWidget);
        expect(tester.getSize(find.ancestor(of: find.text('10 characters'), matching: find.byType(SizedBox)).first).height,
            44, reason: 'footer row 44');
        await tester.pump(const Duration(seconds: 1));
      });
    }

    testWidgets('the Expand screen fits 320 dp at 2.0x (Midnight)', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(_app(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PromptEditor(value: 'Summarise.', onSaved: (_) {}, title: 'Summary prompt'),
          ),
        ),
        HoloThemeId.midnight,
      ));
      await tester.tap(find.bySemanticsLabel('Expand Summary prompt editor'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byKey(PromptEditor.doneKey)).right, lessThanOrEqualTo(320 - HoloSpace.s4 + .5));
    });
  });
}
