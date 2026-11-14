// Ask across recordings (1.1.3): the "Look in" row's Folder ▾ and Tag ▾
// chips. A pick makes a filters scope that combines with the other
// ("Work · budget"); ✕ removes that part (nothing left = All); All and the
// days chips clear them; with only the Default folder / no tags the chip is
// hidden. The scope reaches everything a search filter scope does: only
// matching recordings are read or offered to the picking step, follow-ups
// keep them, and a saved thread reopens with its scope. Under the chips, a
// live line says what a new question searches ("Searches 9 recordings in
// Work"); with none it says what to do and Send is off. New question is a
// clean page with "Past questions (N)"; a conversation is pinned under
// "Read 4 of 12 recordings … · Follow-ups use these 4".
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/router/holo_routes.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/holo_icon.dart';
import 'package:holo/features/chat/screens/library_chat_screen.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/harness.dart' show loadAppFonts;
import 't1_fake_http.dart';

final _now = DateTime(2026, 11, 13, 10);

/// A transcript big enough (≈ 90k tokens) that the scope needs step 1.
final _huge = List.filled(72000, 'blah ').join();

Future<void> _add(AppDatabase db, String id, String title,
    {String folder = 'Default', List<String> tags = const [], String? fullText, DateTime? at}) async {
  await db.insertRecording(RecordingsCompanion.insert(
    id: id,
    title: title,
    audioFilePath: '/$id.m4a',
    folder: Value(folder),
    isTranscribed: const Value(true),
    createdAt: Value(at ?? DateTime(2026, 11, 10)),
  ));
  await db.insertTranscript(TranscriptsCompanion.insert(id: 't-$id', recordingId: id, fullText: fullText ?? '$title notes.'));
  await db.insertSegments([
    TranscriptSegmentsCompanion.insert(
        transcriptId: 't-$id', speakerId: 'Ann', speakerLabel: 'Ann', startMs: 0, endMs: 9000, segmentText: '$title notes.', orderIndex: 0),
  ]);
  if (tags.isNotEmpty) await db.insertTagsForRecording(id, tags);
}

/// Work today (Work, budget) · Old work (Work) · Home bills (Home, budget) ·
/// Trip (Default, travel).
Future<void> _library(AppDatabase db) async {
  await _add(db, 'w', 'Work today', folder: 'Work', tags: ['budget'], at: DateTime(2026, 11, 13, 8));
  await _add(db, 'old', 'Old work', folder: 'Work', at: DateTime(2026, 10, 1));
  await _add(db, 'h', 'Home bills', folder: 'Home', tags: ['budget'], at: DateTime(2026, 11, 7));
  await _add(db, 'trip', 'Trip', tags: ['travel'], at: DateTime(2026, 11, 2));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  group('LibraryScope.withFilters', () {
    test('a folder and a tag combine; null removes one; nothing left is All; days start empty', () {
      final work = const LibraryScope.all().withFilters(folder: 'Work');
      expect(work, const LibraryScope.filters(folder: 'Work'));
      final both = work.withFilters(tag: 'budget');
      expect(both.label, 'Work · budget');
      expect(both.chipLabel, 'Work · budget');
      expect(both.withFilters(folder: null), const LibraryScope.filters(tag: 'budget'));
      expect(both.withFilters(folder: null).withFilters(tag: null).kind, LibraryScopeKind.all);
      expect(const LibraryScope.days(7).withFilters(tag: 'travel'), const LibraryScope.filters(tag: 'travel'));
      const fromSearch = LibraryScope.filters(speaker: 'Ben');
      expect(fromSearch.withFilters(folder: 'Work'), const LibraryScope.filters(folder: 'Work', speaker: 'Ben'),
          reason: 'a speaker from search stays');
      expect(LibraryScope.decode(both.encode()), both);
    });
  });

  group('LibraryScope.coverage', () {
    test('each scope, singular and plural', () {
      expect(const LibraryScope.all().coverage(48), 'Searches all 48 recordings');
      expect(const LibraryScope.all().coverage(1), 'Searches 1 recording');
      expect(const LibraryScope.days(7).coverage(5), 'Searches 5 recordings from the last 7 days');
      expect(const LibraryScope.days(30).coverage(1), 'Searches 1 recording from the last 30 days');
      expect(const LibraryScope.filters(tag: 'budget').coverage(12), 'Searches 12 recordings tagged #budget');
      expect(const LibraryScope.filters(folder: 'Work').coverage(9), 'Searches 9 recordings in Work');
      expect(const LibraryScope.filters(folder: 'Work', tag: 'budget').coverage(4), 'Searches 4 recordings in Work tagged #budget');
      expect(const LibraryScope.filters(speaker: 'Ben').coverage(6), 'Searches 6 recordings with Ben');
      expect(const LibraryScope.filters(speaker: 'B').coverage(1), 'Searches 1 recording with Speaker B');
      expect(const LibraryScope.filters().coverage(3), 'Searches all 3 recordings', reason: 'no filter = all');
    });
    test('none: what to do instead', () {
      expect(const LibraryScope.filters(folder: 'Work', tag: 'travel').coverage(0),
          'No recordings in Work are tagged #travel. Remove a filter.');
      expect(const LibraryScope.filters(folder: 'Work').coverage(0), 'No recordings in Work. Remove a filter.');
      expect(const LibraryScope.filters(tag: 'travel').coverage(0), 'No recordings tagged #travel. Remove a filter.');
      expect(const LibraryScope.filters(folder: 'Work', speaker: 'Ben').coverage(0), 'No recordings in Work with Ben. Remove a filter.');
      expect(const LibraryScope.days(7).coverage(0), 'No recordings from the last 7 days.');
      expect(const LibraryScope.all().coverage(0), 'No transcribed recordings yet.');
    });
  });

  group('LibraryScope.readLine (pinned over a conversation)', () {
    test('some or all, each scope, singular, and gone', () {
      const budget = LibraryScope.filters(tag: 'budget');
      expect(budget.readLine(read: 4, of: 12, picked: true), 'Read 4 of 12 recordings tagged #budget · Follow-ups use these 4');
      expect(const LibraryScope.filters(folder: 'Work', tag: 'budget').readLine(read: 4, of: 4, picked: false),
          'Read all 4 recordings in Work tagged #budget · Follow-ups use these 4');
      expect(const LibraryScope.all().readLine(read: 5, of: 48, picked: true), 'Read 5 of 48 recordings · Follow-ups use these 5');
      expect(const LibraryScope.all().readLine(read: 3, of: 3, picked: false), 'Read all 3 recordings · Follow-ups use these 3');
      expect(const LibraryScope.days(7).readLine(read: 2, of: 2, picked: false),
          'Read all 2 recordings from the last 7 days · Follow-ups use these 2');
      expect(const LibraryScope.days(30).readLine(read: 1, of: 9, picked: true),
          'Read 1 of 9 recordings from the last 30 days · Follow-ups use this one');
      expect(const LibraryScope.filters(folder: 'Work').readLine(read: 1, of: 1, picked: false),
          'Read 1 recording in Work · Follow-ups use this one');
      expect(const LibraryScope.filters(speaker: 'Ben').readLine(read: 2, of: 6, picked: true),
          'Read 2 of 6 recordings with Ben · Follow-ups use these 2');
      expect(budget.readLine(read: 0, of: 3, picked: false), 'The recordings it read are gone · Ask a new question to search again');
      expect(budget.readParts(read: 4, of: 12, picked: true), (what: 'Read 4 of 12 recordings tagged #budget', followUps: 'Follow-ups use these 4'),
          reason: 'the two lines of the pinned bar');
    });
  });

  group('libraryTagCounts', () {
    test('only recordings Ask would read, within the base scope; every tag listed', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await _library(db);
      await db.insertRecording(RecordingsCompanion.insert(
          id: 'blank', title: 'Silent', audioFilePath: '/blank.m4a', folder: const Value('Work'), isTranscribed: const Value(true)));
      await db.insertTranscript(TranscriptsCompanion.insert(id: 't-blank', recordingId: 'blank', fullText: ' '));
      await db.insertTagsForRecording('blank', ['budget']);
      await db.insertRecording(RecordingsCompanion.insert(id: 'raw', title: 'Untranscribed', audioFilePath: '/raw.m4a'));
      await db.insertTagsForRecording('raw', ['budget']);
      expect(await libraryTagCounts(db, const LibraryScope.all(), now: _now), {'budget': 2, 'travel': 1});
      expect(await libraryTagCounts(db, const LibraryScope.filters(folder: 'Work'), now: _now), {'budget': 1, 'travel': 0});
    });
  });

  group('the answer reads only the folder / tag', () {
    final http = FakeHttp();
    late AppDatabase db;
    late ProviderContainer container;

    setUpAll(() => HttpOverrides.global = http);
    tearDownAll(() => HttpOverrides.global = null);

    setUp(() {
      SharedPreferences.setMockInitialValues({
        PrefKeys.dataUseConsent: true,
        PrefKeys.defaultChatModel: AppConstants.openAiTextModel,
      });
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
      KeyHealth.resetForTest();
      http.requests.clear();
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(overrides: [
        databaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => _now),
      ]);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    bool isStream(FakeRequestLog r) => r.json['stream'] == true;
    String system(FakeRequestLog r) => ((r.json['messages'] as List).first as Map)['content'] as String;
    void reply(String pickReply) => http.handler = (r) => isStream(r)
        ? FakeReply.sse(['Fine. [#1]'], promptTokens: 1000, completionTokens: 20)
        : FakeReply.json(200, {
            'choices': [
              {'message': {'content': pickReply}}
            ],
            'usage': {'prompt_tokens': 500, 'completion_tokens': 10},
          });

    Future<LibraryChatViewModel> open() async {
      container.listen(libraryChatViewModelProvider, (_, _) {});
      await container.read(libraryChatViewModelProvider.future);
      return container.read(libraryChatViewModelProvider.notifier);
    }

    test('Work · budget: one recording read, counted, kept for the follow-up', () async {
      await _library(db);
      reply('{"recordings": [1]}');
      final vm = await open();
      vm.startNewQuestion(const LibraryScope.all().withFilters(folder: 'Work').withFilters(tag: 'budget'));
      await vm.sendMessage('What about the budget?');

      final first = http.requests.where(isStream).single;
      expect(http.requests.where((r) => !isStream(r)), isEmpty, reason: 'small scope: no picking step');
      expect(system(first), contains('"Work today"'));
      for (final other in ['Old work', 'Home bills', 'Trip']) {
        expect(system(first), isNot(contains(other)));
      }
      var s = container.read(libraryChatViewModelProvider).requireValue;
      final thread = s.threads.single;
      expect(LibraryScope.decode(thread.scope), const LibraryScope.filters(folder: 'Work', tag: 'budget'));
      expect(thread.scopeCount, 1);
      expect(AppDatabase.decodeIdList(thread.recordingIds), ['w']);
      expect(s.messages.last.lookedIn, 1);

      await vm.sendMessage('And next month?');
      s = container.read(libraryChatViewModelProvider).requireValue;
      expect(s.threads, hasLength(1), reason: 'a follow-up stays in the thread');
      final second = http.requests.where(isStream).last;
      expect(system(second), contains('"Work today"'));
      expect(system(second), isNot(contains('Home bills')));
    });

    test('a big folder: the picking step only sees that folder’s recordings', () async {
      await _library(db);
      await _add(db, 'arch', 'Work archive', folder: 'Work', fullText: _huge);
      await _add(db, 'arch2', 'Home archive', folder: 'Home', fullText: _huge);
      reply('{"recordings": [1]}');
      final vm = await open();
      vm.startNewQuestion(const LibraryScope.filters(folder: 'Work'));
      await vm.sendMessage('What did we decide?');

      final pick = http.requests.where((r) => !isStream(r)).single;
      final index = ((pick.json['messages'] as List).last as Map)['content'] as String;
      expect(index, contains('"Work today"'));
      expect(index, contains('"Old work"'));
      expect(index, contains('"Work archive"'));
      for (final other in ['Home bills', 'Home archive', 'Trip']) {
        expect(index, isNot(contains(other)));
      }
      final thread = container.read(libraryChatViewModelProvider).requireValue.threads.single;
      expect(thread.scopeCount, 3);
      expect(thread.picked, isTrue);
    });
  });

  group('the Look in row', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({'data_use_consent': true, 'default_chat_model': 'gpt-6-luna'});
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
    });

    Future<AppDatabase> seed(WidgetTester tester,
        {bool library = true, String? threadScope, String threadIds = '["w"]', int threadCount = 1}) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await tester.runAsync(() async {
        if (library) {
          await _library(db);
        } else {
          await _add(db, 'only', 'Only one');
        }
        if (threadScope != null) {
          await db.insertLibraryThread(LibraryThreadsCompanion.insert(
              id: 'th', scope: threadScope, recordingIds: Value(threadIds), scopeCount: Value(threadCount),
              createdAt: Value(DateTime(2026, 11, 13, 9))));
          await db.insertLibraryMessage(LibraryMessagesCompanion.insert(
              id: 'q', threadId: 'th', role: 'user', content: 'Budget?', model: 'gpt-6-luna', createdAt: Value(DateTime(2026, 11, 13, 9))));
          await db.insertLibraryMessage(LibraryMessagesCompanion.insert(
              id: 'r',
              threadId: 'th',
              role: 'assistant',
              content: 'Tight.',
              model: 'gpt-6-luna',
              lookedIn: const Value(1),
              createdAt: Value(DateTime(2026, 11, 13, 9, 0, 5))));
        }
      });
      return db;
    }

    Future<void> pump(WidgetTester tester, AppDatabase db,
        {String? scope, bool past = false, HoloThemeId theme = HoloThemeId.pastel, double width = 1080 / 2.6}) async {
      tester.view.physicalSize = Size(width * 2.6, 2400);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      final router = GoRouter(initialLocation: '/ask', routes: [
        GoRoute(
          path: '/ask',
          builder: (_, _) => GlassToastsScope(controller: GlassToasts(), child: LibraryChatScreen(scope: scope, past: past)),
        ),
        GoRoute(path: '/transcript/:id', builder: (_, s) => Text('transcript ${s.pathParameters['id']}')),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => _now)],
        child: MaterialApp.router(theme: AppTheme.fromMode(theme), routerConfig: router),
      ));
      await _settle(tester);
    }

    Future<void> done(WidgetTester tester, AppDatabase db) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    }

    Finder label(String s) => find.bySemanticsLabel(s);
    bool isSelected(WidgetTester tester, String s) =>
        tester.getSemantics(label(s)).flagsCollection.isSelected == Tristate.isTrue;

    Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await _settle(tester);
    }

    testWidgets('pick a folder, then a tag: they combine; ✕ removes each part; nothing left is All', (tester) async {
      final db = await seed(tester);
      await pump(tester, db);
      expect(label('Look in: pick a folder'), findsOneWidget);
      expect(label('Look in: pick a tag'), findsOneWidget);
      expect(find.text('Folder'), findsOneWidget);
      expect(find.text('Tag'), findsOneWidget);
      expect(isSelected(tester, 'Look in: All recordings'), isTrue);

      await tapAndSettle(tester, label('Look in: pick a folder'));
      expect(find.text('Any folder'), findsOneWidget);
      for (final f in ['Default', 'Work', 'Home']) {
        expect(find.text(f), findsOneWidget, reason: 'the folder list, as search shows it');
      }
      await tapAndSettle(tester, find.text('Work'));
      expect(label('Look in folder: Work. Change folder'), findsOneWidget);
      expect(isSelected(tester, 'Look in folder: Work. Change folder'), isTrue);
      expect(isSelected(tester, 'Look in: All recordings'), isFalse);
      expect(find.text('Ask across Work'), findsOneWidget, reason: 'the composer hint');

      await tapAndSettle(tester, label('Look in: pick a tag'));
      expect(find.text('Any tag'), findsOneWidget);
      expect(find.text('budget'), findsOneWidget);
      expect(find.text('1 recording'), findsOneWidget, reason: 'budget within Work: what the line will say');
      expect(find.text('0 recordings'), findsOneWidget, reason: 'travel has none in Work');
      await tapAndSettle(tester, find.text('budget'));
      expect(find.text('Ask across Work · budget'), findsOneWidget);
      expect(label('Look in tag: budget. Change tag'), findsOneWidget);

      await tapAndSettle(tester, label('Remove folder Work'));
      expect(find.text('Ask across budget'), findsOneWidget);
      expect(label('Look in: pick a folder'), findsOneWidget);

      await tapAndSettle(tester, label('Remove tag budget'));
      expect(find.text('Ask across all recordings'), findsOneWidget);
      expect(isSelected(tester, 'Look in: All recordings'), isTrue);
      expect(tester.takeException(), isNull);
      await done(tester, db);
    });

    testWidgets('Last 7 days and All clear the folder / tag; Any folder removes it too', (tester) async {
      final db = await seed(tester);
      await pump(tester, db);
      await tapAndSettle(tester, label('Look in: pick a folder'));
      await tapAndSettle(tester, find.text('Home'));
      expect(find.text('Ask across Home'), findsOneWidget);

      await tapAndSettle(tester, label('Look in: Last 7 days'));
      expect(find.text('Ask about the last 7 days'), findsOneWidget);
      expect(label('Look in: pick a folder'), findsOneWidget, reason: 'the folder is cleared');
      expect(isSelected(tester, 'Look in: Last 7 days'), isTrue);

      await tapAndSettle(tester, label('Look in: pick a tag'));
      await tapAndSettle(tester, find.text('travel'));
      expect(find.text('Ask across travel'), findsOneWidget, reason: 'a pick after a days chip starts from no filter');
      expect(isSelected(tester, 'Look in: Last 7 days'), isFalse);
      await tapAndSettle(tester, label('Look in: All recordings'));
      expect(find.text('Ask across all recordings'), findsOneWidget);
      expect(label('Look in: pick a tag'), findsOneWidget);

      await tapAndSettle(tester, label('Look in: pick a folder'));
      await tapAndSettle(tester, find.text('Work'));
      await tapAndSettle(tester, label('Look in folder: Work. Change folder'));
      await tapAndSettle(tester, find.text('Any folder'));
      expect(find.text('Ask across all recordings'), findsOneWidget);
      await done(tester, db);
    });

    testWidgets('only the Default folder: Folder ▾ still shows and says how to make one; no tags hides Tag ▾', (tester) async {
      final db = await seed(tester, library: false);
      await pump(tester, db);
      expect(label('Look in: All recordings'), findsOneWidget);
      expect(label('Look in: Last 7 days'), findsOneWidget);
      expect(label('Look in: pick a tag'), findsNothing);
      await tapAndSettle(tester, label('Look in: pick a folder'));
      expect(find.text('You only have the Default folder. Make a folder on Home to ask only its recordings.'), findsOneWidget);
      expect(find.text('Default'), findsNothing, reason: 'no list');
      expect(find.text('Any folder'), findsNothing);
      await done(tester, db);
    });

    /// The pinned bar's two lines as one: "Read … · Follow-ups use …"
    /// (without the chevron and the no-break spaces).
    String readLine(WidgetTester tester) {
      String plain(String key) => tester
          .widget<Text>(find.byKey(ValueKey(key)))
          .textSpan!
          .toPlainText()
          .replaceAll('\uFFFC', '')
          .replaceAll('\u00A0', ' ')
          .trim();
      return '${plain('ask-read-line')} · ${plain('ask-read-follow')}';
    }

    testWidgets('a saved Work · budget thread: clean page first, then Past questions, then the conversation with its scope',
        (tester) async {
      final db = await seed(tester, threadScope: const LibraryScope.filters(folder: 'Work', tag: 'budget').encode());
      await pump(tester, db);
      expect(find.text('Budget?'), findsNothing, reason: 'opens on a clean page');
      expect(find.text('Past questions (1)', findRichText: true), findsOneWidget);
      await tapAndSettle(tester, label('Past questions, 1'));
      expect(find.text('Past questions'), findsOneWidget, reason: 'the title');
      expect(label('Budget?. Work · budget · Today'), findsOneWidget);
      await tapAndSettle(tester, label('Budget?. Work · budget · Today'));
      expect(find.text('Budget?'), findsOneWidget);
      expect(find.text('Tight.'), findsOneWidget);
      expect(readLine(tester), 'Read 1 recording in Work tagged #budget · Follow-ups use this one');
      expect(find.text('Ask a follow-up'), findsOneWidget);
      await tapAndSettle(tester, find.text('New question'));
      expect(find.text('Budget?'), findsNothing);
      expect(label('Look in: pick a folder'), findsOneWidget);
      await done(tester, db);
    });

    testWidgets('search\'s "Your questions" opens Past questions: newest first; a row opens it; Back returns to the list',
        (tester) async {
      expect(HoloRoutes.askAcross(past: true), '/ask?view=past');
      final db = await seed(tester);
      await tester.runAsync(() async {
        Future<void> msg(String id, String th, String role, String text, DateTime at) => db.insertLibraryMessage(
            LibraryMessagesCompanion.insert(id: id, threadId: th, role: role, content: text, model: 'gpt-6-luna', createdAt: Value(at)));
        await db.insertLibraryThread(LibraryThreadsCompanion.insert(
            id: 'old', scope: const LibraryScope.all().encode(), recordingIds: const Value('["w","h"]'), scopeCount: const Value(2),
            createdAt: Value(DateTime(2026, 11, 10, 9))));
        await db.insertLibraryThread(LibraryThreadsCompanion.insert(
            id: 'new', scope: const LibraryScope.filters(folder: 'Work').encode(), recordingIds: const Value('["w"]'),
            scopeCount: const Value(2), picked: const Value(true), createdAt: Value(DateTime(2026, 11, 13, 9))));
        await msg('o1', 'old', 'user', 'Old question?', DateTime(2026, 11, 10, 9));
        await msg('o2', 'old', 'assistant', 'Old answer.', DateTime(2026, 11, 10, 9, 0, 5));
        await msg('o3', 'old', 'user', 'And then?', DateTime(2026, 11, 10, 9, 1));
        await msg('o4', 'old', 'assistant', 'Then more.', DateTime(2026, 11, 10, 9, 1, 5));
        await msg('n1', 'new', 'user', 'Newest question?', DateTime(2026, 11, 13, 9));
        await msg('n2', 'new', 'assistant', 'Newest answer.', DateTime(2026, 11, 13, 9, 0, 5));
      });
      await pump(tester, db, past: true);
      expect(find.text('Past questions'), findsOneWidget);
      expect(find.byType(TextField), findsNothing, reason: 'a list, no composer');
      final newest = label('Newest question?. Work · Today');
      final older = label('Old question?. All recordings · Nov 10 · 2 questions');
      expect(newest, findsOneWidget);
      expect(older, findsOneWidget);
      expect(tester.getTopLeft(newest).dy, lessThan(tester.getTopLeft(older).dy), reason: 'newest first');
      expect(find.text('Old answer.'), findsNothing);

      await tapAndSettle(tester, older);
      expect(find.text('Old answer.'), findsOneWidget);
      expect(find.text('Then more.'), findsOneWidget);
      expect(find.text('Newest answer.'), findsNothing, reason: 'only this conversation');
      expect(readLine(tester), 'Read all 2 recordings · Follow-ups use these 2');
      await tapAndSettle(tester, label('Back'));
      expect(older, findsOneWidget, reason: 'Back from a conversation opened here: the list again');
      await tapAndSettle(tester, newest);
      expect(readLine(tester), 'Read 1 of 2 recordings in Work · Follow-ups use this one');
      await done(tester, db);
    });

    testWidgets('from search: its folder, tag and speaker each show as a chip; the speaker can be removed and added back',
        (tester) async {
      final db = await seed(tester);
      await pump(tester, db, scope: const LibraryScope.filters(folder: 'Work', tag: 'budget', speaker: 'Ann').encode());
      expect(find.text('Ask across Work · budget · Ann'), findsOneWidget);
      expect(label('Look in folder: Work. Change folder'), findsOneWidget);
      expect(label('Look in tag: budget. Change tag'), findsOneWidget);
      expect(label('Look in: said by Ann. Remove'), findsOneWidget);
      await tapAndSettle(tester, label('Look in: said by Ann. Remove'));
      expect(find.text('Ask across Work · budget'), findsOneWidget);
      await tapAndSettle(tester, label('Look in: said by Ann'));
      expect(find.text('Ask across Work · budget · Ann'), findsOneWidget);
      await done(tester, db);
    });

    String coverage(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('ask-scope-coverage'))).textSpan!.toPlainText();

    testWidgets('the coverage line: each pick, singular, none (Send off), blank transcripts not counted', (tester) async {
      final db = await seed(tester);
      await tester.runAsync(() async {
        // Transcribed but blank: Ask never reads it, so it isn't counted.
        await db.insertRecording(RecordingsCompanion.insert(
            id: 'blank', title: 'Silent', audioFilePath: '/blank.m4a', folder: const Value('Work'), isTranscribed: const Value(true)));
        await db.insertTranscript(TranscriptsCompanion.insert(id: 't-blank', recordingId: 'blank', fullText: '   '));
      });
      await pump(tester, db);
      expect(coverage(tester), 'Searches all 4 recordings');

      await tapAndSettle(tester, label('Look in: pick a folder'));
      await tapAndSettle(tester, find.text('Work'));
      expect(coverage(tester), 'Searches 2 recordings in Work');
      await tapAndSettle(tester, label('Look in: pick a tag'));
      await tapAndSettle(tester, find.text('budget'));
      expect(coverage(tester), 'Searches 1 recording in Work tagged #budget');
      await tapAndSettle(tester, label('Look in tag: budget. Change tag'));
      await tapAndSettle(tester, find.text('travel'));
      expect(coverage(tester), 'No recordings in Work are tagged #travel. Remove a filter.');

      await tester.enterText(find.byType(TextField), 'Any plans?');
      await tester.pump();
      final send = find.bySemanticsLabel('Send');
      expect(tester.getSemantics(send).flagsCollection.isEnabled, Tristate.isFalse, reason: 'nothing to ask about');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await _settle(tester);
      expect(find.widgetWithText(TextField, 'Any plans?'), findsOneWidget, reason: 'not sent, text kept');

      await tapAndSettle(tester, label('Remove folder Work'));
      expect(coverage(tester), 'Searches 1 recording tagged #travel');
      expect(tester.getSemantics(send).flagsCollection.isEnabled, Tristate.isTrue);
      await tapAndSettle(tester, label('Look in: Last 7 days'));
      expect(coverage(tester), 'Searches 2 recordings from the last 7 days', reason: 'Work today (Nov 13), Home bills (Nov 7)');
      await done(tester, db);
    });

    testWidgets('live: a new or deleted recording changes the count; only a chip pick is read out', (tester) async {
      final events = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (m) async {
        events.add(m as Map<Object?, Object?>);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, null));
      List<String> announced() => [
            for (final e in events)
              if (e['type'] == 'announce') (e['data']! as Map)['message'] as String,
          ];

      final db = await seed(tester);
      await pump(tester, db);
      expect(announced(), isEmpty, reason: 'not on open');
      await tapAndSettle(tester, label('Look in: pick a folder'));
      await tapAndSettle(tester, find.text('Work'));
      expect(coverage(tester), 'Searches 2 recordings in Work');
      expect(announced(), ['Searches 2 recordings in Work']);

      // One drift write per runAsync while streams are open (more can hang).
      await tester.runAsync(() => db.insertRecording(RecordingsCompanion.insert(
          id: 'new', title: 'New work', audioFilePath: '/new.m4a', folder: const Value('Work'), isTranscribed: const Value(true))));
      await _settle(tester);
      expect(coverage(tester), 'Searches 2 recordings in Work', reason: 'no transcript text yet');
      await tester.runAsync(() => db.insertTranscript(TranscriptsCompanion.insert(id: 't-new', recordingId: 'new', fullText: 'New work notes.')));
      await _settle(tester);
      expect(coverage(tester), 'Searches 3 recordings in Work');
      await tester.runAsync(() => (db.delete(db.recordings)..where((t) => t.id.equals('w'))).go());
      await _settle(tester);
      expect(coverage(tester), 'Searches 2 recordings in Work');
      await tester.runAsync(() => (db.delete(db.recordings)..where((t) => t.id.equals('old'))).go());
      await _settle(tester);
      expect(coverage(tester), 'Searches 1 recording in Work');
      expect(announced(), ['Searches 2 recordings in Work'], reason: 'count changes are not read out');
      await tester.pump(const Duration(seconds: 5));
      await done(tester, db);
    });

    // Store render 1.1.3: beside New question the line wrapped to three
    // lines, the chevron mid-text and a lone "3" on the last line.
    testWidgets('the pinned bar at 320 / 412 dp, font 1.0 / 2.0, light / dark: two clean lines, the chevron last, the count kept',
        (tester) async {
      await loadAppFonts();
      Rect charBox(RenderParagraph p, int i) {
        final b = p.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1)).first.toRect();
        return b.shift(p.localToGlobal(Offset.zero));
      }

      // The last two words ("these 3", "search again") on one line.
      void keptTogether(Finder f, String what) {
        final p = tester.renderObject<RenderParagraph>(f);
        final text = p.text.toPlainText();
        final nb = text.lastIndexOf('\u00A0');
        expect(nb, greaterThan(0), reason: '$what: a no-break space before the last word');
        expect(charBox(p, nb - 1).top, charBox(p, text.length - 1).top, reason: '$what: the last two words on one line');
      }

      for (final gone in [false, true]) {
        for (final width in [320.0, 412.0]) {
          for (final scale in [1.0, 2.0]) {
            for (final theme in [HoloThemeId.pastel, HoloThemeId.midnight]) {
              final at = '${gone ? 'gone' : 'budget'} ${width.round()} dp, font $scale, ${theme.name}';
              tester.platformDispatcher.textScaleFactorTestValue = scale;
              addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
              final db = await seed(tester,
                  threadScope: const LibraryScope.filters(tag: 'budget').encode(),
                  threadIds: gone ? '[]' : '["w","h","trip"]',
                  threadCount: 3);
              await pump(tester, db, theme: theme, width: width);
              await tapAndSettle(tester, label('Past questions, 1'));
              await tapAndSettle(tester, find.text('Budget?'));
              expect(tester.takeException(), isNull, reason: at);

              final line = find.byKey(const ValueKey('ask-read-line'));
              final follow = find.byKey(const ValueKey('ask-read-follow'));
              final lineRect = tester.getRect(line);
              final newQ = tester.getRect(find.bySemanticsLabel('New question'));
              expect(newQ.height, greaterThanOrEqualTo(44), reason: at);
              expect(newQ.top, greaterThanOrEqualTo(lineRect.bottom - .5), reason: '$at: New question is not beside line 1');
              expect(tester.getRect(follow).top, greaterThanOrEqualTo(lineRect.bottom - .5), reason: '$at: line 2 under line 1');
              keptTogether(follow, at);

              if (gone) {
                expect(readLine(tester), 'The recordings it read are gone · Ask a new question to search again', reason: at);
                expect(find.descendant(of: line, matching: find.byType(HoloIcon)), findsNothing, reason: '$at: nothing to show');
              } else {
                expect(readLine(tester), 'Read all 3 recordings tagged #budget · Follow-ups use these 3', reason: at);
                final row = tester.getRect(label('Read all 3 recordings tagged #budget · Follow-ups use these 3. Show the recordings it read'));
                expect(row.height, greaterThanOrEqualTo(44), reason: '$at: line 1 is a 44 dp target');
                // The chevron sits right after the last letter, on its line.
                final p = tester.renderObject<RenderParagraph>(line);
                final last = charBox(p, 'Read all 3 recordings tagged #budget'.length - 1);
                final chev = tester.getRect(find.descendant(of: line, matching: find.byType(HoloIcon)));
                expect(chev.left, greaterThanOrEqualTo(last.right - .5), reason: '$at: the chevron after the text');
                expect(chev.center.dy, inInclusiveRange(last.top, last.bottom), reason: '$at: the chevron on the last line');
              }
              if (!gone && scale == 1.0 && width == 412) {
                expect(tester.getRect(line).height, lessThan(32), reason: '$at: line 1 on one line');
                expect((newQ.center.dy - tester.getRect(follow).center.dy).abs(), lessThan(2),
                    reason: '$at: New question beside line 2');
              }
              await done(tester, db);
            }
          }
        }
      }
    });

    testWidgets('44 dp targets; font 2.0 and a dark theme: no overflow, the row scrolls', (tester) async {
      await loadAppFonts();
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final db = await seed(tester);
      await pump(tester, db, theme: HoloThemeId.midnight, scope: const LibraryScope.filters(folder: 'Work', tag: 'budget').encode());
      for (final s in ['Look in folder: Work. Change folder', 'Remove folder Work', 'Look in tag: budget. Change tag', 'Remove tag budget']) {
        final size = tester.getSize(label(s));
        expect(size.height, greaterThanOrEqualTo(44), reason: s);
        expect(size.width, greaterThanOrEqualTo(44), reason: s);
      }
      // QA r7: the label part and its ✕ are one height (no step at font 2.0).
      expect(tester.getSize(label('Remove folder Work')).height, tester.getSize(label('Look in folder: Work. Change folder')).height);
      expect(tester.getSize(label('Remove tag budget')).height, tester.getSize(label('Look in tag: budget. Change tag')).height);
      expect(tester.renderObject<RenderParagraph>(find.text('Work')).didExceedMaxLines, isFalse);
      expect(find.text('Searches 1 recording in Work tagged #budget', findRichText: true), findsOneWidget);
      await tapAndSettle(tester, label('Look in tag: budget. Change tag'));
      await tapAndSettle(tester, find.text('travel'));
      final hint = find.text('No recordings in Work are tagged #travel. Remove a filter.', findRichText: true);
      expect(tester.renderObject<RenderParagraph>(hint).didExceedMaxLines, isFalse, reason: 'wraps at font 2.0');
      expect(tester.getSize(hint).width, lessThanOrEqualTo(1080 / 2.6));
      await tapAndSettle(tester, label('Look in: Last 30 days'));
      expect(isSelected(tester, 'Look in: Last 30 days'), isTrue, reason: 'reached by scrolling the row');
      expect(tester.takeException(), isNull);
      await done(tester, db);
    });
  });
}
