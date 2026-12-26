// Ask across recordings (1.1.3): the two-step flow. Step 1 sends a compact
// index and gets up to 5 recording numbers back; step 2 sends those
// transcripts as one citable text with continuous [#n] handles. A scope
// under ~80k tokens skips step 1. Follow-ups reuse the picks. No request
// without consent, a known model and its key.

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/gist_style.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/features/chat/providers/gist_backfill_provider.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/services/library_ask.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/chat/view_models/library_chat_view_model.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/library/services/folder_service.dart';

import 'support/fake_http.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';

final _now = DateTime(2026, 11, 13, 10);

Future<void> addRecording(
  AppDatabase db,
  String id,
  String title, {
  required DateTime at,
  String folder = 'Default',
  List<(String speaker, String text)> lines = const [],
  String? fullText,
  String? summary,
  String? gist,
  List<String> tags = const [],
  int durationMs = 600000,
}) async {
  await seedRecording(db, id,
      title: title, durationMs: durationMs, folder: folder, transcribed: true, createdAt: at);
  await db.insertTranscript(TranscriptsCompanion.insert(
    id: 't-$id',
    recordingId: id,
    fullText: fullText ?? lines.map((l) => l.$2).join(' '),
    summary: Value(summary),
    gist: Value(gist),
  ));
  await db.insertSegments([
    for (var i = 0; i < lines.length; i++)
      TranscriptSegmentsCompanion.insert(
        transcriptId: 't-$id',
        speakerId: lines[i].$1,
        speakerLabel: lines[i].$1,
        startMs: i * 15000,
        endMs: i * 15000 + 10000,
        segmentText: lines[i].$2,
        orderIndex: i,
      ),
  ]);
  if (tags.isNotEmpty) await db.insertTagsForRecording(id, tags);
}

/// A transcript big enough (≈ 90k tokens) that the scope needs step 1.
final _huge = List.filled(72000, 'blah ').join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late ProviderContainer container;

  void prefs({bool consent = true, String model = AppConstants.openAiTextModel}) {
    SharedPreferences.setMockInitialValues({
      PrefKeys.dataUseConsent: consent,
      PrefKeys.defaultChatModel: model,
    });
  }

  setUp(() {
    prefs();
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test-openai'});
    KeyHealth.resetForTest();
    http.reset();
    db = memoryDb();
    container = dbContainer(db, [
      clockProvider.overrideWithValue(() => _now),
    ]);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<LibraryChatViewModel> open() async {
    container.listen(libraryChatViewModelProvider, (_, _) {});
    await container.read(libraryChatViewModelProvider.future);
    return container.read(libraryChatViewModelProvider.notifier);
  }

  LibraryChatState state() => container.read(libraryChatViewModelProvider).requireValue;

  bool isStream(FakeRequestLog r) => r.json['stream'] == true;
  List<FakeRequestLog> picks() => http.requests.where((r) => !isStream(r)).toList();
  List<FakeRequestLog> answers() => http.requests.where(isStream).toList();
  String systemOf(FakeRequestLog r) =>
      ((r.json['messages'] as List).first as Map)['content'] as String;

  /// Step 1 answers [pickReply]; step 2 streams [answer].
  void reply({String pickReply = '{"recordings": [1]}', List<String> answer = const ['Fine. [#1]']}) {
    http.handler = (r) => isStream(r)
        ? FakeReply.sse(answer, promptTokens: 1000, completionTokens: 20)
        : FakeReply.json(200, {
            'choices': [
              {'message': {'content': pickReply}}
            ],
            'usage': {'prompt_tokens': 500, 'completion_tokens': 10},
          });
  }

  test('two questions sent at the same moment: one conversation, one answer; the next one goes out', () async {
    await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'Hi.')]);
    reply();
    final vm = await open();
    await Future.wait([vm.sendMessage('What was said?'), vm.sendMessage('What was said?')]);
    expect(http.requests, hasLength(1));
    expect(state().threads, hasLength(1));
    expect(state().messages.map((m) => m.role), ['user', 'assistant']);
    await vm.sendMessage('And then?');
    expect(http.requests, hasLength(2));
  });

  group('index (step 1)', () {
    test('keywords: lower case, no stop words or short words, at most 8', () {
      expect(LibraryAsk.keywords('When did Ann talk about the BUDGET, and the budget again?'), ['ann', 'budget', 'again']);
      expect(LibraryAsk.keywords('歯医者 は いつ'), ['歯医者', 'いつ']);
      expect(LibraryAsk.keywords('one two three four five six seven eight nine ten eleven').length, 8);
    });

    test('one line per recording: title, date, length, folder, tags, speakers, gist, overview, keyword hits', () async {
      await addRecording(db, 'a', 'Weekly sync',
          at: DateTime(2026, 11, 7, 9),
          folder: 'Work',
          tags: ['meeting', 'budget'],
          summary: '**Budget review** for Q4.\nMore detail.',
          gist: 'Q4 budget is tight',
          lines: [('Ann', 'The budget is tight.'), ('B', 'Budget again.'), ('Ann', 'Lunch?')]);
      await addRecording(db, 'b', 'Dentist call', at: DateTime(2026, 11, 3), gist: 'Booking a dentist appointment.',
          lines: [('A', 'Tuesday at nine works.')]);
      await addRecording(db, 'c', 'Untold', at: DateTime(2026, 11, 1), lines: [('A', 'Nothing much.')]);

      final scoped = await resolveLibraryScope(db, const LibraryScope.all(), now: _now);
      final index = await LibraryAsk.buildIndex(db, scoped, 'What did we say about the budget?');
      expect(index.map((e) => e.number), [1, 2, 3]);
      expect(index[0].line,
          '#1 · "Weekly sync" · Sat 7 Nov 2026 · 10 min · folder Work · tags: meeting, budget · speakers: Ann, Speaker B · '
          'gist: Q4 budget is tight · overview: Budget review for Q4. · keyword hits: 2 lines',
          reason: 'both the gist and the summary overview go out');
      expect(index[1].gist, 'Booking a dentist appointment.', reason: 'no summary: the stored gist');
      expect(index[1].line, isNot(contains('overview:')));
      expect(index[2].gist, isNull, reason: 'neither: title, tags and keyword hits only');
      expect(index[2].line, isNot(contains('gist:')));
      expect(index[2].line, isNot(contains('overview:')));
      // ~110 tokens a recording.
      for (final e in index) {
        expect(e.line.length / 4, lessThan(130));
      }
    });

    test('a summary kept from an earlier transcript (Transcribe only) sends no overview, only the gist', () async {
      await addRecording(db, 'a', 'Weekly sync',
          at: DateTime(2026, 11, 7, 9), summary: 'Old budget review.', gist: 'New gist', lines: [('A', 'Hi.')]);
      await (db.update(db.transcripts)..where((t) => t.id.equals('t-a')))
          .write(const TranscriptsCompanion(summaryTranscriptId: Value('t-old')));
      final scoped = await resolveLibraryScope(db, const LibraryScope.all(), now: _now);
      final index = await LibraryAsk.buildIndex(db, scoped, 'budget');
      expect(index.single.overview, isNull);
      expect(index.single.line, contains('gist: New gist'));
      expect(index.single.line, isNot(contains('overview:')));
    });
  });

  group('the folder Ask looks in', () {
    Future<LibraryChatViewModel> askInWork() async {
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), folder: 'Work', lines: [('Ann', 'Hi.')]);
      reply();
      final vm = await open();
      vm.startNewQuestion(const LibraryScope.filters(folder: 'Work'));
      await vm.sendMessage('What was said?');
      return vm;
    }

    test('renamed: the open conversation and the next question follow', () async {
      final vm = await askInWork();
      await container.read(folderProvider.notifier).rename('Work', 'Office');
      const office = LibraryScope.filters(folder: 'Office');
      expect(state().scope, office);
      expect(LibraryScope.decode(state().threads.single.scope), office);

      vm.startNewQuestion();
      await vm.sendMessage('And the budget?');
      expect(state().error, isNull);
      expect(answers(), hasLength(2));
      expect(systemOf(answers().last), contains('Weekly sync'));
    });

    test('deleted: the scope stays, matches nothing and says so; nothing is sent', () async {
      final vm = await askInWork();
      await container.read(folderProvider.notifier).delete('Work', moveToDefault: true);
      const work = LibraryScope.filters(folder: 'Work');
      expect(state().scope, work);
      expect(LibraryScope.decode(state().threads.single.scope), work);
      final left = await resolveLibraryScopeIds(db, state().scope, now: _now);
      expect(state().scope.coverage(left.length), 'No recordings in Work. Remove a filter.');

      vm.startNewQuestion();
      await vm.sendMessage('And the budget?');
      expect(state().errorTitle, 'Nothing to ask about here');
      expect(answers(), hasLength(1));
    });
  });

  group('step 1 reply parsing', () {
    test('accepts the object, other keys, a bare list, strings, fences and prose', () {
      expect(LibraryAsk.parsePicks('{"recordings": [3, 1]}', 5), [3, 1]);
      expect(LibraryAsk.parsePicks('```json\n{"ids": ["#2", "4"]}\n```', 5), [2, 4]);
      expect(LibraryAsk.parsePicks('Sure! Here: [5, 5, 9, 0, 2]', 5), [5, 2], reason: 'out of range and repeats dropped');
      expect(LibraryAsk.parsePicks('{"recordings": [1,2,3,4,5,6,7]}', 9), [1, 2, 3, 4, 5], reason: 'cap of 5');
      expect(LibraryAsk.parsePicks('{"recordings": []}', 5), isEmpty);
      expect(LibraryAsk.parsePicks('I think recordings 2 and 3.', 5), isNull);
      expect(LibraryAsk.parsePicks('', 5), isNull);
    });

    test('fallback: most keyword hits first, then the newest', () {
      Recording rec(String id, int day) =>
          Recording(id: id, title: id, folder: 'D', audioFilePath: '', durationMs: 0, fileSize: 0, isTranscribed: true,
              createdAt: DateTime(2026, 11, day), jobStatus: JobStatus.idle);
      final index = [
        for (final (n, id, day, hits) in [(1, 'a', 10, 0), (2, 'b', 9, 3), (3, 'c', 8, 0), (4, 'd', 7, 7), (5, 'e', 6, 0), (6, 'f', 12, 0), (7, 'g', 1, 1)])
          LibraryIndexEntry(number: n, recording: rec(id, day), transcriptId: 't$id', keywordHits: hits),
      ];
      expect(LibraryAsk.fallbackPicks(index), [4, 2, 7, 6, 1]);
    });
  });

  group('scopes', () {
    setUp(() async {
      await addRecording(db, 'w', 'Work today', at: DateTime(2026, 11, 13, 8), folder: 'Work', tags: ['budget'],
          lines: [('Ben', 'Hello')]);
      await addRecording(db, 'old', 'Old work', at: DateTime(2026, 10, 1), folder: 'Work', lines: [('Ann', 'Hi')]);
      await addRecording(db, 'h', 'Home', at: DateTime(2026, 11, 7), folder: 'Home', tags: ['budget'],
          lines: [('Ann', 'Hey')]);
      await addRecording(db, 'd30', 'Month ago', at: DateTime(2026, 10, 15), lines: [('Ann', 'Yo')]);
      await seedRecording(db, 'raw', title: 'Not transcribed', audioPath: '/x');
    });

    Future<List<String>> ids(LibraryScope s) async =>
        [for (final r in await resolveLibraryScope(db, s, now: _now)) r.recording.id];

    test('all = every transcribed recording, newest first', () async {
      expect(await ids(const LibraryScope.all()), ['w', 'h', 'd30', 'old']);
      expect(const LibraryScope.filters().isAll, isTrue);
    });
    test('last 7 / 30 days count calendar days', () async {
      expect(await ids(const LibraryScope.days(7)), ['w', 'h']);
      expect(await ids(const LibraryScope.days(30)), ['w', 'h', 'd30']);
    });
    test('the search filters: folder, tag, speaker, and together', () async {
      expect(await ids(const LibraryScope.filters(folder: 'Work')), ['w', 'old']);
      expect(await ids(const LibraryScope.filters(tag: 'budget')), ['w', 'h']);
      expect(await ids(const LibraryScope.filters(speaker: 'Ann')), ['h', 'd30', 'old']);
      expect(await ids(const LibraryScope.filters(folder: 'Work', tag: 'budget')), ['w']);
    });
    test('labels and round trip', () {
      expect(const LibraryScope.all().label, 'All recordings');
      expect(const LibraryScope.days(7).label, 'Last 7 days');
      expect(const LibraryScope.filters(folder: 'Work', tag: 'budget', speaker: 'B').label, 'Work · budget · Speaker B');
      const s = LibraryScope.filters(folder: 'Work', speaker: 'Ann');
      expect(LibraryScope.decode(s.encode()), s);
      expect(LibraryScope.decode('nonsense'), const LibraryScope.all());
    });
  });

  group('combined context', () {
    test('continuous [#n] across recordings, a header each, handles map back to (recording, line)', () async {
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'One.'), ('B', ' '), ('B', 'Two.')]);
      await addRecording(db, 'b', 'Dentist', at: DateTime(2026, 11, 3), lines: [('A', 'Three.')]);
      final segA = await db.getSegments('t-a');
      final segB = await db.getSegments('t-b');
      final ctx = LibraryContext.build([
        ((await db.getRecording('a'))!, segA),
        ((await db.getRecording('b'))!, segB),
      ]);
      expect(ctx.text,
          '=== Recording 1 of 2: "Weekly sync" · Sat 7 Nov 2026 · 10 min ===\n'
          '[#1 0:00] Ann: One.\n'
          '[#2 0:30] Speaker B: Two.\n\n'
          '=== Recording 2 of 2: "Dentist" · Tue 3 Nov 2026 · 10 min ===\n'
          '[#3 0:00] Speaker A: Three.');
      expect(ctx.sourceFor(3), LibrarySource('b', segB.single.id));
      expect(ctx.sourcesFor([3, 1, 3, 99]), [LibrarySource('b', segB.single.id), LibrarySource('a', segA.first.id)]);
    });
  });

  group('answer prompt (QA-113 B4)', () {
    final today = DateTime(2026, 11, 13);
    test('every part of the question is answered from the transcripts given', () {
      final p = LibraryAsk.systemPrompt('T', today: today, scopeLabel: 'All recordings');
      expect(p, contains('Answer only from the transcripts below'));
      expect(p, contains('answer each one'));
      expect(p, endsWith("Answer in the language of the user's question, even when the summary or transcripts are in another language."), reason: 'last, after the transcripts (QA-113 r3)');
      expect(p, isNot(contains('You were given')), reason: 'everything in scope was read: no note at all');
    });

    test('picked: one sentence only for all / every / count / list / over-time questions, after the answer', () {
      final p = LibraryAsk.systemPrompt('T', today: today, scopeLabel: 'Last 30 days', lookedIn: 5, scopeCount: 48);
      expect(p, contains('You were given 5 of the 48 recordings in "Last 30 days", the ones that looked most relevant.'));
      expect(p, contains('Do not mention this or add notes about which recordings you were given, unless the question '
          'asks about all or every recording, how many there are, a list of them, or a comparison over time.'));
      expect(p, contains('Only then, after the full answer, add one short sentence saying you read 5 of the 48 recordings.'));
      expect(p, isNot(contains('say so plainly')));
    });

    test('a follow-up never gets the note again', () {
      final p = LibraryAsk.systemPrompt('T', today: today, scopeLabel: 'All recordings', lookedIn: 5, scopeCount: 48, followUp: true);
      expect(p, contains('Do not mention this or add notes about which recordings you were given.'));
      expect(p, isNot(contains('unless')));
      expect(p, isNot(contains('one short sentence')));
    });
  });

  group('the flow', () {
    test('a small scope skips step 1: one streamed request with every transcript', () async {
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'The budget is tight.')]);
      await addRecording(db, 'b', 'Dentist', at: DateTime(2026, 11, 3), lines: [('A', 'Tuesday at nine.')]);
      reply(answer: ['Tight [#1], and the dentist is Tuesday [#2].']);
      final vm = await open();
      await vm.sendMessage('What happened?');

      expect(picks(), isEmpty, reason: 'under 80k tokens: no picking call');
      expect(answers(), hasLength(1));
      final system = systemOf(answers().single);
      expect(system, contains('"Weekly sync"'));
      expect(system, contains('"Dentist"'));
      expect(system, isNot(contains('You were given')));
      final s = state();
      expect(s.messages.last.lookedIn, 2, reason: 'kept with the answer');
      expect(s.messages.map((m) => m.role), ['user', 'assistant']);
      final thread = s.threads.single;
      expect(thread.picked, isFalse);
      expect(thread.scopeCount, 2);
      final cards = s.sources[s.messages.last.id]!;
      expect(cards.map((c) => (c.number, c.recordingTitle, c.time, c.speaker)), [
        (1, 'Weekly sync', '0:00', 'Ann'),
        (2, 'Dentist', '0:00', 'Speaker A'),
      ]);
      expect(LibraryAsk.lookedInLabel(lookedIn: 2, scopeCount: 2, picked: false), 'Looked in all 2 recordings');
    });

    test('a big scope: step 1 picks, step 2 reads only those, with the coverage note; costs logged without a recording',
        () async {
      await addRecording(db, 'big', 'Huge archive', at: DateTime(2026, 11, 1), fullText: _huge, lines: [('A', 'Old stuff.')]);
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'The budget is tight.')]);
      await addRecording(db, 'b', 'Dentist', at: DateTime(2026, 11, 3), lines: [('A', 'Tuesday at nine.')]);
      reply(pickReply: '{"recordings": [1]}', answer: ['It is tight. [#1]']);
      final vm = await open();
      await vm.sendMessage('How is the budget?');

      expect(picks(), hasLength(1));
      final pickMessage = ((picks().single.json['messages'] as List).last as Map)['content'] as String;
      expect(pickMessage, contains('#1 · "Weekly sync"'));
      expect(pickMessage, contains('keyword hits: 1 line'));
      expect(pickMessage, contains('Question: "How is the budget?"'));
      final system = systemOf(answers().single);
      expect(system, contains('"Weekly sync"'));
      expect(system, isNot(contains('Huge archive')));
      expect(system, contains('You were given 1 of the 3 recordings in "All recordings"'));
      expect(system, contains('add one short sentence saying you read 1 of the 3 recordings'));
      final s = state();
      expect(s.messages.last.lookedIn, 1);
      expect(s.threads.single.picked, isTrue);
      expect(AppDatabase.decodeIdList(s.threads.single.recordingIds), ['a']);
      expect(LibraryAsk.lookedInLabel(lookedIn: 1, scopeCount: 3, picked: true), 'Looked in 1 of 3 recordings');
      final logs = await db.getAllUsageLogs();
      expect(logs, hasLength(2));
      expect(logs.every((l) => l.operationType == 'chat' && l.recordingId == null), isTrue);
      expect(s.messages.last.costUsd, closeTo(logs.fold<double>(0, (a, l) => a + l.costUsd), 1e-12),
          reason: 'the answer carries both calls');
    });

    test('bad JSON from step 1: the top keyword hits are read instead', () async {
      await addRecording(db, 'big', 'Huge archive', at: DateTime(2026, 11, 1), fullText: _huge, lines: [('A', 'Old stuff.')]);
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'The dentist is Tuesday.')]);
      reply(pickReply: 'Probably the second one.', answer: ['Tuesday. [#1]']);
      final vm = await open();
      await vm.sendMessage('When is the dentist?');
      expect(AppDatabase.decodeIdList(state().threads.single.recordingIds).first, 'a');
      expect(state().messages.last.role, 'assistant');
    });

    test('follow-ups reuse the picks: no second step 1, the thread history goes along', () async {
      await addRecording(db, 'big', 'Huge archive', at: DateTime(2026, 11, 1), fullText: _huge, lines: [('A', 'Old stuff.')]);
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'The budget is tight.')]);
      reply(pickReply: '{"recordings": [1]}', answer: ['Tight. [#1]']);
      final vm = await open();
      await vm.sendMessage('How is the budget?');
      await vm.sendMessage('Who said so?');
      expect(picks(), hasLength(1));
      expect(answers(), hasLength(2));
      final second = answers().last.json['messages'] as List;
      expect(second.map((m) => (m as Map)['role']), ['system', 'user', 'assistant', 'user']);
      expect(state().threads, hasLength(1));
      // QA-113 B4: the note about unread recordings is never repeated.
      final followUpSystem = systemOf(answers().last);
      expect(followUpSystem, contains('Do not mention this or add notes about which recordings you were given.'));
      expect(followUpSystem, isNot(contains('add one short sentence')));

      // A new question starts a new thread and picks again.
      vm.startNewQuestion(const LibraryScope.days(30));
      await vm.sendMessage('Anything else?');
      expect(picks(), hasLength(2));
      expect(state().threads, hasLength(2));
      expect(LibraryScope.decode(state().threads.last.scope), const LibraryScope.days(30));
      final third = answers().last.json['messages'] as List;
      expect(third.map((m) => (m as Map)['role']), ['system', 'user'], reason: 'another thread: no history');
    });

    test('the citation cap is 5 in this mode', () async {
      await addRecording(db, 'a', 'Long', at: DateTime(2026, 11, 7), lines: [for (var i = 0; i < 8; i++) ('A', 'Line $i.')]);
      reply(answer: ['All [#1][#2][#3][#4][#5][#6][#7].']);
      final vm = await open();
      await vm.sendMessage('Everything?');
      expect(state().sources[state().messages.last.id]!.length, 5);
    });

    test('consent declined: nothing is sent, nothing is saved', () async {
      prefs(consent: false);
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'Hi.')]);
      reply();
      final vm = await open();
      await vm.sendMessage('Anything?');
      expect(http.requests, isEmpty);
      expect(state().messages, isEmpty);
    });

    test('an unknown model id is never sent', () async {
      prefs(model: 'qa/deleted-model');
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'Hi.')]);
      reply();
      final vm = await open();
      vm.selectModel(const AIModel(id: 'qa/deleted-model', displayName: 'Gone', provider: 'openrouter'));
      await vm.sendMessage('Anything?');
      expect(http.requests, isEmpty);
      expect(state().errorTitle, 'This model isn’t available any more');
      expect(state().unansweredIds, hasLength(1));
    });

    test('no key: nothing sent, the needs-a-key toast with Add key', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'Hi.')]);
      reply();
      final vm = await open();
      await vm.sendMessage('Anything?');
      expect(http.requests, isEmpty);
      expect(state().errorTitle, 'No OpenAI key yet');
      expect(state().errorFix, ChatErrorFix.addKey);
    });

    test('nothing transcribed in scope: a plain message, no request', () async {
      reply();
      final vm = await open();
      await vm.sendMessage('Anything?');
      expect(http.requests, isEmpty);
      expect(state().errorTitle, 'Nothing to ask about yet');
    });

    test('a failed answer is "Not answered"; Retry asks again in the same thread', () async {
      await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'Hi.')]);
      http.handler = (_) => FakeReply.json(500, {'error': {'message': 'down'}});
      final vm = await open();
      await vm.sendMessage('Anything?');
      final q = state().messages.single;
      expect(state().unansweredIds, {q.id});
      expect(state().errorFix, ChatErrorFix.retry);
      reply(answer: ['Hi. [#1]']);
      vm.startNewQuestion();
      await vm.retry(q);
      expect(state().messages.map((m) => m.role), ['user', 'assistant']);
      expect(state().messages.map((m) => m.threadId).toSet(), {q.threadId});
      expect(state().unansweredIds, isEmpty);
    });
  });

  group('gist', () {
    test('the tag reply carries it: object, fence, prose, or a bare array without one', () {
      void check(String raw, List<String> tags, String? gist, {List<String>? allowed}) {
        final r = TagService.parseTagReply(raw, allowedTags: allowed);
        expect(r.tags, tags, reason: raw);
        expect(r.gist, gist, reason: raw);
      }

      check('{"tags": ["Budget", "q4"], "gist": "Q4 **budget** review."}', ['budget', 'q4'], 'Q4 budget review.');
      check('```json\n{"tags": ["work"], "gist": "  Weekly   sync. "}\n```', ['work'], 'Weekly sync.');
      check('Sure: {"tags": [], "gist": "Dentist call."} Hope that helps', [], 'Dentist call.');
      check('["meeting"]', ['meeting'], null);
      check('{"tags": ["a", "b"], "gist": ""}', ['b'], null, allowed: ['b']);
      check('no json', [], null);
      // The phone's model sometimes adds a note after a valid array (QA8h,
      // 2026-11-25: holo kept no tags at all).
      check('["서비스 예약", "날짜"]  # note: "launch date"는 포함하지 않았지만', ['서비스 예약', '날짜'], null);
      check('["リリース日", "マーケティング"]\n\nNote: I created additional tags in Japanese.', ['リリース日', 'マーケティング'], null);
      check('["a]b", "c"] then [x', ['a]b', 'c'], null);
      expect(TagService.parseTags('["launch date"] Note: {kept short}'), ['launch date']);
      expect(TagService.parseTagReply('{"gist": "${'x' * 300}"}').gist, '${'x' * (kGistMaxWidth - 1)}…', reason: 'cleanGist safety cap: no boundary, so "…"');
    });

    test('the tag call asks for it only with withGist, in the same request', () async {
      http.handler = (_) => FakeReply.json(200, {
            'choices': [
              {'message': {'content': '{"tags": ["budget"], "gist": "Budget talk."}'}}
            ],
            'usage': {'prompt_tokens': 50, 'completion_tokens': 9},
          });
      final svc = TagService(chatService: ChatService());
      final r = await svc.generateTags('We talked budget.', model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-test-openai'), withGist: true);
      expect(r.tags, ['budget']);
      expect(r.gist, 'Budget talk.');
      expect(http.requests, hasLength(1));
      expect(((http.requests.single.json['messages'] as List).last as Map)['content'], endsWith(TagService.gistInstruction));
      final plain = await svc.generateTags('We talked budget.', model: AppConstants.openAiTextModel, keys: const ProviderKeys(openai: 'sk-test-openai'));
      expect(plain.gist, isNull);
      expect(((http.requests.last.json['messages'] as List).last as Map)['content'], isNot(contains('gist')));
    });

    test('QA-113 (e)(f): one gist style, at most 45 characters, in both the tag call and Prepare older', () {
      expect(LibraryAsk.gistMaxChars, 45, reason: 'asked for; cleanGist cuts to what fits a Home row line');
      expect(LibraryAsk.gistStyle, contains('one plain sentence of at most 45 characters (about 22 Chinese, Japanese or Korean characters)'));
      expect(LibraryAsk.gistStyle, contains('concrete outcome or topic'));
      expect(LibraryAsk.gistStyle, contains('Don’t start with “Discussion of”, “This recording”'));
      expect(LibraryAsk.gistStyle, contains('no quotes'));
      expect(TagService.gistInstruction, contains(LibraryAsk.gistStyle));
      expect(TagService.gistInstruction, contains('same language as the text above'));
      final backfill = LibraryAsk.gistPrompt('We talked budget.');
      expect(backfill, contains(LibraryAsk.gistStyle));
      expect(backfill, contains('same language as the transcript'));
      expect('$backfill ${TagService.gistInstruction}', isNot(contains('90')));
    });

    group('Prepare older recordings', () {
      setUp(() async {
        SharedPreferences.setMockInitialValues({
          PrefKeys.dataUseConsent: true,
          PrefKeys.defaultChatModel: AppConstants.openAiTextModel,
          PrefKeys.defaultTagModel: AppConstants.openAiTextModel,
        });
        await addRecording(db, 'big', 'Huge archive', at: DateTime(2026, 11, 1), fullText: _huge, lines: [('A', 'Old.')]);
        await addRecording(db, 's', 'Summarised', at: DateTime(2026, 11, 2), summary: 'Has one.', lines: [('A', 'Hi.')]);
        await addRecording(db, 'g', 'Gisted', at: DateTime(2026, 11, 3), gist: 'Has one.', lines: [('A', 'Hi.')]);
        await addRecording(db, 'n', 'Needs one', at: DateTime(2026, 11, 4), lines: [('A', 'Talk about the garden.')]);
        http.handler = (_) => FakeReply.json(200, {
              'choices': [
                {'message': {'content': '"A chat about the garden."'}}
              ],
              'usage': {'prompt_tokens': 50, 'completion_tokens': 9},
            });
      });

      test('the card counts what lacks a summary and a gist, with the estimated cost', () async {
        final info = await container.read(gistBackfillInfoProvider.future);
        expect(info.count, 2, reason: 'big and n');
        expect(info.picks, isTrue, reason: 'over 80k tokens: holo picks');
        expect(info.cost, greaterThan(0));
        expect(info.cost, closeTo(LibraryAsk.gistBackfillCost(AppConstants.openAiTextModel, [_huge, 'Talk about the garden.']), 1e-12));
        expect(http.requests, isEmpty, reason: 'estimating sends nothing');
      });

      test('runs one request per recording, saves the gist, logs it as tagging', () async {
        await container.read(gistBackfillProvider.notifier).start();
        expect(http.requests, hasLength(2));
        final s = container.read(gistBackfillProvider);
        expect((s.isDone, s.completed, s.failed), (true, 2, 0));
        expect((await db.getTranscriptForRecording('n'))!.gist, 'A chat about the garden.');
        expect((await db.getTranscriptForRecording('g'))!.gist, 'Has one.', reason: 'untouched');
        final logs = await db.getAllUsageLogs();
        expect(logs.map((l) => (l.operationType, l.recordingId)).toSet(), {('tagging', 'big'), ('tagging', 'n')});
        expect((await container.read(gistBackfillInfoProvider.future)).count, 0);
      });

      test('no consent: nothing is sent', () async {
        SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: false});
        await container.read(gistBackfillProvider.notifier).start();
        expect(http.requests, isEmpty);
        expect((await db.getTranscriptForRecording('n'))!.gist, isNull);
      });
    });
  });

  test('deleting a recording drops it from the picks; its source cards say "Recording deleted"', () async {
    await addRecording(db, 'a', 'Weekly sync', at: DateTime(2026, 11, 7), lines: [('Ann', 'One.')]);
    await addRecording(db, 'b', 'Dentist', at: DateTime(2026, 11, 3), lines: [('A', 'Two.')]);
    reply(answer: ['One [#1] and two [#2].']);
    final vm = await open();
    await vm.sendMessage('Both?');
    await db.deleteRecording('b');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final s = state();
    expect(AppDatabase.decodeIdList(s.threads.single.recordingIds), ['a']);
    final cards = s.sources[s.messages.last.id]!;
    expect(cards.map((c) => (c.number, c.deleted, c.recordingTitle)), [(1, false, 'Weekly sync'), (2, true, null)]);
    expect(s.messages.last.content, 'One and two.', reason: 'the answer itself stays');
    // QA-113 (a): its note still says what it read then, not "all 1".
    expect(s.messages.last.lookedIn, 2);
    expect(LibraryAsk.lookedInLabel(lookedIn: s.messages.last.lookedIn!, scopeCount: s.threads.single.scopeCount, picked: false),
        'Looked in all 2 recordings');
  });
}
