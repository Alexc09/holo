// Where AI runs = Both with no key for a job's cloud pick: Summary and Tags
// work the same way. Each names the missing key with Add key and offers the
// phone's model as a visible choice, never a quiet swap; whether the summary
// may go to the phone never depends on the Speech to text pick; and Suggest
// tags checks the key before it asks about data use.
import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/settings/providers/retag_provider.dart' show tagServiceProvider;
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/widgets/tag_chips.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/seed.dart';

final _supported = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);

/// Records which model each Suggest tags run used.
class _FakeTagService extends TagService {
  final models = <String>[];

  @override
  Future<TagSuggestion> suggestTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    String? language,
  }) async {
    models.add(model);
    return TagSuggestion(tags: const ['launch'], inputTokens: 1, outputTokens: 1, billedModel: model);
  }

  @override
  Future<TagReply> generateTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    bool withGist = false,
    String? language,
    Duration? recordingLength,
    void Function(int done, int total)? onProgress,
    LocalJobStop? stop,
    bool localFirstPartOnly = false,
  }) async {
    models.add(model);
    return (
      tags: const ['launch'],
      gist: null,
      inputTokens: 1,
      outputTokens: 1,
      billedModel: model,
      cacheWriteTokens: 0,
      cacheReadTokens: 0,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('summaries: the lock follows only the summary key', () {
    CloudAiLock lockWith({required bool speechOnPhone}) {
      final c = ProviderContainer(overrides: [
        aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(AiPlace.both)),
        summaryKeyReadyProvider.overrideWithValue(false),
        summaryOnPhoneProvider.overrideWithValue(false),
        speechPickOnPhoneProvider.overrideWithValue(speechOnPhone),
      ]);
      addTearDown(c.dispose);
      return c.read(summaryAiLockProvider);
    }

    test('Both, no summary key: the same lock (and so the phone offer) for a cloud or a phone speech pick', () {
      expect(lockWith(speechOnPhone: false), CloudAiLock.needsKey,
          reason: 'a cloud speech pick used to open the lock, so Generate summary failed on the missing key');
      expect(lockWith(speechOnPhone: true), CloudAiLock.needsKey);
    });
  });

  group('Suggest tags without the tag model’s key', () {
    late Directory root;
    late LocalLlm before;

    setUp(() {
      root = Directory.systemTemp.createTempSync('both_no_key');
      before = LocalLlm.instance;
      FlutterSecureStorage.setMockInitialValues({});
      PhoneAiSupport.instance = _supported;
    });

    tearDown(() {
      LocalLlm.instance = before;
      PhoneAiSupport.instance = const PhoneAiSupport();
      root.deleteSync(recursive: true);
    });

    /// The default local text model downloaded (or not).
    void phoneModel({required bool downloaded}) {
      final store = LocalModelStore(Directory('${root.path}/models'));
      if (downloaded) File('${store.dirOf(phoneModelFacts.defaultTextPack!).path}/.ok').createSync(recursive: true);
      LocalLlm.instance = LocalLlm(store: () async => store, settings: () async => const LocalAiSettings(threads: 1));
    }

    Future<(_FakeTagService, GlassToasts, AppDatabase, ProviderContainer)> pump(WidgetTester tester) async {
      final db = memoryDb();
      await tester.runAsync(() async {
        await seedRecording(db, 'r1', title: 'Launch');
        await seedTranscript(db, 'r1', id: 't1', fullText: 'We launch Friday.');
      });
      final fake = _FakeTagService();
      final toasts = GlassToasts();
      await tester.pumpWidget(ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db), tagServiceProvider.overrideWithValue(fake)],
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          home: GlassToastsScope(
            controller: toasts,
            child: const Scaffold(body: TagChips(recordingId: 'r1', hasTranscript: true)),
          ),
        ),
      ));
      await settleAsync(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(TagChips)));
      return (fake, toasts, db, container);
    }

    Future<void> teardown(WidgetTester tester, AppDatabase db) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(db.close);
    }

    testWidgets('Both, a phone model ready: "No … key yet" offers Add key or Tag on this phone; no data-use question',
        (tester) async {
      SharedPreferences.setMockInitialValues({PrefKeys.aiPlace: AiPlace.both.name, 'data_use_consent': false});
      await tester.runAsync(() async => phoneModel(downloaded: true));
      final (fake, _, db, container) = await pump(tester);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await settleAsync(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settleAsync(tester);
      expect(find.text('No Google Gemini key yet'), findsOneWidget);
      expect(find.text('Add key'), findsOneWidget);
      expect(find.text('Tag on this phone'), findsOneWidget);
      expect(find.text('Agree & continue'), findsNothing, reason: 'nothing would be sent');
      expect(fake.models, isEmpty, reason: 'never a quiet swap or a run that fails on the key');
      await tester.tap(find.text('Tag on this phone'));
      await settleAsync(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settleAsync(tester);
      expect(fake.models, [AppConstants.tagModelQwen], reason: 'the phone model the user picked, this once');
      expect(find.text('Agree & continue'), findsNothing, reason: 'a phone job sends nothing');
      expect(container.read(settingsProvider).valueOrNull?.defaultTagModel, AppConstants.defaultTagModel,
          reason: 'the Tags and gists pick stays');
      await teardown(tester, db);
    });

    testWidgets('in the cloud: the key is named first (toast with Add key), then nothing, no data-use question',
        (tester) async {
      SharedPreferences.setMockInitialValues({'data_use_consent': false});
      await tester.runAsync(() async => phoneModel(downloaded: true));
      final (fake, toasts, db, _) = await pump(tester);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await settleAsync(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settleAsync(tester);
      expect(find.text('Agree & continue'), findsNothing,
          reason: 'it asked consent first, then said "No Gemini API key yet"');
      expect(find.text('Tag on this phone'), findsNothing, reason: 'the cloud allows no phone model');
      final toast = toasts.toasts.single;
      expect(toast.message, 'No Google Gemini key yet');
      expect(toast.action?.label, 'Add key');
      expect(fake.models, isEmpty);
      await teardown(tester, db);
    });

    testWidgets('Both, no phone model on the phone: the same toast, no phone offer', (tester) async {
      SharedPreferences.setMockInitialValues({PrefKeys.aiPlace: AiPlace.both.name, 'data_use_consent': true});
      await tester.runAsync(() async => phoneModel(downloaded: false));
      final (fake, toasts, db, _) = await pump(tester);
      unawaited(tester.state<TagChipsState>(find.byType(TagChips)).runAutoTag());
      await settleAsync(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await settleAsync(tester);
      expect(find.text('Tag on this phone'), findsNothing);
      expect(toasts.toasts.single.message, 'No Google Gemini key yet');
      expect(fake.models, isEmpty);
      await teardown(tester, db);
    });
  });
}
