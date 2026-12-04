// Settings › Tags › Re-tag all recordings with no key for the Tags and gists
// model works like a recording's Suggest tags: the key is named first (before
// the data-use question or the confirm), with Add key; in Both with a phone
// model ready, a dialog offers to re-tag these recordings on the phone, once
// (the pick stays). Never a run that fails on the missing key.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/settings/providers/retag_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/tags_page.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/seed.dart';

final _supported = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);

/// Records which model each tag run used.
class _FakeTagService extends TagService {
  final models = <String>[];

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
  late Directory root;
  late LocalLlm before;

  setUp(() {
    root = Directory.systemTemp.createTempSync('retag_no_key');
    before = LocalLlm.instance;
    FlutterSecureStorage.setMockInitialValues({});
    PhoneAiSupport.instance = _supported;
  });

  tearDown(() {
    LocalLlm.instance = before;
    PhoneAiSupport.instance = const PhoneAiSupport();
    root.deleteSync(recursive: true);
  });

  void phoneModel({required bool downloaded}) {
    final store = LocalModelStore(Directory('${root.path}/models'));
    if (downloaded) File('${store.dirOf(phoneModelFacts.defaultTextPack!).path}/.ok').createSync(recursive: true);
    LocalLlm.instance = LocalLlm(store: () async => store, settings: () async => const LocalAiSettings(threads: 1));
  }

  Future<void> settle(WidgetTester tester) async {
    await settleAsync(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settleAsync(tester);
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
        home: GlassToastsScope(controller: toasts, child: const TagsPage()),
      ),
    ));
    await settleAsync(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(TagsPage)));
    return (fake, toasts, db, container);
  }

  Future<void> tapRetag(WidgetTester tester) async {
    final button = find.text('Re-tag all recordings');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> teardown(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    await tester.runAsync(db.close);
  }

  testWidgets('Both, a phone model ready: "No … key yet" offers Tag on this phone for these recordings; '
      'no data-use question; the pick stays', (tester) async {
    SharedPreferences.setMockInitialValues({PrefKeys.aiPlace: AiPlace.both.name, 'data_use_consent': false});
    await tester.runAsync(() async => phoneModel(downloaded: true));
    final (fake, _, db, container) = await pump(tester);
    await tapRetag(tester);
    expect(find.text('No Google Gemini key yet'), findsOneWidget,
        reason: 'it asked data-use consent first, then failed on "Add your Google Gemini key first"');
    expect(find.textContaining('suggest tags for these recordings'), findsOneWidget);
    expect(find.text('Tag on this phone'), findsOneWidget);
    expect(find.text('Agree & continue'), findsNothing, reason: 'nothing would be sent');
    await tester.tap(find.text('Tag on this phone'));
    await settle(tester);
    expect(find.text('Agree & continue'), findsNothing, reason: 'a phone run sends nothing');
    expect(find.text('Re-tag 1 recording?'), findsOneWidget);
    await tester.tap(find.text('Re-tag all'));
    await settle(tester);
    for (var i = 0; i < 20 && container.read(retagProvider).isRunning; i++) {
      await settle(tester);
    }
    expect(fake.models, [AppConstants.tagModelQwen], reason: 'the phone model the user picked, this batch only');
    expect(container.read(retagProvider).error, isNull);
    expect(container.read(settingsProvider).valueOrNull?.defaultTagModel, AppConstants.defaultTagModel,
        reason: 'the Tags and gists pick stays');
    await teardown(tester, db);
  });

  testWidgets('in the cloud: a toast names the key with Add key; no data-use question, no confirm, no run',
      (tester) async {
    SharedPreferences.setMockInitialValues({'data_use_consent': false});
    await tester.runAsync(() async => phoneModel(downloaded: true));
    final (fake, toasts, db, container) = await pump(tester);
    await tapRetag(tester);
    expect(find.text('Agree & continue'), findsNothing);
    expect(find.text('Tag on this phone'), findsNothing, reason: 'the cloud allows no phone model');
    expect(find.textContaining('Re-tag 1 recording'), findsNothing);
    final toast = toasts.toasts.single;
    expect(toast.message, 'No Google Gemini key yet');
    expect(toast.action?.label, 'Add key');
    expect(fake.models, isEmpty);
    expect(container.read(retagProvider).isRunning, isFalse);
    await teardown(tester, db);
  });

  testWidgets('Both, no phone model: the same toast, no phone offer', (tester) async {
    SharedPreferences.setMockInitialValues({PrefKeys.aiPlace: AiPlace.both.name, 'data_use_consent': true});
    await tester.runAsync(() async => phoneModel(downloaded: false));
    final (fake, toasts, db, _) = await pump(tester);
    await tapRetag(tester);
    expect(find.text('Tag on this phone'), findsNothing);
    expect(find.textContaining('Re-tag 1 recording'), findsNothing);
    expect(toasts.toasts.single.message, 'No Google Gemini key yet');
    expect(fake.models, isEmpty);
    await teardown(tester, db);
  });
}
