// Search's Ask carries the search filters (2026-11-14): with a Folder, Tag
// or Speaker filter the Ask row looks in them ("Across recordings tagged
// #budget, with sources"), live as they change; a scope chip tapped wins
// until the filters change; clearing them goes back to All. The empty-box
// "Ask holo" card shows with filters too and opens the Ask page with them
// set. Tapping "Ask holo: “…”" sends the question at once with the Ask
// page's model, exactly once; when it can't (no key, nothing in scope,
// offline) it waits in the composer with the reason.
import 'dart:async';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/chat/screens/library_chat_screen.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/chat/widgets/chat_composer.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:holo/features/library/services/folder_service.dart' show folderProvider;
import 'package:shared_preferences/shared_preferences.dart';

import 'c3_helpers.dart';

final _now = DateTime(2026, 11, 14, 9);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Two transcribed recordings: "Budget review" (folder Work, tag budget,
/// Megan speaks) and "Dentist" (Default, tag health, Jake).
Future<AppDatabase> _seed(WidgetTester tester) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await tester.runAsync(() async {
    for (final (id, title, folder, tag, speaker, text) in [
      ('a', 'Budget review', 'Work', 'budget', 'Megan', 'The budget is tight this quarter.'),
      ('b', 'Dentist', 'Default', 'health', 'Jake', 'The dentist is Tuesday at nine.'),
    ]) {
      await db.insertRecording(RecordingsCompanion.insert(
          id: id,
          title: title,
          audioFilePath: '/$id.m4a',
          folder: Value(folder),
          isTranscribed: const Value(true),
          createdAt: Value(DateTime(2026, 11, 12))));
      await db.insertTranscript(TranscriptsCompanion.insert(id: 't$id', recordingId: id, fullText: text));
      await db.insertSegments([
        TranscriptSegmentsCompanion.insert(
            transcriptId: 't$id', speakerId: speaker, speakerLabel: speaker, startMs: 0, endMs: 9000, segmentText: text, orderIndex: 0),
      ]);
      await db.insertTagsForRecording(id, [tag]);
    }
  });
  return db;
}

Future<void> _done(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
  await tester.runAsync(db.close);
}

/// Records each answer it is asked to stream and streams a short one.
class _FakeChat extends ChatService {
  final asked = <String>[];
  final models = <String>[];

  @override
  Stream<String> sendMessageStream(
    String message,
    String transcriptContext,
    List<Map<String, String>> history, {
    required String model,
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? summary,
    bool citations = false,
    String? system,
    void Function(int inputTokens, int outputTokens)? onUsage,
    void Function(String model)? onBilledModel,
  }) {
    asked.add(message);
    models.add(model);
    return Stream.fromIterable(['The budget is tight. [#1]']);
  }
}

class _Offline implements ConnectivitySource {
  @override
  Future<bool> isOnline() async => false;
  @override
  Stream<bool> get onlineChanges => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() {
    SharedPreferences.setMockInitialValues({'data_use_consent': true, 'default_chat_model': 'gpt-6-luna'});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
    RecentSearches.debugResetSession();
  });

  group('search: the Ask row and card follow the filters', () {
    final recs = [
      for (final (id, title, folder) in [('a', 'Budget review', 'Work'), ('b', 'Dentist', 'Default')])
        Recording(
          id: id,
          title: title,
          folder: folder,
          audioFilePath: '/$id.m4a',
          durationMs: 60000,
          fileSize: 1,
          isTranscribed: true,
          createdAt: DateTime(2026, 11, 12),
          jobStatus: JobStatus.idle,
        ),
    ];

    Future<List<(String, LibraryScope)>> body(WidgetTester tester, AppDatabase db, {String query = 'When is it'}) async {
      final calls = <(String, LibraryScope)>[];
      await tester.pumpWidget(c3App(
        // Home keeps the folders and tag counts live; the sheets read them.
        Consumer(builder: (_, ref, child) {
          ref.watch(tagCountsProvider);
          ref.watch(folderProvider);
          return child!;
        }, child: HomeSearchBody(
          query: query,
          recordings: recs,
          onPickRecent: (_) {},
          onOpenRecording: (_) {},
          onOpenLine: (_, _, _) {},
          onAsk: (_, _) {},
          onAskAcross: (q, scope) => calls.add((q, scope)),
          onAskNew: (scope) => calls.add(('new', scope)),
        )),
        overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => _now)],
      ));
      await _settle(tester);
      return calls;
    }

    /// Search's filter chip [chip] ("Folder", "Speaker", "Tag") › [value].
    Future<void> pick(WidgetTester tester, String chip, String value) async {
      await tester.tap(find.bySemanticsLabel(RegExp('^$chip(:.*)?\$')));
      await _settle(tester);
      await tester.tap(find.text(value).last);
      await _settle(tester);
    }

    Finder line(String s) => find.text('$s, with sources');
    Finder askRow(String across) => find.bySemanticsLabel('Ask holo: When is it. $across, with sources');

    testWidgets('a Tag filter carries over, live; clearing the filters goes back to All', (tester) async {
      final db = await _seed(tester);
      final calls = await body(tester, db);
      expect(line('Across all recordings'), findsOneWidget, reason: 'no filters: All');

      await pick(tester, 'Tag', 'budget');
      expect(line('Across recordings tagged #budget'), findsOneWidget);
      final chip = tester.getSemantics(find.bySemanticsLabel('Look in: budget'));
      expect(chip.flagsCollection.isSelected.toString(), contains('isTrue'), reason: 'the filter chip is selected');
      await tester.tap(askRow('Across recordings tagged #budget'));
      expect(calls.single.$1, 'When is it');
      expect(calls.single.$2, const LibraryScope.filters(tag: 'budget'));

      await pick(tester, 'Tag', 'health');
      expect(line('Across recordings tagged #health'), findsOneWidget, reason: 'live as the filter changes');
      expect(line('Across recordings tagged #budget'), findsNothing);

      // The chip row's Clear (the empty state below has one too).
      await tester.tap(find.bySemanticsLabel('Clear filters').first);
      await _settle(tester);
      expect(line('Across all recordings'), findsOneWidget);
      await tester.tap(askRow('Across all recordings'));
      expect(calls.last.$2, const LibraryScope.all());
      await _done(tester, db);
    });

    testWidgets('Folder and Speaker filters carry over and combine', (tester) async {
      final db = await _seed(tester);
      final calls = await body(tester, db);
      await pick(tester, 'Folder', 'Work');
      expect(line('Across recordings in Work'), findsOneWidget);
      await pick(tester, 'Speaker', 'Megan');
      expect(line('Across recordings in Work with Megan'), findsOneWidget);
      await tester.tap(askRow('Across recordings in Work with Megan'));
      expect(calls.single.$2, const LibraryScope.filters(folder: 'Work', speaker: 'Megan'));
      await _done(tester, db);
    });

    testWidgets('a scope chip tapped wins until the filters change', (tester) async {
      final db = await _seed(tester);
      final calls = await body(tester, db);
      await pick(tester, 'Tag', 'budget');
      await tester.tap(find.bySemanticsLabel('Look in: All recordings'));
      await tester.pump();
      expect(line('Across all recordings'), findsOneWidget, reason: 'the user chose All');
      await tester.tap(askRow('Across all recordings'));
      await tester.tap(find.bySemanticsLabel('Look in: Last 7 days'));
      await tester.pump();
      expect(line('Across the last 7 days'), findsOneWidget);
      await tester.tap(askRow('Across the last 7 days'));
      expect([for (final c in calls) c.$2], [const LibraryScope.all(), const LibraryScope.days(7)]);

      await pick(tester, 'Tag', 'health');
      expect(line('Across recordings tagged #health'), findsOneWidget, reason: 'a new filter: the row follows it again');
      await _done(tester, db);
    });

    testWidgets('nothing typed: the Ask holo card shows with filters, says where, and opens with them', (tester) async {
      final db = await _seed(tester);
      final calls = await body(tester, db, query: '');
      final all = find.bySemanticsLabel('Ask holo. Across all recordings, with sources');
      expect(all, findsOneWidget);
      await tester.tap(all);

      await pick(tester, 'Tag', 'budget');
      final tagged = find.bySemanticsLabel('Ask holo. Across recordings tagged #budget, with sources');
      expect(tagged, findsOneWidget);
      expect(find.text('Ask holo'), findsOneWidget);
      expect(find.text('1 recording'), findsOneWidget, reason: 'the filtered list stays under it');
      await tester.tap(tagged);
      await pick(tester, 'Speaker', 'Megan');
      await tester.tap(find.bySemanticsLabel('Ask holo. Across recordings tagged #budget with Megan, with sources'));
      expect(calls, [
        ('new', const LibraryScope.all()),
        ('new', const LibraryScope.filters(tag: 'budget')),
        ('new', const LibraryScope.filters(tag: 'budget', speaker: 'Megan')),
      ]);
      await _done(tester, db);
    });
  });

  group('the Ask page: sent at once from search', () {
    late GoRouter router;
    late _FakeChat chat;

    Future<void> pump(WidgetTester tester, AppDatabase db,
        {String? ask, LibraryScope scope = const LibraryScope.all(), bool send = true, List<Override> extra = const []}) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      chat = _FakeChat();
      router = GoRouter(initialLocation: '/', routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(
          path: HoloRoutes.askAcrossPath,
          builder: (_, s) => LibraryChatScreen(
            ask: s.uri.queryParameters['q'],
            scope: s.uri.queryParameters['scope'],
            send: s.uri.queryParameters['send'] == '1',
          ),
        ),
        GoRoute(path: '/transcript/:id', builder: (_, s) => Text('transcript ${s.pathParameters['id']}')),
        GoRoute(path: '/settings/:page', builder: (_, s) => Text('settings ${s.pathParameters['page']}')),
      ]);
      final toasts = GlassToasts();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => _now),
          libraryChatServiceProvider.overrideWithValue(chat),
          ...extra,
        ],
        child: MaterialApp.router(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          routerConfig: router,
          builder: (context, child) => ToastHost(controller: toasts, child: child!),
        ),
      ));
      // Search pushes the Ask page over Home.
      unawaited(router.push(HoloRoutes.askAcross(ask: ask, scope: scope.encode(), send: send)));
      await _settle(tester);
    }

    String composer(WidgetTester tester) => tester
        .widget<EditableText>(find.descendant(of: find.byType(ChatComposer), matching: find.byType(EditableText)))
        .controller
        .text;
    Future<List<String>> questions(WidgetTester tester, AppDatabase db) async => [
          for (final m in (await tester.runAsync(db.getLibraryMessages))!)
            if (m.role == 'user') m.content,
        ];

    testWidgets('it sends once with the default model; rebuilds, another page and Back never send again', (tester) async {
      final db = await _seed(tester);
      const q = 'What about the budget?';
      await pump(tester, db, ask: q, scope: const LibraryScope.filters(tag: 'budget'));
      expect(chat.asked, [q], reason: 'sent without pressing Send');
      expect(chat.models, ['gpt-6-luna'], reason: 'the Ask page\'s (default) model');
      expect(await questions(tester, db), [q]);
      expect(find.textContaining('The budget is tight', findRichText: true), findsWidgets, reason: 'the answer is in');
      final read = tester.widget<Text>(find.byKey(const ValueKey('ask-read-line'))).textSpan!.toPlainText();
      expect(read.replaceAll('\u00A0', ' '), startsWith('Read 1 recording tagged #budget'), reason: 'in the scope from search');
      expect(composer(tester), isEmpty, reason: 'nothing left to send again');

      // A rebuild of the whole tree.
      router.refresh();
      await _settle(tester);
      // Another page on top, then back.
      unawaited(router.push('/transcript/a'));
      await _settle(tester);
      router.pop();
      await _settle(tester);
      // New question: the clean page, nothing in the box.
      await tester.tap(find.text('New question'));
      await _settle(tester);
      expect(find.text('Ask across recordings'), findsOneWidget);
      expect(composer(tester), isEmpty);
      // Back to search (here Home).
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('home'), findsOneWidget);
      expect(chat.asked, [q], reason: 'still once');
      expect(await questions(tester, db), [q]);
      await _done(tester, db);
    });

    testWidgets('without send (other entry points) the question only fills the box', (tester) async {
      final db = await _seed(tester);
      await pump(tester, db, ask: 'Anything new?', send: false);
      expect(composer(tester), 'Anything new?');
      expect(chat.asked, isEmpty);
      expect(await questions(tester, db), isEmpty);
      await _done(tester, db);
    });

    testWidgets('no key for the model: the question waits in the box, with Add key', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final db = await _seed(tester);
      await pump(tester, db, ask: 'What about the budget?');
      expect(chat.asked, isEmpty);
      expect(await questions(tester, db), isEmpty, reason: 'nothing saved');
      expect(composer(tester), 'What about the budget?');
      expect(find.text('No OpenAI key yet'), findsOneWidget);
      expect(find.text('Add one in Settings › API keys, then tap Send.'), findsOneWidget);
      await tester.tap(find.text('Add key'));
      await _settle(tester);
      expect(find.text('settings keys'), findsOneWidget);
      await _done(tester, db);
    });

    testWidgets('nothing in scope: it waits in the box; the line says why and Send is off', (tester) async {
      final db = await _seed(tester);
      await pump(tester, db, ask: 'Any trips?', scope: const LibraryScope.filters(tag: 'travel'));
      expect(chat.asked, isEmpty);
      expect(composer(tester), 'Any trips?');
      expect(find.text('No recordings tagged #travel. Remove a filter.'), findsOneWidget);
      await _done(tester, db);
    });

    testWidgets('offline: it waits in the box with No connection', (tester) async {
      final db = await _seed(tester);
      await pump(tester, db, ask: 'What about the budget?', extra: [connectivitySourceProvider.overrideWithValue(_Offline())]);
      expect(chat.asked, isEmpty);
      expect(composer(tester), 'What about the budget?');
      expect(find.text('No connection'), findsOneWidget);
      expect(find.text('Check your connection, then tap Send.'), findsOneWidget);
      await _done(tester, db);
    });

    testWidgets('from the card: the Ask page opens clean with the Tag and Speaker chips set', (tester) async {
      final db = await _seed(tester);
      await pump(tester, db, scope: const LibraryScope.filters(tag: 'budget', speaker: 'Megan'), send: false);
      expect(find.bySemanticsLabel('Look in tag: budget. Change tag'), findsOneWidget);
      expect(find.bySemanticsLabel('Look in: said by Megan. Remove'), findsOneWidget);
      expect(find.text('Searches 1 recording tagged #budget with Megan'), findsOneWidget);
      expect(composer(tester), isEmpty);
      expect(chat.asked, isEmpty);
      await _done(tester, db);
    });
  });
}
