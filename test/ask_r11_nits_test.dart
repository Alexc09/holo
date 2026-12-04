// Ask nits from QA r11, each at 320 / 412 dp and font 1.0 / 2.0:
// - search: a typed question with no hits says so on the count line under
//   the live Ask row, not with the big "No matches" empty state;
// - Tag ▾ on the Ask screen lists only tags with recordings in the scope
//   (the picked one stays); none: the sheet says so;
// - Past questions (N), its header and search's "Your questions across
//   recordings" all count conversations; a row adds "N follow‑ups";
// - no chip runs off the screen edge: search's Folder / Speaker / Tag wrap,
//   and the Ask row scrolls a set Tag chip (✕ included) into view;
// - no line breaks right after a hyphen ("Follow- / ups").
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/chat/screens/library_chat_screen.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/seed.dart';

final _now = DateTime(2026, 11, 13, 10);
const _long = 'quarterly planning review';
const _sizes = [(320.0, 1.0), (320.0, 2.0), (412.0, 1.0), (412.0, 2.0)];

Future<void> _add(AppDatabase db, String id, String title, {String folder = 'Default', List<String> tags = const []}) async {
  await seedRecording(db, id, title: title, audioPath: '/$id.m4a', folder: folder, transcribed: true, createdAt: DateTime(2026, 11, 10));
  await seedTranscript(db, id, id: 't-$id', fullText: '$title notes.', lines: [('Sarah', 'Sarah', 0, 9000, '$title notes.')]);
  if (tags.isNotEmpty) await db.insertTagsForRecording(id, tags);
}

/// Work today (Work, budget) · Home bills (Home, budget, [_long]); two
/// conversations: "Budget?" with one follow-up, "Trips?" alone.
Future<AppDatabase> _seed(WidgetTester tester) async {
  final db = memoryDb();
  await tester.runAsync(() async {
    await _add(db, 'w', 'Work today', folder: 'Work', tags: ['budget']);
    await _add(db, 'h', 'Home bills', folder: 'Home', tags: ['budget', _long]);
    Future<void> msg(String id, String th, String role, String text, int min) => db.insertLibraryMessage(LibraryMessagesCompanion.insert(
        id: id, threadId: th, role: role, content: text, model: 'gpt-6-luna', createdAt: Value(DateTime(2026, 11, 13, 9, min))));
    for (final th in ['a', 'b']) {
      await db.insertLibraryThread(LibraryThreadsCompanion.insert(
          id: th, scope: const LibraryScope.all().encode(), recordingIds: const Value('["w","h"]'), scopeCount: const Value(2),
          createdAt: Value(DateTime(2026, 11, 13, 9, th == 'a' ? 0 : 5))));
    }
    await msg('a1', 'a', 'user', 'Budget?', 0);
    await msg('a2', 'a', 'assistant', 'Tight.', 1);
    await msg('a3', 'a', 'user', 'And next year?', 2);
    await msg('a4', 'a', 'assistant', 'Tighter.', 3);
    await msg('b1', 'b', 'user', 'Trips?', 5);
    await msg('b2', 'b', 'assistant', 'None.', 6);
  });
  return db;
}

void _size(WidgetTester tester, double width, double scale) {
  tester.view.physicalSize = Size(width * 2.6, 2400);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _done(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(db.close);
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await settleAsync(tester);
}

Future<void> _ask(WidgetTester tester, AppDatabase db, {String? scope}) async {
  final router = GoRouter(initialLocation: '/ask', routes: [
    GoRoute(path: '/ask', builder: (_, _) => GlassToastsScope(controller: GlassToasts(), child: LibraryChatScreen(scope: scope))),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => _now)],
    child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.pastel), routerConfig: router),
  ));
  await settleAsync(tester);
}

Future<void> _search(WidgetTester tester, AppDatabase db, String q) async {
  final recordings = await tester.runAsync(() => db.select(db.recordings).get());
  await tester.pumpWidget(testApp(
    HomeSearchBody(
      query: q,
      recordings: recordings!,
      onPickRecent: (_) {},
      onOpenRecording: (_) {},
      onOpenLine: (_, _, _) {},
      onAsk: (_, _) {},
      onAskAcross: (_, _) {},
      onOpenAskHistory: () {},
      onAskNew: (_) {},
    ),
    overrides: [databaseProvider.overrideWithValue(db)],
  ));
  await tester.pump(const Duration(milliseconds: 300)); // past the debounce
  await settleAsync(tester);
}

/// Every text on screen whose line breaks right after a hyphen.
List<String> _hyphenBreaks(WidgetTester tester) {
  final bad = <String>[];
  for (final p in tester.renderObjectList<RenderParagraph>(find.byType(RichText))) {
    final t = p.text.toPlainText();
    for (var i = 0; i < t.length - 1; i++) {
      if (t[i] != '-' && t[i] != '‑') continue;
      final a = p.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1));
      final b = p.getBoxesForSelection(TextSelection(baseOffset: i + 1, extentOffset: i + 2));
      if (a.isNotEmpty && b.isNotEmpty && (a.first.top - b.first.top).abs() > 1) bad.add(t);
    }
  }
  return bad;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true, 'default_chat_model': 'gpt-6-luna'});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
    RecentSearches.debugResetSession();
  });

  for (final (width, scale) in _sizes) {
    final at = '${width.round()} dp, font $scale';

    testWidgets('search, $at: no hits under the Ask row is one quiet line; the filter chips stay on screen; '
        '"Your questions" counts conversations', (tester) async {
      await loadAppFonts();
      _size(tester, width, scale);
      final db = await _seed(tester);
      await _search(tester, db, '');
      expect(find.text('Your questions across recordings'), findsOneWidget);
      expect(find.text('2 questions', findRichText: true), findsOneWidget, reason: '$at: two conversations, the follow-up not counted');
      for (final chip in ['Folder', 'Speaker', 'Tag']) {
        final r = tester.getRect(find.bySemanticsLabel(chip));
        expect(r.left, greaterThanOrEqualTo(0), reason: '$at: $chip');
        expect(r.right, lessThanOrEqualTo(width), reason: '$at: $chip runs off the edge');
      }

      await _search(tester, db, 'what did we decide');
      expect(find.text('Ask holo: '), findsOneWidget);
      expect(find.text('No recordings contain “what did we decide”'), findsOneWidget, reason: at);
      expect(find.textContaining('No matches'), findsNothing, reason: '$at: no empty state under the live Ask row');
      expect(find.textContaining('Check the spelling'), findsNothing, reason: at);
      expect(tester.takeException(), isNull);
      await _done(tester, db);
    });

    testWidgets('Ask, $at: Tag ▾ in a folder lists only its tags; Past questions counts the same way; no hyphen breaks',
        (tester) async {
      await loadAppFonts();
      _size(tester, width, scale);
      final db = await _seed(tester);
      await _ask(tester, db, scope: const LibraryScope.filters(folder: 'Work').encode());
      expect(_hyphenBreaks(tester), isEmpty, reason: '$at: New question page');
      expect(find.text('Past questions (2)', findRichText: true), findsOneWidget, reason: at);

      await _tap(tester, find.bySemanticsLabel('Look in: pick a tag'));
      expect(find.text('budget'), findsOneWidget, reason: '$at: Work has a budget recording');
      expect(find.text('1 recording'), findsOneWidget);
      expect(find.text(_long), findsNothing, reason: '$at: no recording in Work has it');
      await _tap(tester, find.text('Any tag'));

      await _tap(tester, find.bySemanticsLabel('Past questions, 2'));
      expect(find.text('2 questions', findRichText: true), findsOneWidget, reason: '$at: the header counts conversations too');
      expect(find.bySemanticsLabel(RegExp('^Budget\\?\\. .* · 1 follow‑up\$')), findsOneWidget, reason: at);
      expect(find.bySemanticsLabel(RegExp('^Trips\\?\\. All recordings · Today\$')), findsOneWidget, reason: at);
      expect(_hyphenBreaks(tester), isEmpty, reason: '$at: Past questions');

      await _tap(tester, find.text('Budget?'));
      expect(find.text('Tighter.'), findsOneWidget);
      expect(_hyphenBreaks(tester), isEmpty, reason: '$at: a conversation');
      expect(tester.takeException(), isNull);
      await _done(tester, db);
    });

    testWidgets('Ask, $at: a long Tag from search shows whole, ✕ included; no tags in the scope: the sheet says so',
        (tester) async {
      await loadAppFonts();
      _size(tester, width, scale);
      final db = await _seed(tester);
      await _ask(tester, db, scope: const LibraryScope.filters(folder: 'Home', tag: _long).encode());
      final tag = tester.getRect(find.bySemanticsLabel('Look in tag: $_long. Change tag'));
      final remove = tester.getRect(find.bySemanticsLabel('Remove tag $_long'));
      expect(tag.left, greaterThanOrEqualTo(0), reason: at);
      expect(remove.right, lessThanOrEqualTo(width), reason: '$at: the ✕ is on screen');

      // Default has no tagged recording: the sheet explains, the chip stays.
      await _tap(tester, find.bySemanticsLabel('Remove tag $_long'));
      await _tap(tester, find.bySemanticsLabel('Look in folder: Home. Change folder'));
      await _tap(tester, find.text('Default').last);
      expect(find.bySemanticsLabel('Look in: pick a tag'), findsOneWidget, reason: '$at: the Tag chip doesn\'t move away');
      await _tap(tester, find.bySemanticsLabel('Look in: pick a tag'));
      expect(find.text('None of the recordings you’re looking in have tags.'), findsOneWidget, reason: at);
      expect(find.text('Any tag'), findsNothing);
      expect(tester.takeException(), isNull);
      await _done(tester, db);
    });
  }
}
