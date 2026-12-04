// Release fixes R2 (QA items A3, B1, B2, B5; A4 is in
// s5_onboarding_test.dart):
// - A3: model menus mark models whose provider has no key ("Needs a key"),
//   Models & defaults says "No <Provider> key yet" [Add key] under a keyless
//   pick, and auto-summary / auto-tag skipped for a missing key say so on the
//   "Transcript ready" notification (out of the app) or a toast (in it).
// - B1: Share the audio file, named after the recording's title.
// - B2: Ask holo names the recording it asks (1.1.3: where it looks, across recordings).
// - B5: a one-time "Turn on notifications" hint when a transcription starts.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/job_notifications.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/services/notification_hint.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/home/widgets/home_search.dart';
import 'package:holo/features/home/widgets/row_actions.dart';
import 'package:holo/features/settings/screens/models_page.dart';
import 'package:holo/features/settings/widgets/model_select.dart';
import 'package:holo/features/transcription/providers/transcription_provider.dart';
import 'package:holo/features/transcription/services/audio_share.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/widgets/export_format_sheet.dart';

import 'support/app_harness.dart';
import 'support/fake_http.dart';
import 'support/seed.dart';

Recording _rec(String id, String title, {bool transcribed = false, String? path, int day = 7}) => Recording(
      id: id,
      title: title,
      folder: 'Default',
      audioFilePath: path ?? '/tmp/$id.m4a',
      durationMs: 60000,
      fileSize: 1,
      isTranscribed: transcribed,
      createdAt: DateTime(2026, 11, day, 12),
      jobStatus: JobStatus.idle,
    );

/// Lets drift's queries and the 250 ms debounce finish, then the sheet animate.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.pump(const Duration(seconds: 1));
}

GlassToasts _toasts(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Scaffold))).read(glassToastsProvider);

/// Real file I/O started by a tap finishes, then frames run.
Future<void> _io(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  // ------------------------------------------------------------------ A3
  group('A3 model menus mark keyless models', () {
    const custom = AIModel(id: 'my.nova-lite', displayName: 'My Nova', provider: 'bedrock');
    final claude = AppConstants.availableModels.firstWhere((m) => m.provider == 'anthropic');
    final gpt = AppConstants.availableModels.firstWhere((m) => m.provider == 'openai');

    test('modelSelectItems puts "Needs a key" first on the sub line, keyed models unchanged', () {
      final items = modelSelectItems([gpt, claude, custom], needsKey: (m) => m.apiProvider != ApiProvider.openai);
      final sub = {for (final i in items) i.value.id: i.sub};
      expect(sub[gpt.id], gpt.strengthLabel);
      expect(sub[claude.id], 'Needs a key · ${claude.strengthLabel}');
      // A custom Bedrock model counts through the Bedrock key.
      expect(sub[custom.id], 'Needs a key · Your Bedrock model');
      expect(modelSubLine(gpt), gpt.strengthLabel);
      expect(modelSubLine(claude, needsKey: true), 'Needs a key · ${claude.strengthLabel}');
    });

    testWidgets('ModelSelect reads the saved keys: the open menu marks only keyless providers', (tester) async {
      await tester.pumpWidget(testApp(
        ModelSelect(value: gpt, models: [gpt, claude], onChanged: (_) {}),
        overrides: [hasKeyProvider.overrideWith((ref, p) => p == ApiProvider.openai)],
      ));
      await tester.pump();
      await tester.tap(find.byType(ModelSelect));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600)); // creatures idle forever: no settle
      expect(find.text('Needs a key · ${claude.strengthLabel}'), findsOneWidget);
      expect(find.textContaining('Needs a key · ${gpt.strengthLabel}'), findsNothing);
    });

    testWidgets('Models & defaults: "No Anthropic key yet" with Add key under a keyless pick', (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await tester.pumpWidget(testApp(
        const Column(children: [ModelKeyNote(provider: ApiProvider.anthropic), ModelKeyNote(provider: ApiProvider.openai)]),
        overrides: [hasKeyProvider.overrideWith((ref, p) => p == ApiProvider.openai)],
      ));
      await tester.pump();
      expect(find.text('No Anthropic key yet'), findsOneWidget);
      expect(find.text('No OpenAI key yet'), findsNothing);
      expect(find.text('Add key'), findsOneWidget);
      await tester.tap(find.text('Add key'));
      await tester.pumpAndSettle();
      expect(find.text(ApiProvider.anthropic.keyLabel), findsWidgets, reason: 'the Anthropic key tray opened');
    });

    test('SkippedAutoJobs words', () {
      expect(SkippedAutoJobs.of(), isNull);
      final s = SkippedAutoJobs.of(summary: ApiProvider.anthropic)!;
      expect((s.headline, s.detail, s.line), ('Summary skipped', 'No Anthropic key yet', 'Summary skipped: no Anthropic key yet'));
      final t = SkippedAutoJobs.of(tags: ApiProvider.openai)!;
      expect((t.headline, t.detail), ('Tags skipped', 'No OpenAI key yet'));
      final both = SkippedAutoJobs.of(summary: ApiProvider.anthropic, tags: ApiProvider.anthropic)!;
      expect((both.headline, both.detail), ('Summary and tags skipped', 'No Anthropic key yet'));
      final two = SkippedAutoJobs.of(summary: ApiProvider.anthropic, tags: ApiProvider.gemini)!;
      expect(two.detail, 'No Anthropic or Google Gemini key yet');
    });
  });

  group('A3 auto-summary / auto-tag skipped for a missing key are not silent', () {
    late List<Map<String, Object?>> posted;
    late Directory tmp;
    late AppDatabase db;
    late ProviderContainer container;
    final http = useFakeHttp();

    setUp(() async {
      posted = [];
      JobNotifications.post = (args) async => posted.add(args);
      JobNotifications.appVisible = () => false;
      NotificationHint.status = () async => PermissionStatus.granted;
      http.requests.clear();
      FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-r2'});
      KeyHealth.resetForTest();
      tmp = await Directory.systemTemp.createTemp('r2_skip_');
      final audio = File(p.join(tmp.path, 'r1.m4a'))..writeAsBytesSync(List.filled(2048, 0));
      db = memoryDb();
      await seedRecording(db, 'r1', title: 'Weekly sync', audioPath: audio.path, durationMs: 6000, fileSize: 2048);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
      await tmp.delete(recursive: true);
    });

    Future<TranscriptionTask> transcribe() async {
      container = dbContainer(db);
      http.handler = (r) => r.uri.path == '/v1/audio/transcriptions'
          ? FakeReply.json(200, {
              'text': 'Hello there.',
              'segments': [
                {'speaker': 'A', 'start': 0.0, 'end': 1.0, 'text': 'Hello there.'},
              ],
            })
          : FakeReply.json(404, {'error': 'unexpected ${r.uri}'});
      final m = container.read(backgroundTranscriptionProvider.notifier);
      await m.startTranscription('r1');
      final task = m.getTask('r1')!;
      await task.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return task;
    }

    test('auto-summary with a Claude model and no Anthropic key: the notification says it was skipped', () async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'auto_tag': false,
        'auto_summary': true,
        PrefKeys.defaultSummaryModel: AppConstants.anthropicHaiku,
      });
      await transcribe();
      expect(posted.map((p) => (p['title'], p['text'])), [
        ('Transcript ready', 'Weekly sync · Summary skipped: no Anthropic key yet'),
      ]);
      expect(http.requests.map((r) => r.uri.path), ['/v1/audio/transcriptions'], reason: 'still no summary call');
    });

    test('auto-summary and auto-tag both keyless: one line names both', () async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'auto_tag': true,
        'auto_summary': true,
        PrefKeys.defaultSummaryModel: AppConstants.anthropicHaiku,
        PrefKeys.defaultTagModel: AppConstants.anthropicHaiku,
      });
      await transcribe();
      expect(posted.single['text'], 'Weekly sync · Summary and tags skipped: no Anthropic key yet');
    });

    test('Where AI runs = Both, auto-tag with no key for its cloud pick: said, never a quiet phone run', () async {
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'auto_tag': true,
        'auto_summary': false,
        PrefKeys.aiPlace: 'both',
        PrefKeys.defaultTagModel: AppConstants.defaultTagModel,
      });
      await transcribe();
      expect(posted.single['text'], 'Weekly sync · Tags skipped: no Google Gemini key yet');
      expect(http.requests.map((r) => r.uri.path), ['/v1/audio/transcriptions'], reason: 'no tag call anywhere');
      expect(await db.getTagsForRecording('r1'), isEmpty);
    });

    test('keys in place (or the jobs off): the plain "Transcript ready"', () async {
      SharedPreferences.setMockInitialValues({'data_use_consent': true, 'auto_tag': false, 'auto_summary': false});
      await transcribe();
      expect(posted.single['text'], 'Weekly sync');
    });

    test('in the app: a "Summary skipped" toast with Add key instead of a notification', () async {
      JobNotifications.appVisible = () => true;
      SharedPreferences.setMockInitialValues({
        'data_use_consent': true,
        'auto_tag': false,
        'auto_summary': true,
        PrefKeys.defaultSummaryModel: AppConstants.anthropicHaiku,
      });
      await transcribe();
      expect(posted, isEmpty);
      final toast = container.read(glassToastsProvider).toasts.singleWhere((t) => t.message == 'Summary skipped');
      expect(toast.sub, 'No Anthropic key yet');
      expect(toast.action?.label, 'Add key');
    });
  });

  // ------------------------------------------------------------------ B1
  group('B1 share the audio file', () {
    late Directory tmp;
    late List<List<XFile>> shared;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tmp = await Directory.systemTemp.createTemp('r2_audio_');
      shared = [];
      AudioShare.tempDir = () async => tmp;
      AudioShare.shareFiles = (files, {subject, sharePositionOrigin}) async => shared.add(files);
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    testWidgets('shares the file under the recording title, by path (no copy into memory)', (tester) async {
      final audio = File(p.join(tmp.path, 'rec_1731312000000.m4a'))..writeAsBytesSync([1, 2, 3, 4]);
      late BuildContext ctx;
      await tester.pumpWidget(testApp(Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      await tester.runAsync(() => shareRecordingAudio(ctx, _rec('a', 'Weekly sync: notes/2', path: audio.path)));
      final file = shared.single.single;
      expect(p.basename(file.path), 'Weekly sync_ notes_2.m4a');
      expect(FileSystemEntity.isLinkSync(file.path), isTrue, reason: 'a link to the recording, not a copy');
      expect(File(file.path).readAsBytesSync(), [1, 2, 3, 4]);
      expect(audio.existsSync(), isTrue);
    });

    testWidgets('a file already named after the title is shared as it is', (tester) async {
      final audio = File(p.join(tmp.path, 'Weekly sync.m4a'))..writeAsBytesSync([1]);
      late BuildContext ctx;
      await tester.pumpWidget(testApp(Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      await tester.runAsync(() => shareRecordingAudio(ctx, _rec('a', 'Weekly sync', path: audio.path)));
      expect(shared.single.single.path, audio.path);
    });

    testWidgets('missing audio: a plain message, nothing shared', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(testApp(Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      await tester.runAsync(() => shareRecordingAudio(ctx, _rec('a', 'Gone', path: p.join(tmp.path, 'gone.m4a'))));
      await tester.pump();
      expect(shared, isEmpty);
      final t = _toasts(tester).toasts.single;
      expect((t.message, t.sub), ('Couldn’t find the audio file', 'It may have been moved or deleted outside holo'));
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('quick-menu Share on an untranscribed recording shares the audio', (tester) async {
      final audio = File(p.join(tmp.path, 'Standup.m4a'))..writeAsBytesSync([9]);
      final db = memoryDb();
      late BuildContext ctx;
      late WidgetRef wref;
      await tester.pumpWidget(testApp(
        Consumer(builder: (c, ref, _) {
          ctx = c;
          wref = ref;
          return const SizedBox();
        }),
        overrides: [databaseProvider.overrideWithValue(db)],
      ));
      await tester.runAsync(() => shareRecordingAsText(ctx, wref, _rec('a', 'Standup', path: audio.path), null));
      await tester.pump();
      expect(shared.single.single.path, audio.path);
      expect(_toasts(tester).toasts.map((t) => t.message), isNot(contains('Nothing to share yet')));
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(db.close);
    });

    Future<void> openTray(WidgetTester tester, Recording r, {TranscriptData? data}) async {
      await tester.pumpWidget(testApp(Builder(
        builder: (c) => TextButton(
          onPressed: () => showExportTray(c, recording: r, data: data, transcribing: false, onTranscribe: () {}),
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('no transcript yet: the Share tray offers the audio and still offers Transcribe', (tester) async {
      final audio = File(p.join(tmp.path, 'Standup.m4a'))..writeAsBytesSync([9]);
      await openTray(tester, _rec('a', 'Standup', path: audio.path));
      expect(find.text('There’s no transcript to export yet. Transcribe this recording first.'), findsNothing);
      expect(find.text('Audio file'), findsOneWidget);
      expect(find.text('.m4a'), findsOneWidget);
      expect(find.text('Transcribe'), findsOneWidget);
      await tester.tap(find.text('Audio file'));
      await _io(tester);
      await tester.pumpAndSettle();
      expect(shared.single.single.path, audio.path);
    });
  });

  // ------------------------------------------------------------------ B2
  // 1.1.3: the row asks across recordings; it says where it looks, scope
  // chips change that, and "Just “<title>”" keeps the one-recording ask.
  group('B2 Ask holo says where it looks', () {
    final sync = _rec('s', 'Weekly sync', transcribed: true, day: 9);
    final bulk = _rec('b', 'bulk 12', day: 10);
    late List<String> asked;

    Future<void> pump(WidgetTester tester, List<Recording> recs, AppDatabase db, {DateTime? today}) async {
      SharedPreferences.setMockInitialValues({});
      asked = [];
      final now = today ?? DateTime(2026, 11, 13, 9);
      // Ask needs words in the transcript (QA-113 r2 #4), not just the flag.
      await tester.runAsync(() async {
        for (final r in recs.where((r) => r.isTranscribed)) {
          await seedRecording(db, r.id, title: r.title, audioPath: r.audioFilePath);
          await seedTranscript(db, r.id, id: 't-${r.id}', fullText: 'Notes.');
        }
      });
      await tester.pumpWidget(testApp(
        HomeSearchBody(
          query: 'When is the dentist',
          recordings: recs,
          onPickRecent: (_) {},
          onOpenRecording: (_) {},
          onOpenLine: (_, _, _) {},
          onAsk: (id, q) => asked.add('just $id: $q'),
          onAskAcross: (q, scope) => asked.add('across ${scope.label}: $q'),
        ),
        overrides: [databaseProvider.overrideWithValue(db), clockProvider.overrideWithValue(() => now)],
      ));
      await settle(tester);
    }

    testWidgets('the row asks across all recordings; chips change where; Just asks one recording', (tester) async {
      final db = memoryDb();
      await pump(tester, [bulk, sync], db);
      // One text run (QA-113 B3): large text can't leave "Across all… , with sources".
      expect(find.text('Across all recordings, with sources'), findsOneWidget);
      expect(find.bySemanticsLabel('Ask holo: When is the dentist. Across all recordings, with sources'), findsOneWidget);
      for (final chip in ['All', 'Last 7 days', 'Last 30 days']) {
        expect(find.text(chip), findsOneWidget, reason: chip);
      }
      expect(find.text('Just “Weekly sync'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel(RegExp('^Ask holo: When is the dentist')));
      await tester.tap(find.text('Last 7 days'));
      await tester.pump();
      expect(find.text('Across the last 7 days, with sources'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(RegExp('^Ask holo: When is the dentist')));
      await tester.tap(find.text('Just “Weekly sync'));
      expect(asked, [
        'across All recordings: When is the dentist',
        'across Last 7 days: When is the dentist',
        'just s: When is the dentist',
      ]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    });

    testWidgets('QA-113 (b): Just stays inside the days chip, and hides when nothing there is transcribed', (tester) async {
      final db = memoryDb();
      final old = _rec('o', 'Old memo', transcribed: true, day: 1);
      // Nov 9 is 11 days before the 20th: in the last 30 days, not the last 7.
      await pump(tester, [bulk, sync, old], db, today: DateTime(2026, 11, 20, 9));
      expect(find.text('Just “Weekly sync'), findsOneWidget, reason: 'All: the newest transcribed');
      await tester.tap(find.text('Last 7 days'));
      await tester.pump();
      expect(find.textContaining('Just “'), findsNothing, reason: 'nothing transcribed in the last 7 days');
      expect(find.text('Across the last 7 days, with sources'), findsOneWidget, reason: 'the Ask row stays');
      await tester.tap(find.text('Last 30 days'));
      await tester.pump();
      expect(find.text('Just “Weekly sync'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    });

    testWidgets('QA-113 (c): before typing, "Your questions across recordings" reopens past questions', (tester) async {
      final db = memoryDb();
      Future<void> body() async {
        await tester.pumpWidget(testApp(
          HomeSearchBody(
            query: '',
            recordings: [sync],
            onPickRecent: (_) {},
            onOpenRecording: (_) {},
            onOpenLine: (_, _, _) {},
            onAsk: (_, _) {},
            onAskAcross: (_, _) {},
            onOpenAskHistory: () => asked.add('history'),
          ),
          overrides: [databaseProvider.overrideWithValue(db)],
        ));
        await settle(tester);
      }

      SharedPreferences.setMockInitialValues({});
      asked = [];
      await body();
      expect(find.text('Your questions across recordings'), findsNothing, reason: 'nothing asked yet');

      // One write per runAsync, frames between: the live count re-queries in
      // the test's fake zone, and a second real-zone write would wait on it.
      Future<void> add(String id, String role, {String thread = 'th'}) async {
        await tester.runAsync(() => db.insertLibraryMessage(
            LibraryMessagesCompanion.insert(id: id, threadId: thread, role: role, content: 'x', model: 'gpt-6-luna')));
        await settle(tester);
      }

      for (final t in ['th', 'th2']) {
        await tester.runAsync(() => db.insertLibraryThread(LibraryThreadsCompanion.insert(id: t, scope: '{"kind":"all"}')));
        await settle(tester);
      }
      // The count is of conversations: a follow-up (q2) doesn't add one.
      for (final (id, role) in [('q1', 'user'), ('a1', 'assistant'), ('q2', 'user')]) {
        await add(id, role);
      }
      await add('q3', 'user', thread: 'th2');
      // Live while search stays open (QA-113 r2: it stayed at 9 after 2 more).
      expect(find.text('Your questions across recordings'), findsOneWidget);
      expect(find.text('2 questions', findRichText: true), findsOneWidget);
      await tester.runAsync(() => db.insertLibraryThread(LibraryThreadsCompanion.insert(id: 'th3', scope: '{"kind":"all"}')));
      await settle(tester);
      await add('q4', 'user', thread: 'th3');
      expect(find.text('3 questions', findRichText: true), findsOneWidget);
      await tester.tap(find.text('Your questions across recordings'));
      expect(asked, ['history']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    });

    testWidgets('nothing transcribed: the row says so, no chips, no Just', (tester) async {
      final db = memoryDb();
      await pump(tester, [bulk], db);
      expect(find.text('Transcribe a recording first to ask about it'), findsOneWidget);
      expect(find.text('Last 7 days'), findsNothing);
      expect(find.textContaining('Just “'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    });
  });

  // ------------------------------------------------------------------ B5
  group('B5 one-time notifications hint on Transcribe', () {
    late GlassToasts toasts;
    late List<String> calls;
    late PermissionStatus status;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      toasts = GlassToasts();
      calls = [];
      status = PermissionStatus.denied;
      JobNotifications.appVisible = () => true;
      NotificationHint.status = () async => status;
      NotificationHint.request = () async {
        calls.add('request');
        return status;
      };
      NotificationAccess.openSettings = () async => calls.add('settings');
      NotificationAccess.sdkInt = () async => 34;
    });

    test('notifications off: one toast with Allow, then never again', () async {
      await NotificationHint.maybeShow(toasts);
      final t = toasts.toasts.single;
      expect((t.message, t.sub, t.action?.label), ('Transcribing', 'Turn on notifications to know when it’s ready', 'Allow'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.notificationHintShown), isTrue);

      final again = GlassToasts();
      await NotificationHint.maybeShow(again);
      expect(again.toasts, isEmpty);
    });

    test('notifications allowed: no toast, and the hint stays available', () async {
      status = PermissionStatus.granted;
      await NotificationHint.maybeShow(toasts);
      expect(toasts.toasts, isEmpty);
      expect((await SharedPreferences.getInstance()).getBool(PrefKeys.notificationHintShown), isNull);
    });

    test('holo not on screen (widget, auto-transcribe in the background): no toast', () async {
      JobNotifications.appVisible = () => false;
      await NotificationHint.maybeShow(toasts);
      expect(toasts.toasts, isEmpty);
    });

    test('Allow asks Android while it still will, else opens the notification settings', () async {
      await NotificationHint.allow();
      expect(calls, ['request']);
      calls.clear();
      status = PermissionStatus.permanentlyDenied;
      await NotificationHint.allow();
      expect(calls, ['settings']);
    });

    // Old-Android QA: before Android 13 there is no prompt, and the status is
    // a plain "denied", so asking again did nothing.
    test('Android 12 and older: Allow opens holo’s notification settings, never a request', () async {
      NotificationAccess.sdkInt = () async => 29;
      await NotificationHint.allow();
      expect(calls, ['settings']);
      calls.clear();
      NotificationAccess.sdkInt = () async => 24;
      await NotificationHint.allow();
      expect(calls, ['settings']);
    });

    test('startTranscription shows it (the path every Transcribe / Retry / import takes)', () async {
      final db = memoryDb();
      SharedPreferences.setMockInitialValues({'data_use_consent': true});
      final container = dbContainer(db);
      await seedRecording(db, 'r1', title: 'Weekly sync', audioPath: '/nope/r1.m4a');
      await container.read(backgroundTranscriptionProvider.notifier).startTranscription('r1');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(container.read(glassToastsProvider).toasts.map((t) => t.message), contains('Transcribing'));
      container.dispose();
      await db.close();
    });
  });
}
