// Settings › Models & defaults after emulator QA of 1.1.8 (2026-11-23):
// - B2: Cancel on "Switch to Both?" left the menu showing the cancelled
//   model, though the saved pick was unchanged.
// - B1: chat and Ask hung on the summary model's key: with an OpenAI key and
//   Summaries on the phone (or a keyless Gemini), the Chat menu was hidden
//   behind "Needs a cloud key", whose Add key opened OpenAI, already
//   connected. Now the Chat menu shows, and a keyless chat pick says so
//   under it with Add key for its own provider.
// - N1: On this phone only, chat and Ask can't run: the Chat menu gives way
//   to "AI runs on this phone only" with Switch to Both.
// - Ask for known speakers (iPhone test, 2026-12-02): it showed off while
//   Auto-transcribe was off, then on as soon as Auto-transcribe was turned
//   on (its saved default), so one switch seemed to turn on another. Now it
//   is greyed but shows its saved value, and nothing flips.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_switch.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/providers/ai_place_settings.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/models_page.dart';
import 'package:holo/features/transcription/providers/phone_ai_view.dart' show chatKeyModelProvider, cloudKeyModelProvider;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart' show memoryDb;
import 'support/phone_ai_fakes.dart' show speechPackIds, tagsPackIds;
import 'support/platform_mocks.dart' show installChannelMocks;

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late AppDatabase db;
  late GlassToasts toasts;

  setUp(() {
    installChannelMocks();
    KeyHealth.resetForTest();
    root = Directory.systemTemp.createTempSync('chat_cancel');
    // The phone's speech and tags models are on the phone.
    final store = LocalModelStore(Directory('${root.path}/m'));
    for (final id in [...speechPackIds, ...tagsPackIds]) {
      File('${store.dirOf(phoneModelFacts.pack(id)!).path}/.ok').createSync(recursive: true);
    }
    db = memoryDb();
    toasts = GlassToasts();
    PhoneAiSupport.instance = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
  });
  tearDown(() {
    PhoneAiSupport.instance = const PhoneAiSupport();
    root.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Models & defaults with phone AI, Where AI runs [place], an OpenAI key
  /// only, and [prefs].
  Future<ProviderContainer> pump(WidgetTester tester, {required AiPlace place, Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true, PrefKeys.aiPlace: place.name, ...prefs});
    FlutterSecureStorage.setMockInitialValues({'openai_api_key': 'sk-test'});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 4000);
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      localModelsProvider.overrideWith(
          (ref) => LocalModelsNotifier(store: () async => LocalModelStore(Directory('${root.path}/m')), wifi: _Wifi())),
      phoneAiSupportProvider.overrideWith((ref) async => true),
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
      ...aiPlaceSettingsOverrides,
    ]);
    await tester.runAsync(() => c.read(settingsProvider.future));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        builder: (context, child) => ToastHost(controller: toasts, child: child!),
        home: const ModelsPage(),
      ),
    ));
    await settle(tester);
    return c;
  }

  Future<void> done(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(db.close);
    c.dispose();
  }

  Finder field(String label) =>
      find.byWidgetPredicate((w) => w is RichSelect<AIModel> && w.semanticLabel == label);

  /// The model name the closed field shows.
  bool fieldShows(String label, String name) =>
      find.descendant(of: field(label), matching: find.text(name)).evaluate().isNotEmpty;

  testWidgets('B2: Cancel on "Switch to Both?" leaves the menu on the saved pick', (tester) async {
    final c = await pump(tester, place: AiPlace.phone, prefs: {
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      PrefKeys.defaultTagModel: AppConstants.tagModelLocal,
      PrefKeys.defaultSummaryModel: AppConstants.roughNotesModelLocal,
    });
    expect(fieldShows('Tags and gists model', 'LFM2.5 1.2B'), isTrue);

    for (final close in ['Cancel', 'scrim']) {
      await tester.ensureVisible(field('Tags and gists model'));
      await tester.tap(field('Tags and gists model'));
      await settle(tester);
      await tester.ensureVisible(find.text('GPT-6 Luna').last);
      await tester.tap(find.text('GPT-6 Luna').last);
      await settle(tester);
      expect(find.text(AppText.switchToBothTitle), findsOneWidget);
      if (close == 'Cancel') {
        await tester.tap(find.text('Cancel'));
      } else {
        await tester.tapAt(const Offset(10, 10));
      }
      await settle(tester);
      expect(find.text(AppText.switchToBothTitle), findsNothing);

      expect(c.read(settingsProvider).requireValue.defaultTagModel, AppConstants.tagModelLocal);
      expect(c.read(aiPlaceProvider), AiPlace.phone);
      expect(fieldShows('Tags and gists model', 'GPT-6 Luna'), isFalse, reason: '$close: the cancelled pick must not show');
      expect(fieldShows('Tags and gists model', 'LFM2.5 1.2B'), isTrue, reason: '$close: the saved pick shows');
    }
    await done(tester, c);
  });

  testWidgets('B1: Both, OpenAI key, Summaries on the phone, Chat on keyless Gemini: the Chat menu shows', (tester) async {
    final c = await pump(tester, place: AiPlace.both, prefs: {
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      PrefKeys.defaultSummaryModel: AppConstants.roughNotesModelLocal,
      PrefKeys.defaultChatModel: AppConstants.defaultChatModel,
    });
    expect(c.read(chatKeyModelProvider).apiProvider, ApiProvider.gemini);

    expect(field('Chat model'), findsOneWidget, reason: 'the menu, so an OpenAI chat model can be picked');
    expect(find.text('Needs a cloud key'), findsNothing);
    expect(find.text('No Google Gemini key yet'), findsOneWidget, reason: 'the key the chat pick is missing');
    // Chat and Ask: the chat model's key decides, and Add key goes to Gemini.
    expect(c.read(cloudAiLockProvider), CloudAiLock.needsKey);
    expect(c.read(summaryAiLockProvider), CloudAiLock.open, reason: 'the phone summary model needs no key');

    // An OpenAI chat pick opens chat and Ask; a keyless Gemini summary pick
    // locks summaries only, and its Add key goes to Gemini.
    await tester.runAsync(() async {
      await c.read(settingsProvider.notifier).saveModel(PrefKeys.defaultChatModel, 'gpt-6-luna');
      await c.read(settingsProvider.notifier).saveModel(PrefKeys.defaultSummaryModel, AppConstants.defaultSummaryModel);
    });
    await settle(tester);
    expect(c.read(cloudAiLockProvider), CloudAiLock.open);
    expect(c.read(summaryAiLockProvider), CloudAiLock.needsKey);
    expect(c.read(cloudKeyModelProvider).apiProvider, ApiProvider.gemini);
    expect(field('Chat model'), findsOneWidget);
    await done(tester, c);
  });

  testWidgets('N1: On this phone, the Chat menu gives way to "Local models don’t support chat." with Switch to Both',
      (tester) async {
    final c = await pump(tester, place: AiPlace.phone, prefs: {
      PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
      PrefKeys.defaultSummaryModel: AppConstants.roughNotesModelLocal,
      PrefKeys.defaultChatModel: 'gpt-6-luna',
    });
    expect(field('Chat model'), findsNothing, reason: 'chat can\'t run on this phone only, key or not');
    final row = find.byKey(const ValueKey('chat-phone-only'));
    expect(find.descendant(of: row, matching: find.text('Chat and Ask')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text(AppText.phoneOnlyChatNote)), findsOneWidget);
    // In the notes' font, not the bigger body text (user, 2026-11-25).
    final note = tester.widget<Text>(find.descendant(of: row, matching: find.text(AppText.phoneOnlyChatNote)));
    final ctx = tester.element(row);
    expect(note.style?.fontSize, ctx.holo.textStyles.caption.fontSize);
    await tester.ensureVisible(find.descendant(of: row, matching: find.text(AppText.switchToBoth)));
    await tester.tap(find.descendant(of: row, matching: find.text(AppText.switchToBoth)));
    await settle(tester);
    expect(c.read(aiPlaceProvider), AiPlace.both);
    expect(field('Chat model'), findsOneWidget, reason: 'Both: the Chat menu is back');
    await done(tester, c);
  });

  GlassSwitch switchOf(String label) =>
      find.byWidgetPredicate((w) => w is GlassSwitch && w.semanticLabel == label).evaluate().single.widget as GlassSwitch;

  for (final saved in [true, false]) {
    testWidgets('Ask for known speakers ${saved ? 'on' : 'off'}: greyed with its saved value, unchanged by Auto-transcribe',
        (tester) async {
      final c = await pump(tester, place: AiPlace.phone, prefs: {
        PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal,
        PrefKeys.autoTranscribe: false,
        PrefKeys.askWhoWasSpeaking: saved,
      });
      const ask = 'Ask for known speakers';
      expect(switchOf(ask).value, saved, reason: 'greyed, but shows what is saved');
      expect(switchOf(ask).onChanged, isNull, reason: 'greyed while Auto-transcribe is off');
      expect(find.text('Only works with Auto-transcribe on. Turn it on above first.'), findsOneWidget);

      final auto = find.byWidgetPredicate((w) => w is GlassSwitch && w.semanticLabel == 'Auto-transcribe after recording');
      await tester.ensureVisible(auto);
      await tester.tap(auto);
      await settle(tester);
      expect(c.read(settingsProvider).requireValue.autoTranscribe, isTrue);
      expect(switchOf(ask).value, saved, reason: 'turning Auto-transcribe on must not seem to flip it');
      expect(switchOf(ask).onChanged, isNotNull);
      expect(c.read(settingsProvider).requireValue.askWhoWasSpeaking, saved);
      await done(tester, c);
    });
  }
}
