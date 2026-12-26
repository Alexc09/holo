// D27: the privacy policy is a page inside the app (no browser, no
// external link), and docs/PRIVACY.md is the same text as Markdown.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/settings/privacy_policy_copy.dart';
import 'package:holo/features/settings/screens/about_page.dart';
import 'package:holo/features/settings/screens/privacy_policy_page.dart';
import 'support/app_harness.dart';

// One ThemeData per theme for the whole file (rebuilding per pump trips C1's caches).
final _themes = {for (final id in HoloThemeId.values) id: AppTheme.fromMode(id)};

Future<void> _phone(WidgetTester tester, {double width = 360, double height = 780}) async {
  tester.view.devicePixelRatio = 3;
  tester.view.physicalSize = Size(width * 3, height * 3);
  addTearDown(tester.view.reset);
}

Widget _app(
  Widget child, {
  HoloThemeId theme = HoloThemeId.pastel,
  double textScale = 1,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: _themes[theme],
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: direction, child: child),
      ),
    ),
  );
}

const _mdPath = 'docs/PRIVACY.md';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('About › Privacy policy opens the in-app page, and Back closes it', (tester) async {
    await _phone(tester);
    final db = memoryDb();
    await tester.pumpWidget(
      ProviderScope(overrides: [databaseProvider.overrideWithValue(db)], child: _app(const AboutPage())),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('What holo keeps, and what it shares'), findsOneWidget);
    expect(find.text('Opens in your browser'), findsNothing);

    await tester.tap(find.text('Privacy policy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PrivacyPolicyPage), findsOneWidget);
    expect(find.text(privacyPolicyUpdated), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Back').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PrivacyPolicyPage), findsNothing);
    expect(find.byType(AboutPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
  });

  test('nothing in lib opens a browser or points at the old placeholder policy', () {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      expect(src.contains('package:url_launcher/'), isFalse, reason: '${f.path} imports url_launcher');
      expect(src.contains('example.com'), isFalse, reason: '${f.path} still links example.com');
    }
  });

  testWidgets('the key sections and facts are on the page', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(const PrivacyPolicyPage()));
    await tester.pump(const Duration(milliseconds: 300));
    for (final title in const [
      'The short version',
      'What holo keeps on your phone',
      'Your API keys',
      'What goes to AI providers',
      'The providers and their privacy policies',
      'How long providers keep it',
      'Backups and exports',
      'Notifications and widgets',
      'Permissions',
      'Deleting your data',
      'Children',
      'Changes to this policy',
      'Reporting an AI reply',
      'Contact',
    ]) {
      expect(find.text(title.toUpperCase()), findsOneWidget, reason: title);
    }
    for (final fact in const [
      'holo has no server',
      'No analytics, no crash reporting, no tracking and no ads.',
      'Android Keystore',
      'https://openai.com/policies/privacy-policy',
      'https://policies.google.com/privacy',
      'https://www.facebook.com/privacy/policy/',
      'https://www.anthropic.com/legal/privacy',
      'https://openrouter.ai/privacy',
      'https://aws.amazon.com/privacy/',
      'hello@useholo.app',
      'a draft to report@useholo.app',
      'Everything holo sends travels over encrypted HTTPS connections.',
      'holo is made by Alex.',
      'A report is sent only if you choose to send that email',
    ]) {
      expect(find.textContaining(fact), findsWidgets, reason: fact);
    }
  });

  for (final theme in const [HoloThemeId.light, HoloThemeId.midnight]) {
    testWidgets('no overflow at 320 dp and text scale 2.0 (${theme.name})', (tester) async {
      await _phone(tester, width: 320);
      await tester.pumpWidget(_app(const PrivacyPolicyPage(), theme: theme, textScale: 2));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      await tester.fling(find.byType(Scrollable).first, const Offset(0, -40000), 4000);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Questions about this policy or your data? Email hello@useholo.app.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('RTL: bullets sit on the right of their text, nothing overflows', (tester) async {
    await _phone(tester, width: 320);
    await tester.pumpWidget(_app(const PrivacyPolicyPage(), direction: TextDirection.rtl, textScale: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    final dot = find.text('•').first;
    final row = find.ancestor(of: dot, matching: find.byType(Row)).first;
    final text = find.descendant(of: row, matching: find.byType(Expanded));
    expect(tester.getTopLeft(dot).dx, greaterThan(tester.getTopRight(text).dx - 1));
  });

  test('says that the names of picked people go along for speaker matching', () {
    final md = privacyPolicyMarkdown();
    expect(md, contains('the names also go to your tag model’s provider'));
    expect(md, contains('for speaker matching the names of the people you picked'));
  });

  test('docs/PRIVACY.md matches the in-app text', () {
    final md = privacyPolicyMarkdown();
    final file = File(_mdPath);
    if (Platform.environment['UPDATE_PRIVACY_MD'] == '1') file.writeAsStringSync(md);
    expect(file.existsSync(), isTrue, reason: '$_mdPath is missing');
    expect(
      file.readAsStringSync(),
      md,
      reason: 'docs/PRIVACY.md is out of date. Run: '
          'UPDATE_PRIVACY_MD=1 flutter test --no-pub test/s4_privacy_policy_page_test.dart',
    );
  });
}
