// Ask across recordings (1.1.3), the library chat screen: it opens on a
// clean New question page; Past questions opens a conversation, whose
// answers carry source cards from several recordings ("Weekly sync · 0:15 ·
// Ann"), a deleted one says "Recording deleted", a line pinned on top says
// what it read and that follow-ups use those, "New question" goes back to
// the clean page, a card opens its recording at that line, and a question
// from search lands in the composer with the scope picked there.
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart' show localGistSeconds;
import 'package:holo/features/chat/screens/library_chat_screen.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/features/settings/providers/retag_provider.dart' show localRetagDuration;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/phone_ai_fakes.dart' show supportedPhone;
import 'support/seed.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GoRouter router;

  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true, 'default_chat_model': 'gpt-6-luna'});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
  });

  Future<AppDatabase> seed(WidgetTester tester, {int? lookedIn, bool big = false, int dropped = 0, bool overCap = false}) async {
    final db = memoryDb();
    await tester.runAsync(() async {
      for (final (id, title, lines) in [
        ('a', 'Weekly sync', [('A', 'Hello all.'), ('Ann', 'The budget is tight.')]),
        ('b', 'Dentist', [('A', 'Tuesday at nine.')])
      ]) {
        await db
            .insertRecording(RecordingsCompanion.insert(id: id, title: title, audioFilePath: '/$id.m4a', isTranscribed: const Value(true)));
        await db.insertTranscript(TranscriptsCompanion.insert(id: 't$id', recordingId: id, fullText: lines.map((l) => l.$2).join(' ')));
        await db.insertSegments([
          for (var i = 0; i < lines.length; i++)
            TranscriptSegmentsCompanion.insert(
                transcriptId: 't$id',
                speakerId: lines[i].$1,
                speakerLabel: lines[i].$1,
                startMs: i * 15000,
                endMs: i * 15000 + 9000,
                segmentText: lines[i].$2,
                orderIndex: i)
        ]);
      }
      if (big) {
        // Over the read-everything limit with no summary or gist: the
        // Prepare older recordings card shows.
        await seedRecording(db, 'big', title: 'Archive', transcribed: true);
        await seedTranscript(db, 'big', id: 'tbig', fullText: 'word ' * 70000);
      }
      final ann = (await db.getSegments('ta')).last;
      final dentist = (await db.getSegments('tb')).single;
      await db.insertLibraryThread(LibraryThreadsCompanion.insert(
          id: 'th',
          scope: const LibraryScope.all().encode(),
          recordingIds: const Value('["a","b"]'),
          scopeCount: const Value(5),
          picked: const Value(true),
          droppedPicks: Value(dropped),
          droppedForModel: Value(dropped > 0 && !overCap ? 'claude-haiku-5-5' : null),
          droppedForCapTokens: Value(dropped > 0 && overCap ? 200000 : null)));
      await db.insertLibraryMessage(LibraryMessagesCompanion.insert(
          id: 'q',
          threadId: 'th',
          role: 'user',
          content: 'What happened?',
          model: 'gpt-6-luna',
          createdAt: Value(DateTime(2026, 11, 13, 9))));
      await db.insertLibraryMessage(LibraryMessagesCompanion.insert(
          id: 'r',
          threadId: 'th',
          role: 'assistant',
          content: 'The budget is tight, and the dentist is Tuesday.',
          model: 'gpt-6-luna',
          costUsd: const Value(0.002),
          createdAt: Value(DateTime(2026, 11, 13, 9, 0, 5)),
          lookedIn: Value(lookedIn),
          sources: Value(
              LibrarySource.encodeList([LibrarySource('a', ann.id), LibrarySource('b', dentist.id), const LibrarySource('gone', 999)]))));
    });
    return db;
  }

  Future<void> pump(WidgetTester tester, AppDatabase db, {String? ask, String? scope}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    router = GoRouter(initialLocation: '/ask', routes: [
      GoRoute(
          path: '/ask', builder: (_, _) => GlassToastsScope(controller: GlassToasts(), child: LibraryChatScreen(ask: ask, scope: scope))),
      GoRoute(path: '/transcript/:id', builder: (_, s) => Text('transcript ${s.pathParameters['id']} ${s.uri.query}'))
    ]);
    await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp.router(theme: AppTheme.fromMode(HoloThemeId.pastel), routerConfig: router)));
    await settleAsync(tester);
  }

  /// Past questions (1) › its one row: the conversation.
  Future<void> openThread(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Past questions, 1'));
    await settleAsync(tester);
    await tester.tap(find.text('What happened?'));
    await settleAsync(tester);
  }

  /// The pinned bar's two lines as one: "Read … · Follow-ups use …"
  /// (without the chevron and the no-break spaces).
  String readLine(WidgetTester tester) {
    String plain(String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).textSpan!.toPlainText().replaceAll('\uFFFC', '').replaceAll('\u00A0', ' ').trim();
    return '${plain('ask-read-line')} · ${plain('ask-read-follow')}';
  }

  Future<void> done(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(db.close);
  }

  testWidgets('cards from several recordings, a deleted one, the pinned "Read 2 of 5" line; New question is clean; a card opens its line',
      (tester) async {
    final db = await seed(tester);
    await pump(tester, db);

    expect(find.text('Ask across recordings'), findsOneWidget);
    expect(find.text('What happened?'), findsNothing, reason: 'opens on a clean page');
    expect(find.text('Last 7 days'), findsOneWidget, reason: 'the scope chips');
    await openThread(tester);
    expect(find.text('Weekly sync · 0:15 · Ann', findRichText: true), findsOneWidget);
    expect(find.text('Dentist · 0:00 · Speaker A', findRichText: true), findsOneWidget);
    expect(find.text('Recording deleted', findRichText: true), findsOneWidget);
    expect(readLine(tester), 'Read 2 of 5 recordings · Follow-ups use these 2');
    expect(find.text('Looked in 2 of 5 recordings', findRichText: true), findsNothing, reason: 'the pinned line says it once');
    expect(find.text('Ask a follow-up'), findsOneWidget, reason: 'the composer hint');

    await tester.tap(find.text('New question'));
    await settleAsync(tester);
    expect(find.text('What happened?'), findsNothing, reason: 'no old messages above a new question');
    expect(find.text('Last 7 days'), findsOneWidget);
    expect(find.text('Ask across all recordings'), findsOneWidget);
    expect(find.text('Past questions (1)', findRichText: true), findsOneWidget);

    await openThread(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('^Source 1: Weekly sync')));
    await settleAsync(tester);
    expect(find.text('transcript a segment=1'), findsOneWidget);
    await done(tester, db);
  });

  testWidgets('the pinned line lists what it read; a title opens its recording', (tester) async {
    final db = await seed(tester);
    await pump(tester, db);
    await openThread(tester);
    await tester.tap(find.bySemanticsLabel('Read 2 of 5 recordings · Follow-ups use these 2. Show the recordings it read'));
    await settleAsync(tester);
    expect(find.text('RECORDINGS IT READ'), findsOneWidget);
    expect(find.text('Weekly sync'), findsOneWidget);
    expect(find.text('Dentist'), findsOneWidget);
    await tester.tap(find.text('Dentist'));
    await settleAsync(tester);
    expect(find.text('transcript b '), findsOneWidget);
    await done(tester, db);
  });

  testWidgets('picks too long for the model: the line and Recordings it read say how many and for which model', (tester) async {
    final db = await seed(tester, dropped: 3);
    await pump(tester, db);
    await openThread(tester);
    expect(readLine(tester), 'Read 2 of 5 recordings · 3 more picked were too long for Claude Haiku 5.5 · Follow-ups use these 2');
    await tester.tap(find.bySemanticsLabel(
        'Read 2 of 5 recordings · 3 more picked were too long for Claude Haiku 5.5 · Follow-ups use these 2. Show the recordings it read'));
    await settleAsync(tester);
    expect(find.text('RECORDINGS IT READ'), findsOneWidget);
    expect(find.text('3 more picked were too long for Claude Haiku 5.5'), findsOneWidget);
    expect(find.text('Weekly sync'), findsOneWidget);
    await done(tester, db);
  });

  testWidgets('picks over Ask’s own limit: the line and Recordings it read name that limit, not a model', (tester) async {
    final db = await seed(tester, dropped: 3, overCap: true);
    await pump(tester, db);
    await openThread(tester);
    expect(readLine(tester), 'Read 2 of 5 recordings · 3 more picked didn’t fit in Ask’s 200,000-token limit · Follow-ups use these 2');
    await tester.tap(find.bySemanticsLabel(RegExp('^Read 2 of 5 recordings · 3 more picked didn’t fit')));
    await settleAsync(tester);
    expect(find.text('3 more picked didn’t fit in Ask’s 200,000-token limit'), findsOneWidget);
    await done(tester, db);
  });

  testWidgets('picks too long: the line wraps at 320 dp, font 2.0 and right to left without overflow', (tester) async {
    await loadAppFonts();
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = await seed(tester, dropped: 1);
    tester.view.physicalSize = const Size(320 * 3, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    router = GoRouter(initialLocation: '/ask', routes: [
      GoRoute(path: '/ask', builder: (_, _) => GlassToastsScope(controller: GlassToasts(), child: const LibraryChatScreen())),
    ]);
    await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp.router(
            theme: AppTheme.fromMode(HoloThemeId.pastel),
            routerConfig: router,
            builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!))));
    await settleAsync(tester);
    await openThread(tester);
    expect(readLine(tester), 'Read 2 of 5 recordings · 1 more picked was too long for Claude Haiku 5.5 · Follow-ups use these 2');
    expect(tester.getSize(find.byKey(const ValueKey('ask-read-line'))).width, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    await done(tester, db);
  });

  testWidgets('QA-113 B1 + (c): chips fit their text; an earlier question can be followed up again', (tester) async {
    final db = await seed(tester);
    await pump(tester, db);
    final all = find.bySemanticsLabel('Look in: All recordings');
    expect(tester.getSize(all).width, lessThan(120));
    expect(tester.getSize(find.bySemanticsLabel('Look in: Last 30 days')).width, greaterThan(tester.getSize(all).width),
        reason: 'each chip as wide as its label, not all 200 dp');

    await openThread(tester);
    expect(readLine(tester), 'Read 2 of 5 recordings · Follow-ups use these 2');
    expect(find.text('Ask a follow-up'), findsOneWidget);
    await done(tester, db);
  });

  testWidgets('QA-113 B3: at font 2.0 the title, source cards and chips wrap instead of cutting off', (tester) async {
    await loadAppFonts();
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final db = await seed(tester);
    await pump(tester, db);
    RenderParagraph para(Finder f) => tester.renderObject<RenderParagraph>(f);
    expect(para(find.text('Ask across recordings')).didExceedMaxLines, isFalse);
    await openThread(tester);
    final card = find.text('Weekly sync · 0:15 · Ann', findRichText: true);
    await tester.ensureVisible(card);
    await tester.pump();
    expect(para(card).didExceedMaxLines, isFalse, reason: 'time and speaker wrap under the title');
    // QA-113 r2: the pinned bar stacks New question under the line.
    final pinned = find.byKey(const ValueKey('ask-read-line'));
    expect(para(pinned).didExceedMaxLines, isFalse);
    expect(tester.getTopLeft(find.text('New question')).dy, greaterThan(tester.getBottomLeft(pinned).dy - 1));
    await tester.tap(find.text('New question'));
    await settleAsync(tester);
    expect(para(find.text('All')).didExceedMaxLines, isFalse);
    expect(tester.getSize(find.bySemanticsLabel('Look in: All recordings')).height, greaterThan(44), reason: 'no fixed 44 dp row');
    expect(tester.takeException(), isNull);
    await done(tester, db);
  });

  testWidgets('QA-113 (d): Prepare… sits at the card’s end, sized to its label', (tester) async {
    final db = await seed(tester, big: true);
    await pump(tester, db);
    final button = find.text('Prepare…');
    await tester.ensureVisible(button);
    await tester.pump();
    expect(button, findsOneWidget);
    final card = find.ancestor(of: find.text('Prepare older recordings'), matching: find.byType(Container)).first;
    final pressable = find.bySemanticsLabel('Prepare…');
    expect(tester.getSize(pressable).width, lessThan(160));
    expect(tester.getTopRight(pressable).dx, closeTo(tester.getTopRight(card).dx - 8, 1));
    await done(tester, db);
  });

  testWidgets('QA4 1.1.9: Prepare on a phone model says it runs on this phone and asks no data-use question', (tester) async {
    SharedPreferences.setMockInitialValues(
        {'default_chat_model': 'gpt-6-luna', 'ai_place': 'both', 'default_tag_model': 'this-phone-lfm'});
    PhoneAiSupport.instance = supportedPhone;
    addTearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());
    // The run checks the phone's model (not downloaded here: it says so).
    final dir = Directory.systemTemp.createTempSync('ask_prepare');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final db = await seed(tester, big: true);
    await pump(tester, db);
    await tester.ensureVisible(find.text('Prepare…'));
    await tester.pump();
    await tester.tap(find.text('Prepare…'));
    await settleAsync(tester);
    final message = AppText.prepareConfirmPhone('LFM2.5 1.2B', duration: localRetagDuration(3 * localGistSeconds('this-phone-lfm')));
    // The 3 recordings without a gist: Weekly sync, Dentist, Archive.
    expect(find.text(message), findsOneWidget);
    expect(message, contains('LFM2.5 1.2B reads each transcript on this phone'));
    expect(find.textContaining('this-phone-lfm'), findsNothing, reason: 'the model by name, not its id');
    expect(find.textContaining('API usage'), findsNothing);
    expect(find.textContaining(r'$'), findsNothing);
    await tester.tap(find.text('Prepare').last);
    await settleAsync(tester);
    expect(find.text('How holo uses your data'), findsNothing, reason: 'nothing is sent, so no data-use question');
    await done(tester, db);
  });

  testWidgets('from search: the question waits in the composer, in the scope picked there', (tester) async {
    final db = await seed(tester);
    await pump(tester, db, ask: 'When is the dentist?', scope: const LibraryScope.days(7).encode());

    expect(find.widgetWithText(TextField, 'When is the dentist?'), findsOneWidget);
    expect(find.text('Following up · All recordings'), findsNothing, reason: 'a new thread, not a follow-up');
    expect(tester.getSemantics(find.bySemanticsLabel('Look in: Last 7 days')).flagsCollection.isSelected, Tristate.isTrue);
    expect(find.text('Ask about the last 7 days'), findsOneWidget, reason: 'the hint of a new question there');
    await done(tester, db);
  });
}
