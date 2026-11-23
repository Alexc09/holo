// The recording page's Transcribe (user decisions, 2026-11-22):
// - a long-press opens "Transcribe with…", the speech-to-text menu of
//   Settings › Models & defaults: cloud models (no key: greyed, Needs a key),
//   and on a phone that can run phone AI the phone's speech model, which
//   can't be picked until it's on the phone; a pick becomes the default
//   (pickJobModel) and the page then transcribes; a pick Where AI runs
//   doesn't allow asks "Switch to Both?" first, and transcribes only after
//   Switch to Both;
// - while the recording is transcribed the button is Stop transcribing, and
//   Stopping… after a tap.
// Names: common American first names only (user rule).
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/providers/ai_place_settings.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/transcription_service.dart';
import 'package:holo/features/transcription/widgets/transcribe_with_menu.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart';
import 'package:holo/features/transcription/widgets/transcription_progress_indicator.dart';

import 'support/app_harness.dart' show memoryDb;
import 'support/platform_mocks.dart' show installChannelMocks, mockStorage;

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
    root = Directory.systemTemp.createTempSync('transcribe_with');
    db = memoryDb();
    toasts = GlassToasts();
    PhoneAiSupport.instance = PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
  });
  tearDown(() {
    PhoneAiSupport.instance = const PhoneAiSupport();
    root.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The real Settings in the cloud with Gemini today, Gemini and Meta keys
  /// (none for OpenAI or Deepgram), no phone model downloaded, and the
  /// Transcribe card whose long-press runs [pickModelToTranscribe]. With
  /// [place] on this phone, the phone speech model is today's pick.
  Future<ProviderContainer> pump(WidgetTester tester,
      {required void Function(bool) onPicked, VoidCallback? onTap, AiPlace place = AiPlace.cloud}) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1080, 2340);
    addTearDown(tester.view.reset);
    mockStorage(
      prefs: {
        PrefKeys.dataUseConsent: true,
        PrefKeys.aiPlace: place.name,
        PrefKeys.defaultTranscriptionModel:
            place == AiPlace.phone ? AppConstants.transcriptionModelLocal : AppConstants.transcriptionModelGemini,
      },
      keys: {'gemini_api_key': 'g', 'meta_api_key': 'm'},
    );
    final c = ProviderContainer(overrides: [
      primedAiPlaceProvider.overrideWithValue(place),
      databaseProvider.overrideWithValue(db),
      localModelsProvider.overrideWith(
          (ref) => LocalModelsNotifier(store: () async => LocalModelStore(Directory('${root.path}/m')), wifi: _Wifi())),
      ...aiPlaceSettingsOverrides,
    ]);
    await tester.runAsync(() => c.read(settingsProvider.future));
    await tester.runAsync(() => c.read(phoneAiSupportProvider.future));
    // Loaded, as Home has it by then (while loading, a phone model can be picked).
    c.listen(localModelsProvider, (_, _) {});
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        builder: (context, child) => ToastHost(controller: toasts, child: child!),
        home: Scaffold(
          body: Center(
            child: Consumer(
              builder: (context, ref, _) => TranscribeCta(
                providerLabel: 'Gemini',
                modelLabel: 'Gemini 3.5 Transcribe',
                estimate: null,
                onTranscribe: onTap ?? () {},
                onPickModel: (origin) async => onPicked(await pickModelToTranscribe(context, ref, origin: origin)),
              ),
            ),
          ),
        ),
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

  testWidgets('long-press Transcribe: every speech model; a pick becomes the default, then it transcribes',
      (tester) async {
    bool? picked;
    var taps = 0;
    final c = await pump(tester, onPicked: (v) => picked = v, onTap: () => taps++);

    await tester.longPress(find.text('Transcribe'));
    await settle(tester);
    expect(find.text('Transcribe with…'), findsOneWidget);
    expect(find.text('Also becomes the default in Settings › Models & defaults.'), findsOneWidget);
    for (final m in AppConstants.transcriptionModels) {
      expect(find.text(m.displayName), findsWidgets, reason: m.displayName);
    }
    expect(find.textContaining('Needs a key'), findsWidgets, reason: 'OpenAI and Deepgram have no key');
    final phone = phoneModelFacts.speechModels.first.name;
    expect(find.text(phone), findsOneWidget, reason: 'the phone model is listed');
    // Not on the phone: greyed, its line says why.
    expect(find.textContaining('Not downloaded'), findsWidgets);
    expect(
        tester.widgetList<Opacity>(find.ancestor(of: find.text(phone), matching: find.byType(Opacity))).map((o) => o.opacity),
        contains(.45));

    await tester.ensureVisible(find.text('Muse Voice Transcribe 1.0'));
    await settle(tester);
    await tester.tap(find.text('Muse Voice Transcribe 1.0'));
    await settle(tester);
    expect(picked, isTrue);
    expect(taps, 0, reason: 'a long-press is not a tap');
    expect(c.read(settingsProvider).valueOrNull?.defaultTranscriptionModel, 'muse-voice-transcribe-1.0');
    expect([...toasts.toasts, ...toasts.queued].map((t) => t.message), contains('Model saved'));
    await done(tester, c);
  });

  testWidgets('closed without a pick: nothing changes, nothing starts', (tester) async {
    bool? picked;
    final c = await pump(tester, onPicked: (v) => picked = v);
    await tester.longPress(find.text('Transcribe'));
    await settle(tester);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(picked, isFalse);
    expect(c.read(settingsProvider).valueOrNull?.defaultTranscriptionModel, AppConstants.transcriptionModelGemini);
    await done(tester, c);
  });

  testWidgets('on this phone only: a cloud pick asks "Switch to Both?" and transcribes only after Switch to Both',
      (tester) async {
    bool? picked;
    final c = await pump(tester, onPicked: (v) => picked = v, place: AiPlace.phone);
    Future<void> pickMuse() async {
      picked = null;
      await tester.longPress(find.text('Transcribe'));
      await settle(tester);
      await tester.ensureVisible(find.text('Muse Voice Transcribe 1.0'));
      await settle(tester);
      await tester.tap(find.text('Muse Voice Transcribe 1.0'));
      await settle(tester);
      expect(find.text(AppText.switchToBothTitle), findsOneWidget);
      expect(find.text(AppText.switchToBothCloudAudio('Muse Voice Transcribe 1.0', 'Meta')), findsOneWidget);
      expect(picked, isNull, reason: 'nothing starts before the answer');
    }

    await pickMuse();
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(picked, isFalse, reason: 'Cancel: no transcription');
    expect(c.read(aiPlaceProvider), AiPlace.phone);
    expect(c.read(settingsProvider).valueOrNull?.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);

    await pickMuse();
    await tester.tap(find.text('Switch to Both'));
    await settle(tester);
    expect(picked, isTrue, reason: 'Switch to Both: it transcribes');
    expect(c.read(aiPlaceProvider), AiPlace.both);
    expect(c.read(settingsProvider).valueOrNull?.defaultTranscriptionModel, 'muse-voice-transcribe-1.0');
    await done(tester, c);
  });

  testWidgets('while transcribing the button is Stop transcribing, then Stopping…', (tester) async {
    var stops = 0;
    Future<void> card({required bool stopping}) => tester.pumpWidget(MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.light),
          home: Scaffold(
            body: TranscriptionProgressIndicator(
              progress: const TranscriptionProgress(phase: TranscriptionPhase.processing, progress: .4),
              elapsed: const Duration(seconds: 12),
              onStop: () => stops++,
              stopping: stopping,
            ),
          ),
        ));
    await card(stopping: false);
    await tester.tap(find.text('Stop transcribing'));
    expect(stops, 1);

    await card(stopping: true);
    expect(find.text('Stop transcribing'), findsNothing);
    await tester.tap(find.text('Stopping…'));
    expect(stops, 1, reason: 'greyed while it stops');
    await tester.pumpWidget(const SizedBox());
  });
}
