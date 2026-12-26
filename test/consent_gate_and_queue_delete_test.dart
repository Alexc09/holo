// QA (core) bugs 1 and 2.
// 1: with data use declined (or never agreed), nothing that sends audio or
//    text to an AI provider may run: no queued "Waiting to upload" job, no
//    summary, no tags, no re-tag. A tapped action asks first with the same
//    disclosure (ensureDataUseConsent).
// 2: deleting a recording that waits for a connection takes it out of the
//    line, so the offline banner and the "Waiting for a connection"
//    notification go with it.
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/services/network_status.dart';
import 'package:holo/core/services/unfinished_audio.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/about_page.dart';
import 'package:holo/features/settings/widgets/data_use_disclosure.dart';
import 'package:holo/features/transcription/services/background_summary_manager.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';

import 'support/fake_http.dart';
import 'unfinished_audio_test.dart' show unfinishedM4a;
import 'support/platform_mocks.dart';
import 'support/app_harness.dart';
import 'support/seed.dart';
import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();

  late AppDatabase db;
  late FakeConnectivity net;
  late _Backend backend;
  late ProviderContainer container;

  ProviderContainer make({SettingsState? settings}) => dbContainer(db, [
        connectivitySourceProvider.overrideWithValue(net),
        if (settings != null) settingsProvider.overrideWith(() => _Fixed(settings)),
      ]);

  setUp(() async {
    mockStorage(keys: {'openai_api_key': 'sk-consent'});
    await BackgroundWorkKeeper.resetForTest();
    backend = _Backend();
    BackgroundWorkKeeper.backend = backend;
    BackgroundWorkKeeper.minUpdateInterval = Duration.zero;
    BackgroundWorkKeeper.stopGrace = Duration.zero;
    http.reset();
    db = memoryDb();
    net = FakeConnectivity();
    container = make();
    container.listen(recordingsProvider, (_, _) {});
    container.listen(isOnlineProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await net.close();
    await db.close();
    await BackgroundWorkKeeper.resetForTest();
    BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
  });

  Future<void> consent(bool agreed) async =>
      (await SharedPreferences.getInstance()).setBool(PrefKeys.dataUseConsent, agreed);

  Future<void> insert(String id, {bool transcript = false}) async {
    await db.insertRecording(RecordingsCompanion(
      id: Value(id),
      title: Value('Rec $id'),
      audioFilePath: Value('/nowhere/$id.m4a'),
      durationMs: const Value(60000),
    ));
    if (transcript) {
      await seedTranscript(db, id, id: 't-$id', fullText: 'We need a budget. The budget is approved.');
    }
  }

  TranscriptionStatus status(String id) => container.read(transcriptionStatusProvider(id));

  group('bug 1: declined data use sends nothing', () {
    test('Transcribe offline without consent is not queued as "Waiting to upload"', () async {
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();

      await manager.startTranscription('a');
      await pumpEventQueue();

      expect(manager.getTask('a'), isNull);
      expect(status('a').state, TranscriptionState.notTranscribed);
      expect(container.read(transcriptionsWaitingForConnectionProvider), 0);
      expect(container.read(offlineNoticeProvider)?.label, 'Offline');
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    });

    test('Transcribe online without consent makes no request', () async {
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      await manager.startTranscription('a');
      await pumpEventQueue();
      expect(manager.getTask('a'), isNull);
      expect(http.requests, isEmpty);
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle);
    });

    test('a queued job whose consent was withdrawn never runs', () async {
      await consent(true);
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();
      await manager.startTranscription('a');
      expect(status('a').isWaitingForNetwork, isTrue);

      // Onboarding replay › Decline while it waits.
      await consent(false);
      net.set(true);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(manager.getTask('a'), isNull);
      expect(status('a').state, TranscriptionState.notTranscribed);
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle, reason: 'not "failed", not "transcribing"');
      expect(http.requests, isEmpty);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    });

    test('Retry without consent is not queued either', () async {
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      await manager.retryTranscription('a');
      await pumpEventQueue();
      expect(manager.getTask('a'), isNull);
      expect(http.requests, isEmpty);
    });

    test('a summary without consent is not started', () async {
      await insert('a', transcript: true);
      await container.read(backgroundSummaryProvider.notifier)
          .startSummary('a', modelId: AppConstants.defaultSummaryModel);
      await pumpEventQueue();
      expect(container.read(backgroundSummaryProvider)['a'], isNull);
      expect(http.requests, isEmpty);
      expect((await db.getTranscriptForRecording('a'))!.summaryStatus, SummaryStatus.idle);
    });

    test('auto-tag after a job does not send without consent', () async {
      container.dispose();
      container = make(
        settings: const SettingsState(autoTag: true, defaultTagModel: 'gpt-6-luna', configuredTags: ['budget']),
      );
      await insert('a', transcript: true);
      await container.read(settingsProvider.future);
      final chat = _CountingChat();
      await container.read(backgroundTranscriptionProvider.notifier).autoTagForTest('a', chat);
      expect(chat.calls, 0);
      expect(await db.getTagsForRecording('a'), isEmpty);
    });

    test('Re-tag all does not send without consent', () async {
      SharedPreferences.setMockInitialValues({'configured_tags': ['budget'], 'auto_tag': true});
      await insert('a', transcript: true);
      await container.read(settingsProvider.future);
      await container.read(retagProvider.notifier).startRetag();
      expect(http.requests, isEmpty);
      expect(container.read(retagProvider).isRunning, isFalse);
    });

    test('with consent the job is queued as before', () async {
      await consent(true);
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();
      await manager.startTranscription('a');
      expect(status('a').isWaitingForNetwork, isTrue);
      expect(container.read(offlineNoticeProvider)?.label, 'Offline · 1 recording waiting to upload');
    });
  });

  group('bug 1: the tapped action asks with the onboarding disclosure', () {
    Widget app(void Function(bool) onResult) => MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => onResult(await ensureDataUseConsent(context)),
                  child: const Text('Transcribe'),
                ),
              ),
            ),
          ),
        );

    testWidgets('no consent: the choice shows; Decline sends nothing and saves nothing', (tester) async {
      bool? result;
      await tester.pumpWidget(app((r) => result = r));
      await tester.tap(find.text('Transcribe'));
      await tester.pumpAndSettle();
      expect(find.text('How holo uses your data'), findsOneWidget);
      expect(find.text('Agree & continue'), findsOneWidget);
      await tester.tap(find.text('Decline'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.dataUseConsent), isNull);
    });

    testWidgets('Agree & continue saves consent with its time and carries on', (tester) async {
      bool? result;
      await tester.pumpWidget(app((r) => result = r));
      await tester.tap(find.text('Transcribe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Agree & continue'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.dataUseConsent), isTrue);
      expect(prefs.getString(PrefKeys.dataUseConsentAt), isNotNull);
    });

    testWidgets('consent on file: no dialog', (tester) async {
      SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true});
      bool? result;
      await tester.pumpWidget(app((r) => result = r));
      await tester.tap(find.text('Transcribe'));
      await tester.pumpAndSettle();
      expect(find.text('How holo uses your data'), findsNothing);
      expect(result, isTrue);
    });
  });

  group('Settings › About & privacy › Send data to AI providers', () {
    Future<void> pumpAbout(WidgetTester tester, {AiRouting? ai}) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(1080, 2340);
      addTearDown(tester.view.reset);
      // Unmount before the group's tearDown disposes the container, even
      // when an expectation failed.
      addTearDown(() => tester.pumpWidget(const SizedBox()));
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ProviderScope(
          overrides: [if (ai != null) aiRoutingProvider.overrideWithValue(ai)],
          child: MaterialApp(theme: AppTheme.fromMode(HoloThemeId.pastel), home: const AboutPage()),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> unpump(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('off: turning it on shows the onboarding choice, Agree saves it', (tester) async {
      await pumpAbout(tester);
      expect(find.text('Send data to AI providers'), findsOneWidget);
      expect(find.text('Recording still works. Transcripts, summaries and chat stay off.'), findsOneWidget);

      await tester.tap(find.text('Send data to AI providers'));
      await tester.pumpAndSettle();
      expect(find.text('Before anything leaves your phone, here’s what gets sent and where.'), findsOneWidget);
      await tester.tap(find.text('Agree & continue'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.dataUseConsent), isTrue);
      expect(find.textContaining('You agreed on '), findsOneWidget);
      expect(find.textContaining('Turn off to stop sending anything.'), findsOneWidget);
      await unpump(tester);
    });

    testWidgets('off: says what the phone’s own models still do', (tester) async {
      const phone = JobPlace.phone, cloud = JobPlace.cloud;
      final lines = {
        (phone, phone, phone): AppText.declinedPhoneSpeechTagsSummary,
        (phone, phone, cloud): AppText.declinedPhoneSpeechTags,
        (phone, cloud, phone): AppText.declinedPhoneSpeechSummary,
        (phone, cloud, cloud): AppText.declinedPhoneSpeech,
        (cloud, cloud, phone): AppText.declinedPhoneSummary,
        (cloud, cloud, cloud): 'Recording still works. Transcripts, summaries and chat stay off.',
      };
      for (final MapEntry(key: (speech, tags, summaries), value: line) in lines.entries) {
        await pumpAbout(tester,
            ai: AiRouting(
                place: AiPlace.both, speech: speech, tags: tags, summaries: summaries, lock: CloudAiLock.open));
        expect(find.text(line), findsOneWidget);
        await unpump(tester);
      }
    });

    testWidgets('on: turning it off withdraws at once, no dialog', (tester) async {
      SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true});
      await pumpAbout(tester);
      expect(find.textContaining('You agreed on '), findsOneWidget);
      await tester.tap(find.text('Send data to AI providers'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Before anything leaves your phone, here’s what gets sent and where.'), findsNothing,
          reason: 'withdrawing never asks');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PrefKeys.dataUseConsent), isFalse);
      expect(find.text('Recording still works. Transcripts, summaries and chat stay off.'), findsOneWidget);
    });

    // The queue part outside the widget tester: drift work started inside its
    // fake-async zone never completes.
    test('withdrawing empties the upload line and turns Auto-transcribe off', () async {
      SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true, PrefKeys.autoTranscribe: true});
      await insert('a');
      await container.read(settingsProvider.future);
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();
      await manager.startTranscription('a');
      expect(container.read(transcriptionsWaitingForConnectionProvider), 1);

      await withdrawDataUse(container.read);

      expect((await SharedPreferences.getInstance()).getBool(PrefKeys.dataUseConsent), isFalse);
      expect(container.read(transcriptionsWaitingForConnectionProvider), 0);
      expect(manager.getTask('a'), isNull);
      expect((await db.getRecording('a'))!.jobStatus, JobStatus.idle);
      expect(container.read(settingsProvider).valueOrNull?.autoTranscribe, isFalse);
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);

      net.set(true);
      await pumpEventQueue();
      expect(http.requests, isEmpty, reason: 'nothing runs once the network is back');
    });
  });

  group('bug 2: deleting a recording that waits to upload', () {
    test('clears the banner count and the notification', () async {
      await consent(true);
      await insert('a');
      await insert('b');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();
      await manager.startTranscription('a');
      await manager.startTranscription('b');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(container.read(offlineNoticeProvider)?.label, 'Offline · 2 recordings waiting to upload');

      await db.deleteRecording('a');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(manager.getTask('a'), isNull);
      expect(container.read(offlineNoticeProvider)?.label, 'Offline · 1 recording waiting to upload');
      expect(backend.text, isNot(contains('Rec a')));
      expect(backend.text, contains('Rec b'));

      await db.deleteRecording('b');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(container.read(offlineNoticeProvider)?.label, 'Offline');
      expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
      expect(backend.running, isFalse, reason: 'the notification is gone');

      // Back online: nothing runs for the deleted recordings.
      net.set(true);
      await pumpEventQueue();
      expect(http.requests, isEmpty);
    });

    test('Undo (swipe delete) puts a waiting job back in line', () async {
      await consent(true);
      await insert('a');
      final manager = container.read(backgroundTranscriptionProvider.notifier);
      net.set(false);
      await pumpEventQueue();
      await manager.startTranscription('a');

      expect(await manager.cancelQueued('a'), isTrue, reason: 'swipe: it was waiting');
      expect(container.read(offlineNoticeProvider)?.label, 'Offline');
      expect(await manager.cancelQueued('a'), isFalse, reason: 'nothing left to take out');

      await manager.startTranscription('a'); // Undo
      expect(status('a').isWaitingForNetwork, isTrue);
      expect(container.read(offlineNoticeProvider)?.label, 'Offline · 1 recording waiting to upload');
    });
  });

  // 1.1.2 round 3 (F1): a recording cut off when Android closed holo has no
  // index (moov) and can't be decoded. Transcribe fails with the reason at
  // once and sends nothing.
  test('audio holo never finished: Transcribe fails with the reason, nothing uploaded', () async {
    final dir = await Directory.systemTemp.createTemp('unfinished_');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/cut.m4a';
    await File(path).writeAsBytes(unfinishedM4a());
    await db.insertRecording(RecordingsCompanion(
      id: const Value('u'),
      title: const Value('Standup (recovered)'),
      audioFilePath: Value(path),
    ));
    await consent(true);
    final manager = container.read(backgroundTranscriptionProvider.notifier);

    await manager.startTranscription('u');
    await pumpEventQueue();

    expect(http.requests, isEmpty);
    expect(manager.getTask('u'), isNull);
    expect(BackgroundWorkKeeper.hasActiveJobs, isFalse);
    expect(status('u').state, TranscriptionState.failed);
    expect(status('u').error, unfinishedAudioMessage);

    // Retry: the same, still nothing sent.
    await manager.retryTranscription('u');
    await pumpEventQueue();
    expect(http.requests, isEmpty);
    expect(status('u').error, unfinishedAudioMessage);
  });
}

class _Fixed extends SettingsNotifier {
  _Fixed(this.value);
  final SettingsState value;

  @override
  Future<SettingsState> build() async => value;
}

class _CountingChat extends ChatService {
  int calls = 0;

  @override
  Future<ChatReply> sendMessage(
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
  }) async {
    calls++;
    return (text: '["budget"]', inputTokens: 1, outputTokens: 1, billedModel: model, cacheWriteTokens: 0, cacheReadTokens: 0);
  }
}

class _Backend implements ForegroundServiceBackend {
  bool running = false;
  String? text;

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<bool> start({required String title, required String text, required String route}) async {
    running = true;
    this.text = text;
    return true;
  }

  @override
  Future<void> update({required String title, required String text, required String route}) async {
    this.text = text;
  }

  @override
  Future<void> stop() async {
    running = false;
    text = null;
  }
}
