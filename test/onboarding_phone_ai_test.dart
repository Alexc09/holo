// Setup with phone AI (1.1.8, HANDOFF 6.1 "three branches"; ported from
// holo v2's onboarding_v2_test): "Where should holo run AI?" (In the cloud
// picked at first, user decision 2026-11-21), the Download step (six tick
// rows in three lists, the total, the GPU line, Use mobile data, Download /
// Download all / Not now, then per-model rows) and the three branches
// through the whole screen. Only where PhoneAiSupport says yes; elsewhere
// setup is exactly 1.1.7's (checked here too). Phone AI is a fake: nothing
// downloads.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart';
import 'package:holo/core/services/notification_access.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/onboarding/data_use_copy.dart';
import 'package:holo/features/onboarding/providers/onboarding_provider.dart';
import 'package:holo/features/onboarding/providers/phone_setup.dart';
import 'package:holo/features/onboarding/screens/onboarding_screen.dart';
import 'package:holo/features/onboarding/widgets/onboarding_data_use_page.dart';
import 'package:holo/features/onboarding/widgets/onboarding_download_page.dart';
import 'package:holo/features/onboarding/widgets/onboarding_kit.dart';
import 'package:holo/features/onboarding/widgets/onboarding_where_page.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';

import 'support/app_harness.dart';

class _FakeSettings extends SettingsNotifier {
  _FakeSettings([this.start = const SettingsState()]);
  final SettingsState start;
  final saved = <String, String>{};

  @override
  Future<SettingsState> build() async => start;
  @override
  Future<void> saveApiKey(String key, String value) async => saved[key] = value;
  @override
  Future<void> saveModel(String key, String value) async => saved[key] = value;
  @override
  Future<void> saveTagModel(String value) async => saved['tag'] = value;
  @override
  Future<void> setTranscriptionModel(String value) async => saved['transcription'] = value;
  @override
  Future<void> setVoiceProvider(ApiProvider p) async => saved['voice'] = p.id;
  @override
  Future<void> setTextProvider(ApiProvider p) async => saved['text'] = p.id;
  @override
  Future<void> saveProviderDefaults({required ApiProvider voice, required ApiProvider text}) async {
    saved['voice'] = voice.id;
    saved['text'] = text.id;
    saved['transcription'] = AppConstants.defaultTranscriptionModelFor(voice);
    saved[PrefKeys.defaultChatModel] = AppConstants.defaultTextModelFor(text);
    saved['tag'] = AppConstants.defaultTagModelFor(text);
  }
}

class _Perms implements OnboardingPermissions {
  @override
  Future<PermissionStatus> status(Permission p) async => PermissionStatus.denied;
  @override
  Future<PermissionStatus> request(Permission p) async => PermissionStatus.granted;
  @override
  Future<bool> openSettings() async => true;
}

/// Phone AI as setup sees it. A download waits for Wi-Fi (none here).
class _FakeSetup implements PhoneSetup {
  _FakeSetup({this.stored = AiPlace.cloud, this.gpuAnswer = _adreno});

  AiPlace stored;
  final SetupGpu gpuAnswer;
  final saves = <AiPlace>[];
  /// Whether each save in [saves] moved the speech and tag picks.
  final moves = <bool>[];
  final downloads = <List<String>>[];
  final statuses = <String, LocalModelStatus>{};
  SetupGpu gpu = PhoneSetupView.noGpuCheck;
  bool mobileData = false;
  bool loaded = true;
  int gpuChecks = 0;

  /// Rebuilds [phoneSetupViewProvider] (set by [_container]).
  void Function() changed = () {};

  PhoneSetupView get view => PhoneSetupView(
        status: (p) => statuses[p.id] ?? const LocalModelStatus(),
        loaded: loaded,
        useMobileData: mobileData,
        gpu: gpu,
      );

  @override
  Future<AiPlace> loadPlace() async => stored;
  @override
  Future<void> savePlace(AiPlace place, {bool movePicks = true}) async {
    stored = place;
    saves.add(place);
    moves.add(movePicks);
  }

  @override
  Future<void> download(List<PhoneModelPack> packs) async {
    downloads.add([for (final p in packs) p.id]);
    for (final p in packs) {
      statuses[p.id] = LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: p.downloadBytes);
    }
    changed();
  }

  @override
  void pause(PhoneModelPack pack) {}
  @override
  void resume(PhoneModelPack pack) {}
  @override
  Future<void> setUseMobileData(bool on) async {
    mobileData = on;
    changed();
  }

  /// Once per app run, as P3's checkForSetup.
  @override
  Future<void> checkGpuForSetup() async {
    if (gpuChecks++ > 0) return;
    gpu = gpuAnswer;
    changed();
  }
}

const SetupGpu _adreno = (phase: GpuCheckPhase.ok, renderer: 'Adreno 740', openClVersion: 'OpenCL 3.0', noGpu: false);

final _viewTick = StateProvider<int>((ref) => 0);

PhoneModelPack _pack(String id) => phoneModelFacts.pack(id)!;
List<PhoneModelPack> get _all => phoneModelFacts.packs;
List<PhoneModelPack> get _defaults => phoneModelFacts.defaultPacks;
String _mb(Iterable<PhoneModelPack> ps) => formatModelSize(installedBytesOf(ps));

Future<void> _flush() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    NotificationAccess.sdkInt = () async => 34;
  });

  (ProviderContainer, _FakeSettings, _FakeSetup) make({bool phoneAi = true, _FakeSetup? setup, SettingsState? start}) {
    final settings = _FakeSettings(start ?? const SettingsState());
    final fake = setup ?? _FakeSetup();
    final c = ProviderContainer(overrides: [
      settingsProvider.overrideWith(() => settings),
      onboardingPermissionsProvider.overrideWithValue(_Perms()),
      phoneAiSupportProvider.overrideWith((ref) async => phoneAi),
      phoneSetupProvider.overrideWithValue(fake),
      phoneSetupViewProvider.overrideWith((ref) {
        ref.watch(_viewTick);
        return fake.view;
      }),
    ]);
    fake.changed = () => c.read(_viewTick.notifier).state++;
    c.listen(onboardingProvider, (_, _) {});
    addTearDown(c.dispose);
    return (c, settings, fake);
  }

  test('no phone AI on this phone: no Where or Download step, setup as in 1.1.7', () async {
    final (c, _, fake) = make(phoneAi: false);
    final n = c.read(onboardingProvider.notifier);
    await n.init(replay: false);
    final s = c.read(onboardingProvider);
    expect(s.place, isNull);
    expect(s.segments, onboardingSegments);
    n.next();
    expect(c.read(onboardingProvider).step, OnboardingStep.dataUse);
    await n.finish();
    expect(fake.saves, isEmpty, reason: 'where AI runs is never saved');
  });

  test('setup starts on In the cloud: 7 steps; every model but the optional ones ticked', () async {
    final (c, _, _) = make();
    final n = c.read(onboardingProvider.notifier);
    await n.init(replay: false);
    final s = c.read(onboardingProvider);
    expect(s.place, AiPlace.cloud);
    expect(s.segments, ['Where AI runs', 'Data use', 'AI', 'Key', 'Microphone', 'Notifications', 'Done']);
    expect(s.phoneModels, _defaults);
    expect(s.phoneModels.map((p) => p.id), isNot(contains('sensevoice_2024')));

    // Needed ones (the speaker models too, 2026-11-22) can't be unticked;
    // the rest toggle; Download all ticks all.
    n.togglePhoneModel(_pack('xasr'));
    n.togglePhoneModel(_pack('campplus'));
    expect(c.read(onboardingProvider).phoneModels, _defaults);
    // Qwen (the default text model) is ticked; LFM2.5 is optional (1.1.9).
    expect(s.phoneModels.map((p) => p.id), contains('qwen35_08b_ft'));
    expect(s.phoneModels.map((p) => p.id), isNot(contains('lfm25_12b')));
    n.togglePhoneModel(_pack('qwen35_08b_ft'));
    expect(c.read(onboardingProvider).phoneModels, [for (final p in _defaults) if (p.id != 'qwen35_08b_ft') p]);
    n.pickAllPhoneModels();
    expect(c.read(onboardingProvider).phoneModels, _all);

    // Picking Both: 8 steps; On this phone: 5.
    n.pickPlace(AiPlace.both);
    expect(c.read(onboardingProvider).segments,
        ['Where AI runs', 'Download', 'Data use', 'AI', 'Key', 'Microphone', 'Notifications', 'Done']);
    n.pickPlace(AiPlace.phone);
    expect(c.read(onboardingProvider).segments, ['Where AI runs', 'Download', 'Microphone', 'Notifications', 'Done']);
  });

  test('On this phone: Download, then the microphone; no data use, AI or key; the answer saved', () async {
    final (c, settings, fake) = make();
    final n = c.read(onboardingProvider.notifier);
    OnboardingState s() => c.read(onboardingProvider);
    await n.init(replay: false);
    n.next();
    expect(s().step, OnboardingStep.where);
    expect(s().showSkip, isFalse);

    n.pickPlace(AiPlace.phone);
    n.next(from: OnboardingStep.where);
    await _flush();
    expect(s().step, OnboardingStep.download);
    expect(s().segment, 1);
    expect(s().showSkip, isTrue);
    expect(fake.saves, [AiPlace.phone]);

    n.next(from: OnboardingStep.download);
    expect(s().step, OnboardingStep.mic);
    n.next();
    n.next();
    expect(s().step, OnboardingStep.done);
    expect(s().progress, 5);
    await n.finish();
    // No data-use agreement on file and no cloud picks: nothing leaves the phone.
    expect((await SharedPreferences.getInstance()).getBool(PrefKeys.dataUseConsent), isNull);
    expect(settings.saved, isEmpty);
    expect(fake.downloads, isEmpty, reason: 'nothing downloads without the tap');

    final back = <OnboardingStep>[];
    while (n.back()) {
      back.add(s().step);
    }
    expect(back, [
      OnboardingStep.notif,
      OnboardingStep.mic,
      OnboardingStep.download,
      OnboardingStep.where,
      OnboardingStep.intro,
    ]);
  });

  test('Both: Download, data use, AI (summaries and Ask only), one key; only chat and summary saved', () async {
    final (c, settings, fake) = make();
    final n = c.read(onboardingProvider.notifier);
    OnboardingState s() => c.read(onboardingProvider);
    await n.init(replay: false);
    n.next();
    n.pickPlace(AiPlace.both);
    n.next(from: OnboardingStep.where);
    expect(s().step, OnboardingStep.download);
    n.next(from: OnboardingStep.download);
    expect(s().step, OnboardingStep.dataUse);
    expect(n.back(), isTrue);
    expect(s().step, OnboardingStep.download);
    n.next();
    await n.agree();
    expect(s().step, OnboardingStep.ai);
    n.pickText(ApiProvider.anthropic);
    expect(s().keyProviders, [ApiProvider.anthropic]);
    expect(s().jobsFor(ApiProvider.anthropic), 'summaries and Ask');
    n.next();
    await _flush();
    expect((s().step, s().keyProvider), (OnboardingStep.key, ApiProvider.anthropic));
    expect(fake.stored, AiPlace.both);
    expect(settings.saved, {
      'text': 'anthropic',
      PrefKeys.defaultChatModel: AppConstants.defaultTextModelFor(ApiProvider.anthropic),
      PrefKeys.defaultSummaryModel: AppConstants.defaultTextModelFor(ApiProvider.anthropic),
    }, reason: 'speech and tags stay on the phone');
  });

  test('In the cloud: 1.1.7\'s steps after Where; the phone first and then the cloud saves the cloud', () async {
    final (c, settings, fake) = make();
    final n = c.read(onboardingProvider.notifier);
    OnboardingState s() => c.read(onboardingProvider);
    await n.init(replay: false);
    n.next();
    n.pickPlace(AiPlace.phone);
    n.next();
    await _flush();
    n.back();
    n.pickPlace(AiPlace.cloud);
    n.next();
    await _flush();
    expect(s().step, OnboardingStep.dataUse);
    expect(fake.stored, AiPlace.cloud);
    expect(n.back(), isTrue);
    expect(s().step, OnboardingStep.where, reason: 'Back from Data use goes to Where');
    n.next();
    await n.agree();
    expect(s().keyProviders, [ApiProvider.gemini]);
    n.next();
    await _flush();
    expect(settings.saved['transcription'], AppConstants.defaultTranscriptionModelFor(ApiProvider.gemini));
    expect(settings.saved['tag'], AppConstants.defaultTagModelFor(ApiProvider.gemini));
  });

  test('a replay starts on where AI runs now; phone → cloud writes speech and tags again', () async {
    final (c, settings, _) = make(setup: _FakeSetup(stored: AiPlace.phone));
    final n = c.read(onboardingProvider.notifier);
    await n.init(replay: true);
    expect(c.read(onboardingProvider).place, AiPlace.phone);
    expect(c.read(onboardingProvider).initialPlace, AiPlace.phone);
    n.next();
    n.pickPlace(AiPlace.cloud);
    n.next(from: OnboardingStep.where);
    await n.agree();
    n.next(); // AI: the saved providers (Gemini), unchanged
    await _flush();
    expect(settings.saved['transcription'], AppConstants.defaultTranscriptionModelFor(ApiProvider.gemini));
    expect(settings.saved['tag'], AppConstants.defaultTagModelFor(ApiProvider.gemini));
  });

  test('Both keeps the picks you have on a replay; a first setup into Both starts speech and tags on the phone',
      () async {
    final (c, _, fake) = make(setup: _FakeSetup(stored: AiPlace.cloud));
    final n = c.read(onboardingProvider.notifier);
    await n.init(replay: true);
    n.next();
    n.pickPlace(AiPlace.both);
    n.next(from: OnboardingStep.where);
    await _flush();
    expect(fake.saves.last, AiPlace.both);
    expect(fake.moves.last, isFalse, reason: 'a replay into Both changes no pick');

    final (c2, _, first) = make();
    final n2 = c2.read(onboardingProvider.notifier);
    await n2.init(replay: false);
    n2.next();
    n2.pickPlace(AiPlace.both);
    n2.next(from: OnboardingStep.where);
    await _flush();
    expect(first.saves.last, AiPlace.both);
    expect(first.moves.last, isTrue, reason: 'a first setup has no picks of yours yet');
  });

  // QA7 (2026-11-25): a replay into Both keeps cloud picks, so after Decline
  // setup must not say speech and tags still run on the phone.
  testWidgets('Decline in Both says only what really runs on the phone', (tester) async {
    Future<String> declinedText({required bool replay, String? speech, String? tags, String? summary}) async {
      final (c, _, _) = make(
        setup: _FakeSetup(stored: AiPlace.cloud),
        start: SettingsState(
          defaultTranscriptionModel: speech ?? AppConstants.defaultTranscriptionModel,
          defaultTagModel: tags ?? AppConstants.defaultTagModel,
          defaultSummaryModel: summary ?? AppConstants.defaultSummaryModel,
        ),
      );
      final n = c.read(onboardingProvider.notifier);
      await tester.runAsync(() => n.init(replay: replay));
      await tester.runAsync(() => c.read(settingsProvider.future));
      n.pickPlace(AiPlace.both);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: AppTheme.fromMode(HoloThemeId.pastel),
          home: const Scaffold(body: OnboardingDataUsePage(declined: true)),
        ),
      ));
      await tester.pump();
      final lead = tester.widget<ObLead>(find.byType(ObLead));
      await tester.pumpWidget(const SizedBox());
      return lead.text;
    }

    const cloudLead = 'holo will record and keep everything on this phone.';
    // A first setup into Both moves speech and tags to the phone.
    expect(await declinedText(replay: false), AppText.declinedPhoneSpeechTags);
    // A replay reads the picks the user has.
    expect(await declinedText(replay: true), startsWith(cloudLead), reason: 'cloud speech pick');
    expect(
      await declinedText(
          replay: true, speech: AppConstants.transcriptionModelLocal, tags: AppConstants.tagModelLocal),
      AppText.declinedPhoneSpeechTags,
    );
    expect(await declinedText(replay: true, speech: AppConstants.transcriptionModelLocal),
        AppText.declinedPhoneSpeech, reason: 'phone speech, cloud tags');
    // A summary written on the phone needs no data-use OK either (QA8).
    const phoneSummary = AppConstants.roughNotesModelLocal;
    expect(
      await declinedText(
          replay: true,
          speech: AppConstants.transcriptionModelLocal,
          tags: AppConstants.tagModelLocal,
          summary: phoneSummary),
      AppText.declinedPhoneSpeechTagsSummary,
    );
    expect(
      await declinedText(replay: true, speech: AppConstants.transcriptionModelLocal, summary: phoneSummary),
      AppText.declinedPhoneSpeechSummary,
    );
    expect(await declinedText(replay: true, summary: phoneSummary), startsWith(cloudLead),
        reason: 'no transcript on the phone, so no phone summary either');
  });

  test('Download step lines: models downloading at once read as one %', () {
    LocalModelStatus at(PhoneModelPack p, double f) => LocalModelStatus(
          phase: LocalModelPhase.downloading,
          doneBytes: (p.downloadBytes * f).round(),
          totalBytes: p.downloadBytes,
        );
    LocalModelStatus ready(PhoneModelPack p) =>
        LocalModelStatus(phase: LocalModelPhase.ready, doneBytes: p.downloadBytes, totalBytes: p.downloadBytes);
    int pct(Iterable<LocalModelStatus> m) =>
        m.fold(0, (a, s) => a + s.doneBytes) * 100 ~/ m.fold(0, (a, s) => a + s.totalBytes);
    final vad = _pack('vad'), xasr = _pack('xasr'), seg = _pack('diar'), cam = _pack('campplus'), qwen = _pack('qwen35_08b_ft');

    final all = {vad: ready(vad), xasr: at(xasr, .5), seg: at(seg, .5), cam: at(cam, .2), qwen: at(qwen, .1)};
    expect(phoneModelsOverall(_defaults, (p) => all[p]!), 'Downloading phone models · ${pct(all.values)}%');
    expect(phoneModelLine(xasr, all[xasr]!), '${formatModelSize(xasr.installedBytes)} · Downloading 50%');

    final speech = {vad: ready(vad), xasr: at(xasr, .5), seg: ready(seg), cam: ready(cam), qwen: ready(qwen)};
    expect(phoneModelsOverall(_defaults, (p) => speech[p]!),
        'Downloading speech models · ${pct([speech[vad]!, speech[xasr]!])}%');

    final waiting = {
      for (final p in _defaults) p: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: p.downloadBytes),
    };
    expect(phoneModelsOverall(_defaults, (p) => waiting[p]!), 'Speech models: waiting for Wi-Fi');
    expect(phoneModelsOverall(_defaults, ready), 'Phone models are ready');
  });

  test('model sizes: one decimal under 10 MB, two decimals from a GB', () {
    expect(formatModelSize(643854), '0.6 MB');
    expect(formatModelSize(28281164), '28 MB');
    expect(formatModelSize(1210000000), '1.21 GB');
  });

  test('the phone data-use bullet leads the list only where phone AI is on offer', () {
    expect(dataUseBulletsFor(phoneAi: false), dataUseBullets);
    expect(dataUseBulletsFor(phoneAi: true).first, dataUsePhoneBullet);
    expect(dataUseBulletsFor(phoneAi: true), hasLength(dataUseBullets.length + 1));
  });

  group('pages', () {
    setUpAll(loadAppFonts);
    setUp(() => VisibilityDetectorController.instance.updateInterval = Duration.zero);

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> pumpPage(WidgetTester tester, ProviderContainer c, Widget page,
        {double width = 360, double textScale = 1, HoloThemeId theme = HoloThemeId.pastel}) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = Size(width * 3, 760 * 3);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: AppTheme.fromMode(theme),
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: Material(child: page),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
    }

    Future<void> drive(WidgetTester tester, Future<void> f) async {
      var done = false;
      unawaited(f.whenComplete(() => done = true));
      for (var i = 0; i < 100 && !done; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(done, isTrue);
    }

    Future<void> tapText(WidgetTester tester, String text, {bool beat = false}) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pump(beat ? const Duration(milliseconds: 350) : Duration.zero);
      await settle(tester);
    }

    Future<ProviderContainer> toStep(WidgetTester tester, AiPlace place, {_FakeSetup? setup}) async {
      final (c, _, _) = make(setup: setup);
      final n = c.read(onboardingProvider.notifier);
      await tester.runAsync(() => n.init(replay: false));
      n.next();
      n.pickPlace(place);
      if (place != AiPlace.cloud) n.next(from: OnboardingStep.where);
      return c;
    }

    testWidgets('Where: three choices, In the cloud picked at first, the next line follows the pick; arrows move it',
        (tester) async {
      final c = await toStep(tester, AiPlace.cloud);
      await pumpPage(tester, c, const OnboardingWherePage());
      expect(find.text('Where should holo run AI?'), findsOneWidget);
      for (final (_, title, sub, _) in whereChoices) {
        expect(find.text(title), findsOneWidget);
        expect(find.text(sub), findsOneWidget);
      }
      expect(c.read(onboardingProvider).place, AiPlace.cloud);
      expect(find.text('Next: how your data is used, then your key.'), findsOneWidget);

      await tester.tap(find.text('On this phone'));
      await tester.pump();
      expect(c.read(onboardingProvider).place, AiPlace.phone);
      expect(find.text('Next: download the phone models. No key needed.'), findsOneWidget);

      // Arrow keys move and pick, like an Android radio group.
      final focus = tester.widget<Focus>(
        find.descendant(of: find.byKey(const ValueKey('where-phone')), matching: find.byType(Focus)).first,
      );
      focus.focusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(c.read(onboardingProvider).place, AiPlace.cloud);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(c.read(onboardingProvider).place, AiPlace.both, reason: 'wraps round');
      expect(find.text('Next: the phone models, then a key for summaries and Ask.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Download: six tick rows in three lists, the total, the GPU line; ticking moves only the numbers',
        (tester) async {
      final setup = _FakeSetup();
      final c = await toStep(tester, AiPlace.both, setup: setup);
      await pumpPage(tester, c, const OnboardingDownloadPage());

      expect(find.text('Download the phone models'), findsOneWidget);
      for (final label in ['SPEECH TO TEXT', 'SPEAKER DETECTION', 'TAGS, GISTS AND SUMMARIES']) {
        expect(find.text(label), findsOneWidget);
      }
      for (final p in _all) {
        expect(find.text(p.name), findsOneWidget);
        expect(find.text(p.purpose), findsOneWidget);
        expect(find.text(formatModelSize(p.installedBytes)), findsOneWidget);
      }
      expect(find.text('Needed'), findsNWidgets(_all.where((p) => p.needed).length));
      expect(find.text('Optional'), findsNWidgets(2)); // SenseVoice and LFM2.5 1.2B
      final def = _mb(_defaults), all = _mb(_all);
      expect(find.textContaining('Total $def · Wi-Fi only', findRichText: true), findsOneWidget);
      expect(find.text('Download $def'), findsOneWidget);
      expect(find.text('Download all · $all'), findsOneWidget);
      expect(find.text('Not now'), findsOneWidget);
      expect(find.text('Use mobile data'), findsOneWidget);

      // The GPU check ran once, by itself; tags stay on the CPU by default.
      expect(setup.gpuChecks, 1);
      expect(find.text('GPU: Adreno 740 · Tags, gists and summaries run on the CPU'), findsOneWidget);

      // A needed row can't be unticked.
      await tapText(tester, _pack('xasr').name);
      expect(c.read(onboardingProvider).phoneModels, _defaults);

      // The speaker models are needed too (phone transcription can't run
      // without them, 2026-11-22): they can't be unticked either.
      await tapText(tester, _pack('campplus').name);
      expect(c.read(onboardingProvider).phoneModels, _defaults);
      expect(find.text('Download $def'), findsOneWidget);

      // Mobile data: the total says so.
      await tapText(tester, 'Use mobile data');
      expect(setup.mobileData, isTrue);
      expect(find.textContaining('Wi-Fi or mobile data', findRichText: true), findsOneWidget);

      // Rebuilding the step asks again; phone AI runs the check once per app
      // run (P3's checkForSetup), so the line stays as it was.
      await pumpPage(tester, c, const SizedBox());
      await pumpPage(tester, c, const OnboardingDownloadPage());
      expect(find.text('GPU: Adreno 740 · Tags, gists and summaries run on the CPU'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Download: no usable GPU says tags, gists and summaries run on the CPU', (tester) async {
      final c = await toStep(
        tester,
        AiPlace.phone,
        setup: _FakeSetup(gpuAnswer: (phase: GpuCheckPhase.failed, renderer: 'Mali-G715', openClVersion: null, noGpu: false)),
      );
      await pumpPage(tester, c, const OnboardingDownloadPage());
      expect(find.text('No usable GPU found · Tags will run on the CPU'), findsOneWidget);
    });

    testWidgets('Download: nothing starts until the tap; then each model waits for Wi-Fi in its row', (tester) async {
      final setup = _FakeSetup();
      final c = await toStep(tester, AiPlace.both, setup: setup);
      await pumpPage(tester, c, const OnboardingDownloadPage());
      expect(setup.downloads, isEmpty);

      await tapText(tester, 'Download ${_mb(_defaults)}', beat: true);
      expect(setup.downloads, [_defaults.map((p) => p.id).toList()]);
      expect(find.text('Speech models: waiting for Wi-Fi'), findsOneWidget);
      final xasr = _pack('xasr'), sense = _pack('sensevoice_2024');
      expect(find.text('${formatModelSize(xasr.installedBytes)} · Waiting for Wi-Fi'), findsOneWidget);
      expect(find.text('${formatModelSize(sense.installedBytes)} · Not downloaded'), findsOneWidget);
      expect(find.text('Pause'), findsNWidgets(_defaults.length));
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Not now'), findsNothing);
      expect(find.textContaining('Download all'), findsNothing);
      expect(find.text('GPU: Adreno 740 · Tags, gists and summaries run on the CPU'), findsOneWidget, reason: 'the GPU line stays');

      // Continue goes on while it waits.
      await tapText(tester, 'Continue', beat: true);
      expect(c.read(onboardingProvider).step, OnboardingStep.dataUse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Download all ticks SenseVoice too and starts all six', (tester) async {
      final setup = _FakeSetup();
      final c = await toStep(tester, AiPlace.phone, setup: setup);
      await pumpPage(tester, c, const OnboardingDownloadPage());
      await tapText(tester, 'Download all · ${_mb(_all)}', beat: true);
      expect(c.read(onboardingProvider).phoneModels, _all);
      expect(setup.downloads, [_all.map((p) => p.id).toList()]);
    });

    testWidgets('Not now: a toast, then the next step, nothing downloads', (tester) async {
      final setup = _FakeSetup();
      final c = await toStep(tester, AiPlace.phone, setup: setup);
      await pumpPage(tester, c, const OnboardingDownloadPage());
      await tapText(tester, 'Not now');
      final t = c.read(glassToastsProvider).toasts.single;
      expect(
        (t.message, t.sub),
        ('Phone models not downloaded', 'You can also download later in Settings › Local inference.'),
      );
      expect(c.read(onboardingProvider).step, OnboardingStep.mic);
      expect(setup.downloads, isEmpty);
    });

    testWidgets('until the model folder is read, Download and Download all wait', (tester) async {
      final c = await toStep(tester, AiPlace.phone, setup: _FakeSetup()..loaded = false);
      await pumpPage(tester, c, const OnboardingDownloadPage());
      expect(tester.widget<ObPrimaryButton>(find.byType(ObPrimaryButton)).onPressed, isNull);
      expect(tester.widget<ObOutlineButton>(find.byType(ObOutlineButton)).onPressed, isNull);
      expect(find.text('Not now'), findsOneWidget);
    });

    testWidgets('replay: models on the phone show as Ready, count for nothing and nothing is deleted', (tester) async {
      final setup = _FakeSetup(stored: AiPlace.both);
      for (final id in ['vad', 'xasr']) {
        setup.statuses[id] = const LocalModelStatus(phase: LocalModelPhase.ready);
      }
      final (c, _, _) = make(setup: setup);
      final n = c.read(onboardingProvider.notifier);
      await tester.runAsync(() => n.init(replay: true));
      n.next();
      n.next(from: OnboardingStep.where);
      await pumpPage(tester, c, const OnboardingDownloadPage());
      expect(find.text('Ready'), findsNWidgets(2));
      final left = [for (final p in _defaults) if (p.id != 'vad' && p.id != 'xasr') p];
      expect(find.text('Download ${_mb(left)}'), findsOneWidget);

      // Everything ticked on the phone already: just Continue (and Download
      // all for the optional ones: SenseVoice and LFM2.5 1.2B).
      for (final p in _defaults) {
        setup.statuses[p.id] = const LocalModelStatus(phase: LocalModelPhase.ready);
      }
      setup.changed();
      await settle(tester);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Not now'), findsNothing);
      expect(find.text('Download all · ${_mb([_pack('sensevoice_2024'), _pack('lfm25_12b')])}'), findsOneWidget);
      expect(setup.downloads, isEmpty);
      expect(tester.takeException(), isNull);
    });

    for (final theme in [HoloThemeId.light, HoloThemeId.midnight]) {
      testWidgets('320 dp at 2.0× text (${theme.name}): Where and Download (before and after the tap) fit', (tester) async {
        final setup = _FakeSetup();
        final c = await toStep(tester, AiPlace.both, setup: setup);
        c.read(onboardingProvider.notifier).back();
        await pumpPage(tester, c, const OnboardingWherePage(), width: 320, textScale: 2, theme: theme);
        expect(tester.takeException(), isNull);
        c.read(onboardingProvider.notifier).next(from: OnboardingStep.where);
        await pumpPage(tester, c, const OnboardingDownloadPage(), width: 320, textScale: 2, theme: theme);
        expect(tester.takeException(), isNull);
        await tapText(tester, 'Download ${_mb(_defaults)}', beat: true);
        final row = find.byKey(ValueKey('ob-model-${_pack('sensevoice_2024').id}'));
        await tester.ensureVisible(row);
        await tester.pump();
        expect(find.descendant(of: row, matching: find.text('Download')), findsOneWidget);
        expect(find.descendant(of: row, matching: find.text('Optional')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('no phone AI: Get started leads to the data-use step, as in 1.1.7', (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(360 * 3, 760 * 3);
      addTearDown(tester.view.reset);
      final (c, _, _) = make(phoneAi: false);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            theme: AppTheme.fromMode(HoloThemeId.pastel),
            home: OnboardingScreen(homePreviewBuilder: (_) => const ColoredBox(color: HoloShared.white)),
          ),
        ),
      );
      await tester.runAsync(_flush);
      await tester.pump(const Duration(milliseconds: 1200));
      await tapText(tester, 'Get started', beat: true);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Where should holo run AI?'), findsNothing);
      expect(find.text('Before you record'), findsOneWidget);
      expect(c.read(onboardingProvider).segments, onboardingSegments);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    // The whole screen, one branch each: the step titles and the bar.
    for (final (place, choice, steps) in [
      (
        AiPlace.phone,
        'On this phone',
        ['Download the phone models', 'holo needs your microphone', 'Know when it’s ready', 'You’re all set'],
      ),
      (
        AiPlace.cloud,
        'In the cloud (your own key)',
        [
          'Before you record',
          'Which AI should holo use?',
          'Paste your Google Gemini key',
          'holo needs your microphone',
          'Know when it’s ready',
          'You’re all set',
        ],
      ),
      (
        AiPlace.both,
        'Both',
        [
          'Download the phone models',
          'Before you record',
          'Which AI for summaries and Ask?',
          'Paste your Google Gemini key',
          'holo needs your microphone',
          'Know when it’s ready',
          'You’re all set',
        ],
      ),
    ]) {
      testWidgets('${place.name}: ${steps.length + 1} steps through the whole screen', (tester) async {
        tester.view.devicePixelRatio = 3;
        tester.view.physicalSize = const Size(360 * 3, 760 * 3);
        addTearDown(tester.view.reset);
        final (c, _, fake) = make();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              theme: AppTheme.fromMode(HoloThemeId.pastel),
              home: OnboardingScreen(homePreviewBuilder: (_) => const ColoredBox(color: HoloShared.white)),
            ),
          ),
        );
        await tester.runAsync(_flush);
        await tester.pump(const Duration(milliseconds: 1200));
        await tapText(tester, 'Get started', beat: true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Where should holo run AI?'), findsOneWidget);
        await tapText(tester, choice);
        expect(c.read(onboardingProvider).segments, hasLength(steps.length + 1));
        await tapText(tester, 'Continue', beat: true);
        await tester.pump(const Duration(milliseconds: 500));

        final n = c.read(onboardingProvider.notifier);
        for (final title in steps) {
          expect(find.text(title), findsOneWidget, reason: '${c.read(onboardingProvider).step}');
          final s = c.read(onboardingProvider);
          if (s.step == OnboardingStep.dataUse) {
            // The Both data-use list leads with the phone line; the cloud one doesn't.
            expect(
              find.textContaining('Made on this phone', findRichText: true),
              place == AiPlace.both ? findsOneWidget : findsNothing,
            );
            await drive(tester, n.agree());
          } else if (s.step == OnboardingStep.download) {
            await tapText(tester, 'Not now');
          } else if (s.step != OnboardingStep.done) {
            n.next(from: s.step, keyIndex: s.step == OnboardingStep.key ? s.keyIndex : null);
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await settle(tester);
        }
        expect(c.read(onboardingProvider).step, OnboardingStep.done);
        expect(c.read(onboardingProvider).progress, steps.length + 1);
        await drive(tester, n.finish());
        expect(fake.stored, place);
        expect(fake.downloads, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      });
    }
  });
}
