// Ask across recordings (1.1.3): Past questions can select several and
// delete them (hold a row, or ⋮ › Select questions; tap toggles; "3
// selected" · Delete; toast "Deleted 3 questions" with Undo that puts the
// threads and messages back as they were; Back / ✕ leaves selecting); ⋮ ›
// Clear all still works. Search, before typing, shows an "Ask holo" card
// above "Your questions across recordings" (also with none asked) that
// opens a clean Ask page; typing keeps the Ask row with the question.
import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/chat/screens/library_chat_screen.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'c3_helpers.dart';
import 'screens/harness.dart' show loadAppFonts;

final _now = DateTime(2026, 11, 13, 10);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Every library row as text, to compare before a delete and after Undo.
Future<List<String>> _rows(AppDatabase db) async => [
      for (final t in await db.getLibraryThreads())
        'T ${t.id} ${t.scope} ${t.recordingIds} ${t.scopeCount} ${t.picked} ${t.createdAt.toIso8601String()}',
      for (final m in await db.getLibraryMessages())
        'M ${m.id} ${m.threadId} ${m.role} ${m.content} ${m.model} ${m.costUsd} ${m.sources} ${m.stopped} ${m.createdAt.toIso8601String()}',
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true, 'default_chat_model': 'gpt-6-luna'});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
  });

  /// Three conversations: Budget? (Nov 13, 2 questions), Dentist? (Nov 12),
  /// Trip? (Nov 10).
  Future<AppDatabase> seed(WidgetTester tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.insertRecording(
          RecordingsCompanion.insert(id: 'a', title: 'Weekly sync', audioFilePath: '/a.m4a', isTranscribed: const Value(true)));
      await db.insertTranscript(TranscriptsCompanion.insert(id: 'ta', recordingId: 'a', fullText: 'The budget is tight.'));
      Future<void> msg(String id, String th, String role, String text, DateTime at, {double? cost, String? sources}) =>
          db.insertLibraryMessage(LibraryMessagesCompanion.insert(
              id: id,
              threadId: th,
              role: role,
              content: text,
              model: 'gpt-6-luna',
              createdAt: Value(at),
              costUsd: Value(cost),
              sources: Value(sources)));
      for (final (id, day) in [('trip', 10), ('dentist', 12), ('budget', 13)]) {
        await db.insertLibraryThread(LibraryThreadsCompanion.insert(
            id: id,
            scope: const LibraryScope.all().encode(),
            recordingIds: const Value('["a"]'),
            scopeCount: const Value(1),
            createdAt: Value(DateTime(2026, 11, day, 9))));
      }
      await msg('t1', 'trip', 'user', 'Trip?', DateTime(2026, 11, 10, 9));
      await msg('t2', 'trip', 'assistant', 'Lisbon.', DateTime(2026, 11, 10, 9, 0, 5), cost: .001);
      await msg('d1', 'dentist', 'user', 'Dentist?', DateTime(2026, 11, 12, 9));
      await msg('d2', 'dentist', 'assistant', 'Tuesday.', DateTime(2026, 11, 12, 9, 0, 5), cost: .002);
      await msg('b1', 'budget', 'user', 'Budget?', DateTime(2026, 11, 13, 9));
      // Same second: the answer stays after its question.
      await msg('b2', 'budget', 'assistant', 'Tight.', DateTime(2026, 11, 13, 9), cost: .003, sources: '[{"r":"a","s":1}]');
      await msg('b3', 'budget', 'user', 'And next month?', DateTime(2026, 11, 13, 9, 1));
      await msg('b4', 'budget', 'assistant', 'Also tight.', DateTime(2026, 11, 13, 9, 1, 5), cost: .003);
    });
    return db;
  }

  late GoRouter router;

  Future<void> pump(WidgetTester tester, AppDatabase db,
      {bool past = true, String? scope, HoloThemeId theme = HoloThemeId.pastel, double width = 1080 / 2.6}) async {
    tester.view.physicalSize = Size(width * 2.6, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    router = GoRouter(initialLocation: '/ask', routes: [
      GoRoute(
        path: '/ask',
        builder: (_, _) => LibraryChatScreen(past: past, scope: scope),
      ),
    ]);
    final toasts = GlassToasts();
    await tester.pumpWidget(ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => _now)],
      child: MaterialApp.router(
        theme: AppTheme.fromMode(theme),
        routerConfig: router,
        builder: (context, child) => ToastHost(controller: toasts, child: child!),
      ),
    ));
    await _settle(tester);
  }

  Future<void> done(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(db.close);
  }

  Finder label(String s) => find.bySemanticsLabel(s);
  late final budget = label('Budget?. All recordings · Today · 2 questions');
  late final dentist = label('Dentist?. All recordings · Yesterday');
  late final trip = label('Trip?. All recordings · Nov 10');
  bool? selected(WidgetTester tester, Finder f) => switch (tester.getSemantics(f).flagsCollection.isSelected) {
        Tristate.isTrue => true,
        Tristate.isFalse => false,
        _ => null,
      };

  Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await _settle(tester);
  }

  group('Past questions: select several and delete', () {
    testWidgets('hold starts selecting, taps toggle, Delete removes them, Undo puts them back exactly', (tester) async {
      final db = await seed(tester);
      final before = await tester.runAsync(() => _rows(db));
      await pump(tester, db);
      expect(selected(tester, budget), isNull, reason: 'not selecting yet');

      await tester.longPress(budget);
      await _settle(tester);
      expect(find.text('1 selected', findRichText: true), findsOneWidget);
      expect(label('Stop selecting'), findsOneWidget);
      expect(selected(tester, budget), isTrue);
      expect(selected(tester, dentist), isFalse);
      expect(find.text('Past questions'), findsNothing, reason: 'the selection bar replaces the title');

      await tapAndSettle(tester, trip);
      expect(find.text('2 selected', findRichText: true), findsOneWidget);
      expect(selected(tester, trip), isTrue);
      expect(find.text('Lisbon.'), findsNothing, reason: 'a tap while selecting toggles, it does not open');
      await tapAndSettle(tester, trip);
      expect(selected(tester, trip), isFalse);
      await tapAndSettle(tester, dentist);
      await tapAndSettle(tester, trip);
      expect(find.text('3 selected', findRichText: true), findsOneWidget);

      await tapAndSettle(tester, label('Delete 3 questions'));
      expect(find.text('Deleted 3 questions'), findsOneWidget);
      expect(find.text('No past questions yet'), findsOneWidget);
      expect(label('Stop selecting'), findsNothing, reason: 'selecting ends');
      expect(await tester.runAsync(() => _rows(db)), isEmpty, reason: 'threads and their messages are gone');

      await tapAndSettle(tester, find.text('Undo'));
      expect(await tester.runAsync(() => _rows(db)), before, reason: 'Undo restores every row as it was');
      expect(budget, findsOneWidget);
      expect(dentist, findsOneWidget);
      expect(trip, findsOneWidget);
      expect(tester.getTopLeft(budget).dy, lessThan(tester.getTopLeft(trip).dy), reason: 'still newest first');
      await tapAndSettle(tester, budget);
      expect(find.text('Tight.'), findsOneWidget, reason: 'the restored conversation opens with its answers');
      expect(find.text('Also tight.'), findsOneWidget);
      await done(tester, db);
    });

    testWidgets('deleting one keeps the others; Back and ✕ leave selecting', (tester) async {
      final db = await seed(tester);
      await pump(tester, db);
      await tester.longPress(dentist);
      await _settle(tester);
      await tapAndSettle(tester, label('Delete 1 question'));
      expect(find.text('Deleted 1 question'), findsOneWidget);
      expect(dentist, findsNothing);
      expect(budget, findsOneWidget);
      expect(trip, findsOneWidget);
      final left = await tester.runAsync(() => _rows(db));
      expect(left!.where((r) => r.contains('dentist')), isEmpty);
      expect(left.where((r) => r.startsWith('M ')).length, 6);

      // System Back leaves selecting, not the screen.
      await tester.longPress(trip);
      await _settle(tester);
      expect(find.text('1 selected', findRichText: true), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('Past questions'), findsOneWidget);
      expect(selected(tester, trip), isNull);
      // ✕ too.
      await tester.longPress(trip);
      await _settle(tester);
      await tapAndSettle(tester, label('Stop selecting'));
      expect(find.text('Past questions'), findsOneWidget);
      expect(find.text('Tight.'), findsNothing);
      // Out of selecting a tap opens it again.
      await tapAndSettle(tester, budget);
      expect(find.text('Tight.'), findsOneWidget);
      await done(tester, db);
    });

    testWidgets('⋮ › Select questions starts with none (Delete off); ⋮ › Clear all still clears, with Undo', (tester) async {
      final db = await seed(tester);
      final before = await tester.runAsync(() => _rows(db));
      await pump(tester, db);
      await tapAndSettle(tester, label('Past questions options'));
      expect(find.text('Select questions'), findsOneWidget);
      expect(find.text('Clear all'), findsOneWidget);
      await tapAndSettle(tester, find.text('Select questions'));
      expect(find.text('0 selected', findRichText: true), findsOneWidget);
      final delete = tester.getSemantics(label('Delete'));
      expect(delete.flagsCollection.isEnabled, Tristate.isFalse, reason: 'nothing to delete');
      await tapAndSettle(tester, budget);
      expect(label('Delete 1 question'), findsOneWidget);
      await tapAndSettle(tester, label('Stop selecting'));

      await tapAndSettle(tester, label('Past questions options'));
      await tapAndSettle(tester, find.text('Clear all'));
      expect(find.text('Clear all questions?'), findsOneWidget);
      await tapAndSettle(tester, find.text('Clear all').last);
      expect(find.text('Questions cleared'), findsOneWidget);
      expect(await tester.runAsync(() => _rows(db)), isEmpty);
      await tapAndSettle(tester, find.text('Undo'));
      expect(await tester.runAsync(() => _rows(db)), before);
      expect(budget, findsOneWidget);
      await done(tester, db);
    });

    testWidgets('deleting the active conversation lets it go: New question page, no follow-up into it', (tester) async {
      final db = await seed(tester);
      await pump(tester, db, past: false);
      final container = ProviderScope.containerOf(tester.element(find.byType(LibraryChatScreen)));
      final vm = container.read(libraryChatViewModelProvider.notifier);
      vm.followUp('budget');
      await _settle(tester);
      expect(find.text('Tight.'), findsOneWidget, reason: 'the conversation is showing');
      final removed = (await tester.runAsync(() => vm.deleteThreads({'budget'})))!;
      await _settle(tester);
      final state = container.read(libraryChatViewModelProvider).value!;
      expect(state.activeThreadId, isNull);
      expect(state.threads.map((t) => t.id), isNot(contains('budget')));
      expect(state.messages.where((m) => m.threadId == 'budget'), isEmpty);
      expect(removed.threads.single.id, 'budget');
      expect(removed.messages.map((m) => m.id), ['b1', 'b2', 'b3', 'b4']);
      expect(find.text('Tight.'), findsNothing);
      expect(find.text('Ask a follow-up'), findsNothing, reason: 'the composer asks a new question');
      expect(find.text('Ask across all recordings'), findsOneWidget);
      expect(find.text('Past questions (2)', findRichText: true), findsOneWidget);
      await tester.runAsync(() => vm.restoreAll(removed));
      await _settle(tester);
      expect(find.text('Past questions (3)', findRichText: true), findsOneWidget);
      await done(tester, db);
    });

    testWidgets('font 2.0 at 320 dp, light and dark: the selection bar and rows fit, 44 dp targets', (tester) async {
      await loadAppFonts();
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final theme in [HoloThemeId.pastel, HoloThemeId.midnight]) {
        final db = await seed(tester);
        await pump(tester, db, theme: theme, width: 320);
        await tester.longPress(budget);
        await _settle(tester);
        await tapAndSettle(tester, dentist);
        expect(tester.takeException(), isNull, reason: '$theme');
        for (final s in ['Stop selecting', 'Delete 2 questions']) {
          final size = tester.getSize(label(s));
          expect(size.height, greaterThanOrEqualTo(44), reason: '$theme $s');
          expect(size.width, greaterThanOrEqualTo(44), reason: '$theme $s');
        }
        expect(tester.getRect(label('Delete 2 questions')).right, lessThanOrEqualTo(320));
        expect(find.text('Delete'), findsOneWidget);
        expect(selected(tester, budget), isTrue);
        await done(tester, db);
      }
    });
  });

  group('Search before typing: the Ask holo card', () {
    final sync = Recording(
      id: 's',
      title: 'Weekly sync',
      folder: 'Default',
      audioFilePath: '/tmp/s.m4a',
      durationMs: 60000,
      fileSize: 1,
      isTranscribed: true,
      createdAt: DateTime(2026, 11, 9, 12),
      jobStatus: JobStatus.idle,
    );

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.pump(const Duration(seconds: 1));
    }

    Future<List<String>> body(WidgetTester tester, AppDatabase db, {String query = '', List<String>? recent}) async {
      SharedPreferences.setMockInitialValues({'recent_searches': ?recent});
      final calls = <String>[];
      await tester.pumpWidget(c3App(
        HomeSearchBody(
          query: query,
          recordings: [sync],
          onPickRecent: (_) {},
          onOpenRecording: (_) {},
          onOpenLine: (_, _, _) {},
          onAsk: (_, _) {},
          onAskAcross: (q, scope) => calls.add('across ${scope.label}: $q'),
          onOpenAskHistory: () => calls.add('history'),
          onAskNew: (_) => calls.add('new'),
        ),
        overrides: [databaseProvider.overrideWithValue(db)],
      ));
      await settle(tester);
      return calls;
    }

    Future<AppDatabase> withTranscript(WidgetTester tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.runAsync(() async {
        await db.insertRecording(RecordingsCompanion.insert(id: 's', title: 'Weekly sync', audioFilePath: '/tmp/s.m4a'));
        await db.insertTranscript(TranscriptsCompanion.insert(id: 'ts', recordingId: 's', fullText: 'Notes.'));
      });
      return db;
    }

    Future<void> close(WidgetTester tester, AppDatabase db) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    }

    late final card = find.bySemanticsLabel('Ask holo. Across all recordings, with sources');

    testWidgets('with no past questions: the card shows above Search everything and opens a new question', (tester) async {
      final db = await withTranscript(tester);
      final calls = await body(tester, db);
      expect(card, findsOneWidget);
      expect(find.text('Ask holo'), findsOneWidget);
      expect(find.text('Across all recordings, with sources'), findsOneWidget);
      expect(find.text('Your questions across recordings'), findsNothing);
      expect(find.text('Search everything'), findsOneWidget, reason: 'the empty state stays');
      expect(tester.getTopLeft(card).dy, lessThan(tester.getTopLeft(find.text('Search everything')).dy));
      await tester.tap(card);
      expect(calls, ['new']);
      await close(tester, db);
    });

    testWidgets('with past questions and recent searches: card, then Your questions, then recent searches', (tester) async {
      final db = await withTranscript(tester);
      await tester.runAsync(() async {
        await db.insertLibraryThread(LibraryThreadsCompanion.insert(id: 'th', scope: '{"kind":"all"}'));
        await db.insertLibraryMessage(
            LibraryMessagesCompanion.insert(id: 'q1', threadId: 'th', role: 'user', content: 'x', model: 'gpt-6-luna'));
      });
      final calls = await body(tester, db, recent: ['dentist']);
      final history = find.text('Your questions across recordings');
      expect(card, findsOneWidget);
      expect(history, findsOneWidget);
      expect(find.text('RECENT SEARCHES'), findsOneWidget);
      expect(find.text('dentist'), findsOneWidget);
      expect(tester.getTopLeft(card).dy, lessThan(tester.getTopLeft(history).dy));
      expect(tester.getTopLeft(history).dy, lessThan(tester.getTopLeft(find.text('dentist')).dy));
      await tester.tap(card);
      await tester.tap(history);
      expect(calls, ['new', 'history']);
      await close(tester, db);
    });

    testWidgets('typing keeps the Ask row with the question, in the card\'s place (nothing moves)', (tester) async {
      final db = await withTranscript(tester);
      await body(tester, db);
      final emptyRect = tester.getRect(card);
      final calls = await body(tester, db, query: 'When is the dentist');
      final row = find.bySemanticsLabel('Ask holo: When is the dentist. Across all recordings, with sources');
      expect(row, findsOneWidget);
      expect(card, findsNothing);
      expect(tester.getRect(row), emptyRect, reason: 'same place and size');
      await tester.tap(row);
      expect(calls, ['across All recordings: When is the dentist']);
      await close(tester, db);
    });

    testWidgets('font 2.0: the card wraps without overflow', (tester) async {
      await loadAppFonts();
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(320 * 2.6, 2400);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      final db = await withTranscript(tester);
      await body(tester, db);
      expect(tester.takeException(), isNull);
      expect(card, findsOneWidget);
      expect(tester.getSize(card).height, greaterThanOrEqualTo(60));
      await close(tester, db);
    });

    testWidgets('the card opens a clean Ask page across all recordings, even after asking in a tag', (tester) async {
      final route = HoloRoutes.askAcross(scope: const LibraryScope.all().encode());
      expect(Uri.parse(route).path, '/ask');
      expect(Uri.parse(route).queryParameters.containsKey('q'), isFalse, reason: 'no question filled in');
      final db = await seed(tester);
      final container = ProviderContainer(
          overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => _now)]);
      addTearDown(container.dispose);
      Future<void> open(String? scope) async {
        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.fromMode(HoloThemeId.pastel),
            home: GlassToastsScope(
                controller: GlassToasts(), child: LibraryChatScreen(key: ValueKey(scope), scope: scope)),
          ),
        ));
        await _settle(tester);
      }

      await open(const LibraryScope.filters(tag: 'budget').encode());
      expect(container.read(libraryChatViewModelProvider).value!.scope.isAll, isFalse);
      // The card's route: /ask with the All scope and no question.
      await open(Uri.parse(route).queryParameters['scope']);
      expect(container.read(libraryChatViewModelProvider).value!.scope.isAll, isTrue);
      expect(container.read(libraryChatViewModelProvider).value!.activeThreadId, isNull);
      expect(find.text('Ask across all recordings'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
      expect(find.text('Tight.'), findsNothing, reason: 'no old conversation');
      expect(find.text('Past questions (3)', findRichText: true), findsOneWidget);
      await done(tester, db);
    });
  });
}
