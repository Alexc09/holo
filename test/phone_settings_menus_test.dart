// Settings on a phone that can run phone AI (1.1.8, port of holo v2's
// v2_phone_model_picks_test): the Local inference row after Models &
// defaults with its status, Where AI runs at the top of Models & defaults,
// and the phone's models first in the Transcription and Tagging menus,
// greyed "Not downloaded" (also inside a Delete's Undo window) until on the
// phone; a picked one stays picked and says so. Where PhoneAiSupport is
// false, Settings is exactly 1.1.7's: no row, no Where AI runs, no phone
// rows in any menu.
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/providers/ai_place_settings.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/models_page.dart';
import 'package:holo/features/settings/screens/settings_screen.dart';
import 'package:holo/features/settings/widgets/data_use_disclosure.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart' show memoryDb;
import 'support/platform_mocks.dart' show installChannelMocks;

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

/// The real notifier on an empty folder, whose state a test sets.
class _Models extends LocalModelsNotifier {
  _Models(Directory root) : super(store: () async => LocalModelStore(root), wifi: _Wifi());
  void put(LocalModelsState s) => state = s;
}

PhoneModelPack _pack(String id) => phoneModelFacts.pack(id)!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late AppDatabase db;
  late GlassToasts toasts;

  setUp(() {
    installChannelMocks();
    KeyHealth.resetForTest();
    FlutterSecureStorage.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('picks');
    db = memoryDb();
    toasts = GlassToasts();
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// [page] with phone AI [phoneAi] (PhoneAiSupport) and Where AI runs
  /// [place].
  Future<({ProviderContainer c, _Models models})> pump(
    WidgetTester tester,
    Widget page, {
    required bool phoneAi,
    AiPlace place = AiPlace.both,
    Map<String, Object> prefs = const {},
  }) async {
    SharedPreferences.setMockInitialValues({PrefKeys.dataUseConsent: true, PrefKeys.aiPlace: place.name, ...prefs});
    // Settings keeps a saved phone pick only where PhoneAiSupport says so.
    if (phoneAi) {
      PhoneAiSupport.instance =
          PhoneAiSupport(isAndroid: () => true, abi: () => Abi.androidArm64, androidSdk: () async => 34);
      addTearDown(() => PhoneAiSupport.instance = const PhoneAiSupport());
    }
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 4000);
    addTearDown(tester.view.reset);
    final m = _Models(Directory('${root.path}/models'));
    final c = ProviderContainer(overrides: [
      databaseProvider.overrideWithValue(db),
      localModelsProvider.overrideWith((ref) => m),
      phoneAiSupportProvider.overrideWith((ref) async => phoneAi),
      aiPlaceProvider.overrideWith((ref) => AiPlaceNotifier.fixed(place)),
      ...aiPlaceSettingsOverrides,
    ]);
    await tester.runAsync(() => c.read(settingsProvider.future));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        builder: (context, child) => ToastHost(controller: toasts, child: child!),
        home: page,
      ),
    ));
    await settle(tester);
    return (c: c, models: m);
  }

  Future<void> done(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    await tester.runAsync(db.close);
    c.dispose();
  }

  RichSelect<AIModel> menu(WidgetTester tester, String label) => tester
      .widget<RichSelect<AIModel>>(find.byWidgetPredicate((w) => w is RichSelect<AIModel> && w.semanticLabel == label));

  testWidgets('a phone without phone AI: Settings and Models & defaults are 1.1.7\'s', (tester) async {
    final f = await pump(tester, const SettingsScreen(), phoneAi: false, place: AiPlace.cloud);
    expect(find.text('Local inference'), findsNothing);
    final labels = ['API keys', 'Models & defaults', 'Tags', 'Custom models', 'Prompts'];
    final ys = [for (final l in labels) tester.getTopLeft(find.text(l)).dy];
    for (var i = 1; i < ys.length; i++) {
      expect(ys[i], greaterThan(ys[i - 1]), reason: '${labels[i]} under ${labels[i - 1]}');
    }
    await done(tester, f.c);
  });

  testWidgets('a phone without phone AI: no Where AI runs and no phone model in any menu', (tester) async {
    final f = await pump(tester, const ModelsPage(), phoneAi: false, place: AiPlace.cloud);
    expect(find.text('Where AI runs'), findsNothing);
    for (final label in ['Transcription model', 'Tagging model']) {
      final items = menu(tester, label).items;
      expect(items.where((i) => i.group == 'This phone' || i.value.provider == 'local'), isEmpty, reason: label);
    }
    expect(find.text('Sends new audio to your transcription provider as soon as you stop recording.'), findsOneWidget);
    await done(tester, f.c);
  });

  testWidgets('a phone without phone AI: the data-use disclosure has no phone bullet', (tester) async {
    final f = await pump(tester, const Material(child: DisclosureList()), phoneAi: false, place: AiPlace.cloud);
    expect(find.textContaining('Made on this phone', findRichText: true), findsNothing);
    await done(tester, f.c);
  });

  testWidgets('a phone with phone AI: the disclosure leads with Made on this phone', (tester) async {
    final f = await pump(
        tester,
        Material(
          child: Builder(
            builder: (context) =>
                TextButton(onPressed: () => showDataUseDisclosure(context), child: const Text('How holo uses data')),
          ),
        ),
        phoneAi: true);
    await tester.tap(find.text('How holo uses data'));
    await settle(tester);
    expect(find.text('How holo uses your data'), findsOneWidget);
    expect(find.textContaining('Made on this phone', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await settle(tester);
    await done(tester, f.c);
  });

  testWidgets('Settings: Local inference after Models & defaults, with its status', (tester) async {
    final f = await pump(tester, const SettingsScreen(), phoneAi: true);
    final labels = ['API keys', 'Models & defaults', 'Local inference', 'Tags', 'Custom models', 'Prompts'];
    final ys = [for (final l in labels) tester.getTopLeft(find.text(l)).dy];
    for (var i = 1; i < ys.length; i++) {
      expect(ys[i], greaterThan(ys[i - 1]), reason: '${labels[i]} under ${labels[i - 1]}');
    }
    expect(find.text('Phone models, GPU and CPU'), findsOneWidget);
    f.models.put(f.models.state.copyWith(loaded: true));
    await tester.pump();
    expect(find.text('Not downloaded'), findsOneWidget);
    f.models.put(f.models.state.copyWith(readyPacks: {_pack('vad').id}));
    await tester.pump();
    expect(find.text('Ready · 0.6 MB'), findsOneWidget);
    await done(tester, f.c);
  });

  testWidgets('Settings in the cloud: Local inference says Off', (tester) async {
    final f = await pump(tester, const SettingsScreen(), phoneAi: true, place: AiPlace.cloud);
    expect(find.text('Local inference'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    await done(tester, f.c);
  });

  testWidgets('Models & defaults: Where AI runs first, with its three places', (tester) async {
    final f = await pump(tester, const ModelsPage(), phoneAi: true);
    expect(find.text('WHERE AI RUNS'), findsOneWidget);
    expect(tester.getTopLeft(find.text('WHERE AI RUNS')).dy, lessThan(tester.getTopLeft(find.text('SPEECH TO TEXT')).dy));
    final where = tester.widget<RichSelect<AiPlace>>(find.byType(RichSelect<AiPlace>));
    expect(where.value, AiPlace.both);
    expect([for (final i in where.items) i.label], ['On this phone', 'In the cloud', 'Both']);
    expect(find.text('Phone models and their settings are in Settings › Local inference.'), findsOneWidget);
    await done(tester, f.c);
  });

  testWidgets('Models & defaults: deleted phone models are greyed out, Not downloaded, during Undo too; picks stay',
      (tester) async {
    final f = await pump(tester, const ModelsPage(),
        phoneAi: true, prefs: {PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal});
    final m = f.models;
    final xasr = _pack('xasr'), lfm = _pack('lfm25_12b');
    m.put(m.state.copyWith(loaded: true, readyPacks: {_pack('vad').id, xasr.id, _pack('diar').id, _pack('campplus').id, lfm.id}));
    await tester.pump();

    RichSelectItem<AIModel> phone(String label, String id) => menu(tester, label).items.firstWhere((i) => i.value.id == id);
    const speech = 'this-phone#xasr', sense = 'this-phone#senseVoice', tags = AppConstants.tagModelLocal;

    expect(phone('Transcription model', speech).enabled, isTrue);
    expect(phone('Transcription model', speech).label, 'X-ASR');
    expect(phone('Transcription model', speech).group, 'This phone');
    expect(phone('Transcription model', speech).needsKey, isFalse);
    expect(menu(tester, 'Transcription model').items.first.group, 'This phone');
    expect(phone('Tagging model', tags).enabled, isTrue);
    expect(phone('Tagging model', tags).label, 'LFM2.5 1.2B');
    expect(menu(tester, 'Tagging model').items.first.group, 'This phone');
    // SenseVoice is listed too, greyed out until it's downloaded.
    expect(phone('Transcription model', sense).label, 'SenseVoice');
    expect(phone('Transcription model', sense).enabled, isFalse);
    expect(phone('Transcription model', sense).sub, contains('Not downloaded'));

    // Delete X-ASR and LFM2.5: inside the Undo window they already count as gone.
    m.delete(xasr);
    m.delete(lfm);
    await tester.pump();
    expect(phone('Transcription model', speech).enabled, isFalse);
    expect(phone('Transcription model', speech).sub, contains('Not downloaded'));
    expect(phone('Tagging model', tags).enabled, isFalse);
    expect(phone('Tagging model', tags).sub, contains('Not downloaded'));
    // Cloud models stay pickable.
    expect(
        menu(tester, 'Transcription model').items.where((i) => !i.value.id.startsWith('this-phone')).every((i) => i.enabled),
        isTrue);
    // The picked phone model stays picked and its field says so.
    expect(menu(tester, 'Transcription model').value?.id, speech);
    expect(f.c.read(settingsProvider).requireValue.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(find.text('Speech models not downloaded yet'), findsOneWidget);
    expect(find.text('Transcribes new audio on this phone as soon as you stop recording.'), findsOneWidget);

    // Undo: pickable again.
    m.undoDelete(xasr);
    m.undoDelete(lfm);
    await tester.pump();
    expect(phone('Transcription model', speech).enabled, isTrue);
    expect(phone('Tagging model', tags).enabled, isTrue);

    // A speaker model deleted: the phone speech model can't be picked, and
    // says why (2026-11-22).
    m.delete(_pack('campplus'));
    await tester.pump();
    expect(phone('Transcription model', speech).enabled, isFalse);
    expect(phone('Transcription model', speech).sub, contains('Download speaker detection first'));
    m.undoDelete(_pack('campplus'));
    await tester.pump();
    expect(phone('Transcription model', speech).enabled, isTrue);
    expect(find.text('Speech models not downloaded yet'), findsNothing);
    await done(tester, f.c);
  });

  testWidgets('Models & defaults: Transcription lists both phone speech models; picking one sets the Speech model',
      (tester) async {
    final f = await pump(tester, const ModelsPage(),
        phoneAi: true, prefs: {PrefKeys.defaultTranscriptionModel: AppConstants.transcriptionModelLocal});
    final m = f.models;
    m.put(m.state.copyWith(loaded: true, readyPacks: {
      _pack('vad').id,
      _pack('xasr').id,
      _pack('sensevoice_2024').id,
      _pack('diar').id,
      _pack('campplus').id,
    }));
    await tester.pump();

    final phone = [for (final i in menu(tester, 'Transcription model').items) if (i.group == 'This phone') i];
    expect([for (final i in phone) i.label], ['X-ASR', 'SenseVoice']);
    expect(phone.every((i) => i.enabled), isTrue);
    expect(phone.every((i) => i.meta == 'Free'), isTrue);
    expect(menu(tester, 'Transcription model').value?.id, 'this-phone#xasr');

    // Pick SenseVoice: the speech model changes, the saved model stays "On this phone".
    menu(tester, 'Transcription model').onChangedAsync!(phone[1].value).ignore();
    await settle(tester);
    expect(f.c.read(localAiSettingsProvider)?.asrModel, LocalAsrModel.senseVoice);
    expect(f.c.read(settingsProvider).requireValue.defaultTranscriptionModel, AppConstants.transcriptionModelLocal);
    expect(menu(tester, 'Transcription model').value?.id, 'this-phone#senseVoice');
    final saved = [...toasts.toasts, ...toasts.queued].firstWhere((t) => t.message == 'Model saved');
    expect(saved.sub, 'SenseVoice · on this phone · Free');

    // Local inference › Speech model picks X-ASR: the menu follows.
    await tester.runAsync(
        () => f.c.read(localAiSettingsProvider.notifier).update((x) => x.copyWith(asrModel: LocalAsrModel.xasr)));
    await tester.pump();
    expect(menu(tester, 'Transcription model').value?.id, 'this-phone#xasr');
    await done(tester, f.c);
  });

  for (final place in AiPlace.values) {
    testWidgets('Models & defaults · ${place.label}: Auto-summarize and Parallel chunks say they need the cloud only '
        'on this phone only', (tester) async {
      final f = await pump(tester, const ModelsPage(), phoneAi: true, place: place);
      final phoneOnly = place == AiPlace.phone;
      const note = 'Only for cloud AI models. ';
      const summary = 'Writes a summary with your default summary model.';
      const chunks = 'Long recordings are split and sent at the same time. More is faster, but some providers limit '
          'requests. Gemini caps at 4.';
      expect(find.text(phoneOnly ? '$note$summary' : summary), findsOneWidget);
      expect(find.text(phoneOnly ? '$note$chunks' : chunks), findsOneWidget);
      await done(tester, f.c);
    });
  }

  // With the phone's summary model, Auto-summarize does write a summary on
  // this phone only (maybeAutoSummarize), so its help has no cloud-only note;
  // Parallel chunks keeps it (phone transcription is one job).
  testWidgets('Models & defaults · On this phone with the phone summary model: no cloud-only note on Auto-summarize',
      (tester) async {
    final f = await pump(tester, const ModelsPage(),
        phoneAi: true, place: AiPlace.phone, prefs: {PrefKeys.defaultSummaryModel: AppConstants.roughNotesModelLocal});
    expect(f.c.read(settingsProvider).requireValue.defaultSummaryModel, AppConstants.roughNotesModelLocal);
    expect(find.text('Writes a summary with your default summary model.'), findsOneWidget);
    expect(find.textContaining('Only for cloud AI models. Long recordings are split'), findsOneWidget);
    await done(tester, f.c);
  });

  testWidgets('Models & defaults: the Where AI runs field has no label of its own, but TalkBack names it',
      (tester) async {
    final f = await pump(tester, const ModelsPage(), phoneAi: true, place: AiPlace.both);
    expect(find.text('Where AI runs'), findsNothing, reason: 'only the heading, in capitals, names it');
    expect(
        tester.widget<RichSelect<AiPlace>>(find.byKey(const ValueKey('where-ai-runs'))).semanticLabel, 'Where AI runs');
    await done(tester, f.c);
  });
}
