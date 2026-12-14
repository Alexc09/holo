// Settings › Local inference (1.1.8, port of holo v2's this_phone_settings_
// test): the three model lists with their states, Delete with Undo, Use
// mobile data, Detect speakers, Tags, gists and summaries run on and Detect GPU, CPU cores,
// Advanced with Reset to defaults, and the "Phone AI is off" banner. Fakes
// for the models, the GPU check and Where AI runs. No model runs, nothing
// downloads.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/local_model_store.dart';
import 'package:holo/core/local_ai/phone_ai_support.dart' show localAiOnIphone;
import 'package:holo/core/services/local_llm_channel.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart' show AppConstants;
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/rich_select.dart';
import 'package:holo/core/widgets/toast_host.dart' show ToastHost;
import 'package:holo/features/local_ai/providers/ai_place.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart';
import 'package:holo/features/local_ai/providers/local_gpu.dart';
import 'package:holo/features/local_ai/providers/local_models_provider.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/phone/local_inference_page.dart';
import 'package:holo/features/settings/screens/phone/local_model_lines.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart' show loadAppFonts;
import 'support/platform_mocks.dart' show installChannelMocks;

class _Wifi implements WifiSource {
  @override
  Future<bool> onWifi() async => true;

  @override
  Stream<bool> get changes => const Stream.empty();
}

/// The real notifier on an empty folder, whose state a test sets.
class _Models extends LocalModelsNotifier {
  _Models(Directory root, {super.settings}) : super(store: () async => LocalModelStore(root), wifi: _Wifi());
  void put(LocalModelsState s) => state = s;
}

class _Engine implements LocalLlmEngine {
  @override
  Future<Map<String, Object?>> generate(Map<String, Object?> args) async => const {};

  @override
  Future<GpuInfo> gpuStatus() async => const GpuInfo(available: true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Gpu extends LocalGpuNotifier {
  _Gpu() : super(engine: _Engine(), cpu: () async => (cores: 8, fast: 4));
  var detects = 0;
  void put(GpuCheckState s) => state = s;

  @override
  Future<GpuCheckOutcome> detect() async {
    detects++;
    state = state.copyWith(phase: GpuCheckPhase.checking);
    return (info: const GpuInfo(available: true), movedTagsToCpu: false);
  }
}

const _adreno = GpuInfo(available: true, renderer: 'Adreno 740', socName: 'Snapdragon 8 Gen 2', cpuCores: 8, fastCores: 4);

PhoneModelPack _pack(String id) => phoneModelFacts.pack(id)!;
final _vad = _pack('vad');
final _xasr = _pack('xasr');
final _sense = _pack('sensevoice_2024');
final _seg = _pack('diar');
final _campplus = _pack('campplus');
final _lfm = _pack('lfm25_12b');


/// Where AI runs, fixed, remembering whether each save moved the picks.
class _Place extends AiPlaceNotifier {
  _Place(super.place) : super.fixed();
  final moves = <bool>[];
  @override
  Future<void> set(AiPlace place, {bool movePicks = true}) {
    moves.add(movePicks);
    return super.set(place, movePicks: movePicks);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late GlassToasts toasts;

  setUp(() {
    installChannelMocks();
    root = Directory.systemTemp.createTempSync('phone');
    toasts = GlassToasts();
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Pumps the page; [models] / [gpu] are applied once the real loads are
  /// done.
  Future<({_Models models, _Gpu gpu, ProviderContainer c})> pump(
    WidgetTester tester, {
    LocalModelsState Function(LocalModelsState s)? models,
    GpuCheckState gpu = const GpuCheckState(loaded: true),
    AiPlace place = AiPlace.both,
    bool advanced = false,
    LocalAiSettings? settings,
    Size surface = const Size(420, 10000),
    double textScale = 1,
    TextDirection dir = TextDirection.ltr,
  }) async {
    SharedPreferences.setMockInitialValues({
      PrefKeys.aiPlace: place.name,
      if (settings != null) PrefKeys.localAiSettings: jsonEncode(settings.toJson()),
    });
    // Settings (Long recordings) read the saved keys too.
    FlutterSecureStorage.setMockInitialValues({});
    await tester.runAsync(loadAppFonts);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = surface;
    addTearDown(tester.view.reset);
    late final ProviderContainer c;
    final m = _Models(Directory('${root.path}/models'), settings: () => c.read(localAiSettingsProvider.notifier));
    final g = _Gpu();
    c = ProviderContainer(overrides: [
      localModelsProvider.overrideWith((ref) => m),
      localGpuCheckProvider.overrideWith((ref) => g),
      aiPlaceProvider.overrideWith((ref) => _Place(place)),
      localCpuProvider.overrideWith((ref) async => const LocalCpuInfo(cores: 8, fast: 4)),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: dir, child: ToastHost(controller: toasts, child: child!)),
        ),
        home: LocalInferencePage(advancedOpen: advanced),
      ),
    ));
    await settle(tester);
    if (models != null) m.put(models(m.state));
    g.put(gpu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return (models: m, gpu: g, c: c);
  }

  Future<LocalAiSettings> saved() async {
    final raw = (await SharedPreferences.getInstance()).getString(PrefKeys.localAiSettings);
    return raw == null ? const LocalAiSettings() : LocalAiSettings.fromJson(jsonDecode(raw) as Map<String, Object?>);
  }

  Future<void> saving(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }

  /// Frames for ~0.6 s (trays and fades), without waiting out a toast.
  Future<void> pumpFor(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The toast saying [message], shown or waiting.
  HoloToast toast(String message) => [...toasts.toasts, ...toasts.queued].firstWhere((t) => t.message == message);

  Finder row(PhoneModelPack p) => find.byKey(ValueKey('local-model-${p.id}'));
  Finder inRow(PhoneModelPack p, String text) => find.descendant(of: row(p), matching: find.text(text));
  String size(PhoneModelPack p) => formatModelSize(p.installedBytes);

  testWidgets('nothing downloaded: three lists, every model with Download, speakers off', (tester) async {
    await pump(tester);

    expect(find.text('Local inference'), findsOneWidget);
    expect(find.text('Nothing downloaded yet.'), findsOneWidget);
    expect(find.text('Phone AI is off'), findsNothing);
    for (final g in ['SPEECH TO TEXT', 'SPEAKER DETECTION', 'TAGS, GISTS AND SUMMARIES', 'DOWNLOADS', 'SPEED']) {
      expect(find.text(g), findsOneWidget, reason: g);
    }
    for (final p in phoneModelFacts.packs) {
      expect(row(p), findsOneWidget, reason: p.id);
      expect(inRow(p, 'Download'), findsOneWidget, reason: p.id);
      expect(inRow(p, '${size(p)} · Not downloaded'), findsOneWidget, reason: p.id);
      expect(inRow(p, p.about), findsOneWidget, reason: p.id);
    }
    expect(size(_vad), '0.6 MB');
    expect(size(_seg), '1.5 MB');
    expect(inRow(_sense, 'Optional'), findsOneWidget);

    // Detect speakers waits for both speaker models; no Number of speakers.
    expect(find.text('Download both speaker models above first. Phone transcription needs them.'), findsOneWidget);
    // A speech model's Download brings both speaker models: its row says so,
    // with the whole size (2026-11-22); the speaker and tags rows don't.
    final withSpeakers = formatModelSize(_xasr.installedBytes + _seg.installedBytes + _campplus.installedBytes);
    expect(inRow(_xasr, 'Also downloads speaker detection · $withSpeakers in all'), findsOneWidget);
    expect(find.bySemanticsLabel('Download X-ASR, $withSpeakers'), findsOneWidget);
    for (final p in [_vad, _seg, _campplus, _lfm]) {
      expect(find.descendant(of: row(p), matching: find.textContaining('Also downloads')), findsNothing, reason: p.id);
    }
    expect(find.text('Number of speakers'), findsNothing);
    // Advanced starts closed.
    expect(find.text('Voice detection sensitivity'), findsNothing);
  });

  testWidgets('downloading, paused and ready rows', (tester) async {
    final f = await pump(tester, models: (s) {
      final lfm = _lfm.downloadBytes;
      return s.copyWith(
        readyPacks: {_vad.id, _xasr.id, _seg.id, _campplus.id},
        jobs: {
          _lfm.id: LocalModelStatus(phase: LocalModelPhase.downloading, doneBytes: (lfm * 0.425).round(), totalBytes: lfm),
        },
        paused: {_sense.id},
        partialBytes: {_sense.id: 86 * 1000 * 1000},
      );
    });

    final used = _vad.installedBytes + _xasr.installedBytes + _seg.installedBytes + _campplus.installedBytes;
    expect(find.text('Using ${formatModelSize(used)} on this phone.'), findsOneWidget);
    expect(inRow(_xasr, '${size(_xasr)} · Ready'), findsOneWidget);
    expect(inRow(_xasr, 'Delete'), findsOneWidget);
    expect(inRow(_lfm, '${size(_lfm)} · Downloading 42%'), findsOneWidget);
    expect(inRow(_lfm, 'Pause'), findsOneWidget);
    expect(inRow(_sense, '${size(_sense)} · Paused at 86 MB'), findsOneWidget);
    expect(inRow(_sense, 'Resume'), findsOneWidget);
    expect(find.text('Download both speaker models above first. Phone transcription needs them.'), findsNothing);
    expect(find.textContaining('Also downloads speaker detection'), findsNothing, reason: 'both are on the phone');
    expect(find.text('Detect speakers'), findsOneWidget);
    expect(localInferenceStatus(f.models.state, AiPlace.both), 'Downloading 42%');
    expect(localInferenceStatus(f.models.state, AiPlace.cloud), 'Off');
  });

  test('Settings index line: several at once add up by their bytes, done ones of the round count, a failure shows', () {
    final base = LocalModelsState(catalog: phoneModelFacts.packs, loaded: true);
    final xasr = _xasr.downloadBytes, lfm = _lfm.downloadBytes, vad = _vad.downloadBytes;
    // X-ASR fetched and being checked while LFM2.5 is a quarter in.
    final s = base.copyWith(jobs: {
      _xasr.id: LocalModelStatus(phase: LocalModelPhase.checking, doneBytes: xasr, totalBytes: xasr),
      _lfm.id: LocalModelStatus(phase: LocalModelPhase.downloading, doneBytes: lfm ~/ 4, totalBytes: lfm),
    });
    expect(localInferenceStatus(s, AiPlace.both), 'Downloading ${((xasr + lfm ~/ 4) * 100 / (xasr + lfm)).floor()}%');
    // Silero VAD, done earlier in this round, still counts: the % doesn't drop.
    final withVad = s.copyWith(readyPacks: {_vad.id}, batch: {_vad.id, _xasr.id, _lfm.id});
    expect(localInferenceStatus(withVad, AiPlace.both),
        'Downloading ${((vad + xasr + lfm ~/ 4) * 100 / (vad + xasr + lfm)).floor()}%');
    expect(localInferenceStatus(base.copyWith(errors: {_lfm.id: 'Download interrupted.'}), AiPlace.phone),
        'Download failed');
    expect(localInferenceStatus(base, AiPlace.phone), 'Not downloaded');
    expect(localInferenceStatus(base.copyWith(readyPacks: {_vad.id}), AiPlace.phone), 'Ready · 0.6 MB');
    // In the cloud the models aren't read at all.
    expect(localInferenceStatus(null, AiPlace.cloud), 'Off');
    expect(localInferenceStatus(null, AiPlace.both), '');
  });

  test('a phone model in a menu: Not downloaded / Downloading / Waiting / Paused, null when ready', () {
    final base = LocalModelsState(catalog: phoneModelFacts.packs, loaded: true);
    expect(localPickMissing(base, [_lfm]), 'Not downloaded');
    expect(localPickMissing(base.copyWith(readyPacks: {_lfm.id}), [_lfm]), isNull);
    expect(localPickMissing(base.copyWith(paused: {_lfm.id}), [_lfm]), 'Paused');
    expect(
      localPickMissing(
          base.copyWith(jobs: {_lfm.id: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: 1)}), [_lfm]),
      'Waiting for Wi-Fi',
    );
    // Not read yet: pickable (no flash of "Not downloaded").
    expect(localPickMissing(LocalModelsState(catalog: phoneModelFacts.packs), [_lfm]), isNull);
    expect(localSpeechPacks(LocalAsrModel.senseVoice).map((p) => p.id), [_vad.id, _sense.id, _seg.id, _campplus.id]);
  });

  test('the phone speech model in a menu needs both speaker models: "Download speaker detection first" (2026-11-22)',
      () {
    final base = LocalModelsState(catalog: phoneModelFacts.packs, loaded: true);
    final packs = localSpeechPacks(LocalAsrModel.xasr);
    // A 1.1.8 tester: the speech pack and voice detection, no speaker models.
    final speechOnly = base.copyWith(readyPacks: {_vad.id, _xasr.id});
    expect(localPickMissing(speechOnly, packs), 'Download speaker detection first');
    // One speaker model deleted (also inside Delete's Undo window).
    final all = base.copyWith(readyPacks: {_vad.id, _xasr.id, _seg.id, _campplus.id});
    expect(localPickMissing(all, packs), isNull);
    expect(localPickMissing(all.copyWith(pendingDelete: {_campplus.id}), packs), 'Download speaker detection first');
    expect(localPickMissing(speechOnly.copyWith(errors: {_seg.id: 'Download interrupted.'}), packs),
        'Download speaker detection first');
    // On their way: the download's own line.
    expect(
        localPickMissing(
            speechOnly.copyWith(jobs: {_seg.id: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: 1)}),
            packs),
        'Waiting for Wi-Fi');
    // The speech model itself missing: as before.
    expect(localPickMissing(base.copyWith(readyPacks: {_vad.id, _seg.id, _campplus.id}), packs), 'Not downloaded');
    expect(localPickMissing(base, packs), 'Not downloaded');
  });

  testWidgets('several downloading at once: each row its own %, none waits for another', (tester) async {
    await pump(tester, models: (s) {
      LocalModelStatus at(PhoneModelPack p, double f) =>
          LocalModelStatus(phase: LocalModelPhase.downloading, doneBytes: (p.downloadBytes * f).round(), totalBytes: p.downloadBytes);
      return s.copyWith(jobs: {
        _vad.id: at(_vad, .5),
        _xasr.id: at(_xasr, .3),
        _lfm.id: at(_lfm, .1),
      });
    });
    expect(inRow(_xasr, '${size(_xasr)} · Downloading 30%'), findsOneWidget);
    expect(inRow(_lfm, '${size(_lfm)} · Downloading 10%'), findsOneWidget);
    expect(inRow(_xasr, 'Pause'), findsOneWidget);
    expect(inRow(_lfm, 'Pause'), findsOneWidget);
  });

  testWidgets('waiting for Wi-Fi: Use mobile data under the row and the switch', (tester) async {
    final f = await pump(tester, models: (s) => s.copyWith(jobs: {
          _xasr.id: LocalModelStatus(phase: LocalModelPhase.waitingForWifi, totalBytes: _xasr.downloadBytes),
        }));
    expect(inRow(_xasr, '${size(_xasr)} · Waiting for Wi-Fi'), findsOneWidget);
    expect(localInferenceStatus(f.models.state, AiPlace.phone), 'Waiting for Wi-Fi');
    await tester.tap(inRow(_xasr, 'Use mobile data'));
    await saving(tester);
    expect(f.models.state.useMobileData, isTrue);

    // The lasting switch turns it off again.
    await tester.tap(find.text('Downloads use Wi-Fi. Turn this on to download on mobile data too.'));
    await saving(tester);
    expect(f.models.state.useMobileData, isFalse);
  });

  testWidgets('Delete: at once with Undo; without Undo the files go after 5 s', (tester) async {
    // Two models really on disk (a checked folder each). Their files differ
    // from the catalog's sizes (an older file): the Ready line, Using and
    // the freed toast say what is on disk; Not downloaded the catalog size.
    const vadDisk = 1500000, xasrDisk = 2000000;
    for (final (p, bytes) in [(_vad, vadDisk), (_xasr, xasrDisk)]) {
      final d = Directory('${root.path}/models/${p.id}')..createSync(recursive: true);
      File('${d.path}/model.bin').writeAsBytesSync(List.filled(bytes, 0));
      File('${d.path}/.ok').writeAsStringSync('');
    }
    final vadDir = Directory('${root.path}/models/${_vad.id}');
    final f = await pump(tester);
    final both = 'Using ${formatModelSize(vadDisk + xasrDisk)} on this phone.';
    final xasrOnly = 'Using ${formatModelSize(xasrDisk)} on this phone.';
    expect(size(_vad), '0.6 MB', reason: 'the catalog size differs from the 1.5 MB on disk');
    // An older file than the pinned one: still Ready, with Update offered.
    expect(inRow(_vad, '1.5 MB · Ready · Update available'), findsOneWidget);
    expect(inRow(_xasr, '2.0 MB · Ready · Update available'), findsOneWidget);
    expect(f.models.state.isReady(_vad), isTrue);
    expect(find.text(both), findsOneWidget);

    await tester.tap(inRow(_vad, 'Delete'));
    await tester.pump();
    expect(f.models.state.isReady(_vad), isFalse);
    await pumpFor(tester); // the row's short crossfade; not pumpAndSettle (the Undo ring)
    expect(inRow(_vad, '0.6 MB · Not downloaded'), findsOneWidget);
    expect(inRow(_vad, 'Download'), findsOneWidget);
    expect(find.text(xasrOnly), findsOneWidget);
    final t = toast('Deleted Silero VAD');
    expect(t.kind, ToastKind.delete);
    expect(t.sub, '1.5 MB freed on this phone', reason: 'measured on disk, not the catalog');

    // Undo inside the window: back as it was, files untouched.
    t.undo!();
    await tester.pump();
    await pumpFor(tester);
    expect(f.models.state.isReady(_vad), isTrue);
    expect(inRow(_vad, '1.5 MB · Ready · Update available'), findsOneWidget);
    expect(find.text(both), findsOneWidget);
    expect(vadDir.existsSync(), isTrue);

    // Again without Undo: the files go when the 5 s are over.
    await tester.tap(inRow(_vad, 'Delete'));
    await tester.pump(const Duration(seconds: 4));
    expect(vadDir.existsSync(), isTrue, reason: 'still inside the Undo window');
    await tester.pump(const Duration(seconds: 2));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    expect(vadDir.existsSync(), isFalse);
    expect(f.models.state.pendingDelete, isEmpty);
    expect(f.models.state.isReady(_vad), isFalse);
    expect(f.models.state.isReady(_xasr), isTrue);
  });

  testWidgets('Speech model: a deleted model is greyed out, Not downloaded, during Undo too; the pick stays', (tester) async {
    final f = await pump(
      tester,
      settings: const LocalAiSettings(asrModel: LocalAsrModel.senseVoice),
      models: (s) => s.copyWith(readyPacks: {_vad.id, _xasr.id, _sense.id}),
    );
    List<RichSelectItem<LocalAsrModel>> items() =>
        tester.widget<RichSelect<LocalAsrModel>>(find.byType(RichSelect<LocalAsrModel>)).items;
    RichSelectItem<LocalAsrModel> item(LocalAsrModel m) => items().firstWhere((i) => i.value == m);
    expect([for (final i in items()) i.label], ['X-ASR', 'SenseVoice']);
    expect(item(LocalAsrModel.xasr).sub, 'Mandarin and English · the default');
    expect(item(LocalAsrModel.xasr).enabled, isTrue);
    expect(item(LocalAsrModel.senseVoice).enabled, isTrue);

    // Delete X-ASR: inside the Undo window it already counts as gone.
    f.models.delete(_xasr);
    await tester.pump();
    expect(item(LocalAsrModel.xasr).enabled, isFalse);
    expect(item(LocalAsrModel.xasr).sub, 'Not downloaded · download it above');

    // Open the menu and tap the greyed X-ASR: nothing changes.
    await tester.tap(find.byType(RichSelect<LocalAsrModel>));
    await pumpFor(tester);
    final menuXasr = find.descendant(of: find.byType(RichMenuRow<LocalAsrModel>), matching: find.text('X-ASR'));
    expect(menuXasr, findsOneWidget);
    await tester.tap(menuXasr, warnIfMissed: false);
    await pumpFor(tester);
    await saving(tester);
    expect((await saved()).asrModel, LocalAsrModel.senseVoice);
    f.models.undoDelete(_xasr);
    await tester.pump();
    expect(item(LocalAsrModel.xasr).enabled, isTrue);
  });

  testWidgets('Delete the picked SenseVoice with X-ASR on the phone: the toast says the Speech model is now X-ASR',
      (tester) async {
    final f = await pump(
      tester,
      settings: const LocalAiSettings(asrModel: LocalAsrModel.senseVoice),
      models: (s) => s.copyWith(readyPacks: {_vad.id, _xasr.id, _sense.id}),
    );
    await tester.tap(inRow(_sense, 'Delete'));
    await pumpFor(tester);
    await saving(tester);
    final t = toast('Deleted SenseVoice');
    expect(t.sub, 'Speech model is now X-ASR');
    expect((await saved()).asrModel, LocalAsrModel.xasr);
    t.undo!();
    await saving(tester);
    expect((await saved()).asrModel, LocalAsrModel.senseVoice);
    expect(f.models.state.isReady(_sense), isTrue);
  });

  testWidgets('In the cloud: Phone AI is off, Use Both turns it on', (tester) async {
    final f = await pump(tester, place: AiPlace.cloud);
    expect(find.text('Phone AI is off'), findsOneWidget);
    await tester.tap(find.text('Use Both'));
    await tester.pump();
    expect(f.c.read(aiPlaceProvider), AiPlace.both);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Phone AI is off'), findsNothing);
    expect(toast('Saved').sub, 'Where AI runs · Both');
    expect((f.c.read(aiPlaceProvider.notifier) as _Place).moves, [false], reason: 'Use Both changes no pick');
  });

  testWidgets('GPU not checked yet: Detect GPU runs the check', (tester) async {
    final f = await pump(tester);
    expect(find.text('Detect GPU'), findsOneWidget);
    expect(find.text('Checks if this phone’s GPU can run tags, gists and summaries.'), findsOneWidget);
    expect(find.text('Not checked yet · tap Detect GPU below'), findsNothing, reason: 'only in the menu');
    await tester.tap(find.text('Detect GPU'));
    await tester.pump();
    expect(f.gpu.detects, 1);
    expect(find.text('Checking this phone’s GPU…'), findsWidgets);
  });

  testWidgets('a GPU that can run it: chip names, result, Detect again', (tester) async {
    await pump(
      tester,
      gpu: GpuCheckState(
        loaded: true,
        phase: GpuCheckPhase.ok,
        info: _adreno,
        checkedAt: DateTime.now(),
        checkedThisSession: true,
      ),
    );
    expect(find.text('CPU · Snapdragon 8 Gen 2'), findsOneWidget); // the pick: CPU is the default
    expect(find.text('Adreno 740'), findsOneWidget);
    expect(find.text('Tags, gists and summaries can run on the GPU.'), findsOneWidget);
    expect(find.text('Checked just now'), findsOneWidget);
    expect(find.text('Detect again'), findsOneWidget);
    expect(
      find.text('This phone’s Snapdragon 8 Gen 2 has 8 cores · 4 fast. '
          'For everything holo runs on this phone’s CPU. Using more than the fast ones can make it slower and warmer.'),
      findsOneWidget,
    );
    final tags = tester.widget<RichSelect<bool>>(find.byKey(const ValueKey('local-tags-backend')));
    expect(tags.items.firstWhere((i) => i.value).label, 'GPU · Adreno 740');
    expect(tags.items.firstWhere((i) => i.value).enabled, isTrue);
  });

  // The memory lines were LFM2.5 1.2B's for every model; Qwen3.5 0.8B
  // (fine-tuned), the default, takes less memory on the GPU (2026-12-06).
  testWidgets('Tags, gists and summaries run on: the CPU and GPU lines follow the model the tags pick runs', (tester) async {
    final f = await pump(
      tester,
      gpu: GpuCheckState(
          loaded: true, phase: GpuCheckPhase.ok, info: _adreno, checkedAt: DateTime.now(), checkedThisSession: true),
    );
    List<String?> subs() => [
          for (final i in tester.widget<RichSelect<bool>>(find.byKey(const ValueKey('local-tags-backend'))).items) i.sub
        ];
    // The default tags pick: Qwen3.5 0.8B (fine-tuned).
    expect(subs(), ['The default · about 4.5 GB of memory', 'About 2 GB of memory · much faster']);
    await tester.runAsync(() => f.c.read(settingsProvider.notifier).saveTagModel(AppConstants.tagModelLocal));
    await tester.pump();
    expect(subs(), ['The default · about 2 GB of memory', 'About twice the memory · faster on long texts']);
    await tester.runAsync(() => f.c.read(settingsProvider.notifier).saveTagModel(AppConstants.tagModelQwen));
    await tester.pump();
    expect(subs().first, 'The default · about 4.5 GB of memory');
    // Tags in the cloud: the setting still moves phone summaries, so the
    // lines follow the summary pick's model (LFM2.5 1.2B here).
    await tester.runAsync(() async {
      await f.c.read(settingsProvider.notifier).saveTagModel(AppConstants.defaultTagModel);
      await f.c.read(settingsProvider.notifier).saveModel(PrefKeys.defaultSummaryModel, AppConstants.roughNotesModelLocal);
    });
    await tester.pump();
    expect(subs(), ['The default · about 2 GB of memory', 'About twice the memory · faster on long texts']);
  });

  testWidgets('one model\'s GPU run failed: its GPU line and the note say so; the other model\'s GPU line is unchanged',
      (tester) async {
    final qwenFile = phoneModelFacts.textPackForPick(AppConstants.tagModelQwen)!.files.single.name;
    final f = await pump(
      tester,
      settings: const LocalAiSettings(tagsOnGpu: true),
      gpu: GpuCheckState(
          loaded: true,
          phase: GpuCheckPhase.ok,
          info: _adreno.copyWith(failedModels: {qwenFile: 'failed'}),
          checkedAt: DateTime.now(),
          checkedThisSession: true),
    );
    List<String?> subs() => [
          for (final i in tester.widget<RichSelect<bool>>(find.byKey(const ValueKey('local-tags-backend'))).items) i.sub
        ];
    final line = AppText.gpuModelFellBackLine('Qwen3.5 0.8B (fine-tuned)');
    expect(subs().last, line);
    expect(find.textContaining(line), findsWidgets, reason: 'the note under the menu says it too');
    await tester.runAsync(() => f.c.read(settingsProvider.notifier).saveTagModel(AppConstants.tagModelLocal));
    await tester.pump();
    expect(subs().last, 'About twice the memory · faster on long texts', reason: 'LFM2.5 keeps the GPU');
  });

  testWidgets('no GPU: says so, GPU greyed out; a check that moves tags shows a toast', (tester) async {
    final f = await pump(
      tester,
      gpu: const GpuCheckState(loaded: true, phase: GpuCheckPhase.failed, info: GpuInfo.none),
    );
    expect(find.text('No GPU found on this phone'), findsOneWidget);
    expect(find.text('Tags, gists and summaries run on the CPU.'), findsOneWidget);
    expect(find.text('Checked just now'), findsNothing); // a saved result, not this session's
    final gpuItem = tester.widget<RichSelect<bool>>(find.byKey(const ValueKey('local-tags-backend'))).items.firstWhere((i) => i.value);
    expect(gpuItem.label, 'GPU · None found');
    expect(gpuItem.enabled, isFalse);

    f.gpu.put(f.gpu.state.copyWith(tagsMovedToCpu: 1));
    await tester.pump();
    final t = toast('Tags, gists and summaries moved to the CPU');
    expect(t.sub, 'This phone has no GPU holo can use.');
  });

  testWidgets('iPhone: GPU greyed out with the reason, no GPU check, no move toast; a saved GPU pick shows CPU',
      (tester) async {
    final before = localAiOnIphone;
    localAiOnIphone = () => true;
    addTearDown(() => localAiOnIphone = before);
    final f = await pump(
      tester,
      settings: const LocalAiSettings(tagsOnGpu: true),
      gpu: const GpuCheckState(
        loaded: true,
        phase: GpuCheckPhase.failed,
        info: GpuInfo(available: false, reason: GpuInfo.iphoneNotTested, renderer: 'Apple A16 GPU'),
      ),
    );
    final tags = tester.widget<RichSelect<bool>>(find.byKey(const ValueKey('local-tags-backend')));
    expect(tags.value, isFalse, reason: 'the CPU runs them on iPhone');
    final gpuItem = tags.items.firstWhere((i) => i.value);
    expect(gpuItem.label, 'GPU');
    expect(gpuItem.sub, AppText.gpuNotOnIphone);
    expect(gpuItem.enabled, isFalse);
    expect(find.text('Detect GPU'), findsNothing);
    expect(find.text('Detect again'), findsNothing);
    expect(find.textContaining('GPU can’t run'), findsNothing);
    expect(f.c.read(localAiSettingsProvider)!.tagsOnGpu, isTrue, reason: 'nothing flips the saved pick');

    f.gpu.put(f.gpu.state.copyWith(tagsMovedToCpu: 1));
    await tester.pump();
    expect([...toasts.toasts, ...toasts.queued].where((t) => t.message == 'Tags, gists and summaries moved to the CPU'), isEmpty);
  });

  testWidgets('Advanced: explanations, live values, Fast / Thorough, Reset to defaults', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, advanced: true);
    for (final label in [
      'Voice detection sensitivity',
      'Pause that splits speech',
      'Ignore sounds shorter than',
      'Speaker split strictness',
      'Speaker detection speed',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Catches quiet voices'), findsOneWidget);
    expect(find.text('Ignores background noise'), findsOneWidget);
    String said(String label) => tester.getSemantics(find.bySemanticsLabel(label)).value;
    expect(said('Voice detection sensitivity'), '0.5, Balanced');
    expect(said('Pause that splits speech'), '500 ms, Balanced');
    expect(said('Ignore sounds shorter than'), '250 ms, Balanced');
    expect(said('Speaker split strictness'), '0.8, Balanced');
    expect(said('CPU cores'), '4, All the fast cores');
    expect(find.text('Fast: quick and easy on the battery. Right for most recordings.'), findsOneWidget);

    // Nothing changed yet.
    await tester.tap(find.text('Reset to defaults'));
    await saving(tester);
    expect(toast('Already at the defaults'), isNotNull);

    await tester.tap(find.text('Thorough'));
    await saving(tester);
    await tester.pumpAndSettle();
    expect((await tester.runAsync(saved))!.speakerShift, LocalAiSettings.speakerShiftThorough);
    expect(find.textContaining('Thorough: about 5× slower'), findsOneWidget);

    await tester.tap(find.text('Reset to defaults'));
    await saving(tester);
    await pumpFor(tester);
    final reset = toast('Advanced reset to defaults');
    expect((await tester.runAsync(saved))!.speakerShift, LocalAiSettings.speakerShiftFast);
    reset.undo!();
    await saving(tester);
    expect((await tester.runAsync(saved))!.speakerShift, LocalAiSettings.speakerShiftThorough);
    semantics.dispose();
  });

  testWidgets('Advanced opens in place from its row', (tester) async {
    await pump(tester);
    expect(find.text('Voice detection sensitivity'), findsNothing);
    await tester.tap(find.text('Advanced'));
    await pumpFor(tester);
    expect(find.text('Voice detection sensitivity'), findsOneWidget);
    expect(find.text('Reset to defaults'), findsOneWidget);
  });

  testWidgets('Detect speakers saves at once', (tester) async {
    await pump(tester, models: (s) => s.copyWith(readyPacks: {_seg.id, _campplus.id}));
    await tester.tap(find.text('Detect speakers'));
    await saving(tester);
    expect((await tester.runAsync(saved))!.speakersOn, isFalse);
  });

  /// Every state a row can be in at once, with Advanced open.
  LocalModelsState busy(LocalModelsState s) => s.copyWith(
        readyPacks: {_vad.id, _xasr.id},
        jobs: {
          _sense.id: LocalModelStatus(
              phase: LocalModelPhase.downloading, doneBytes: _sense.downloadBytes ~/ 3, totalBytes: _sense.downloadBytes),
          _seg.id: const LocalModelStatus(phase: LocalModelPhase.waitingForWifi),
        },
        paused: {_campplus.id},
        errors: {_lfm.id: 'Download interrupted.'},
      );

  const tested = GpuCheckState(loaded: true, phase: GpuCheckPhase.ok, info: _adreno);

  testWidgets('text scale 2.0: every row and Advanced fit, nothing cut off', (tester) async {
    await pump(tester, models: busy, gpu: tested, advanced: true, textScale: 2, surface: const Size(420, 24000));
    expect(tester.takeException(), isNull);
    expect(find.text('Reset to defaults'), findsOneWidget);
    expect(inRow(_xasr, 'Delete'), findsOneWidget);
  });

  testWidgets('320 dp wide: every row and Advanced fit', (tester) async {
    await pump(tester, models: busy, gpu: tested, advanced: true, surface: const Size(320, 14000));
    expect(tester.takeException(), isNull);
    for (final p in [_vad, _xasr, _sense, _seg, _campplus, _lfm]) {
      expect(tester.getRect(row(p)).right, lessThanOrEqualTo(320), reason: p.id);
    }
  });

  // Long recordings (1.1.9): Whole recording by default; a pick saves at once.
  testWidgets('Tags on long recordings: Whole recording by default, First 15 minutes only saves', (tester) async {
    final f = await pump(tester);
    final long = find.byKey(const ValueKey('local-long-recordings'));
    expect(find.text('Tags on long recordings'), findsWidgets);
    expect(tester.widget<RichSelect<bool>>(long).value, isFalse);
    expect(find.descendant(of: long, matching: find.text('Whole recording')), findsOneWidget);
    expect(
        find.text('Only for tags and gists made on this phone. Summaries always read the whole recording. First 15 minutes only is faster, but can miss later topics, '
            'most on recordings of 3 hours or more and in Chinese.'),
        findsOneWidget);
    await tester.ensureVisible(long);
    await tester.tap(long);
    await pumpFor(tester);
    final first = find.descendant(of: find.byType(RichMenuRow<bool>), matching: find.text('First 15 minutes only'));
    expect(first, findsOneWidget);
    await tester.tap(first);
    await pumpFor(tester);
    await saving(tester);
    expect((await tester.runAsync(SharedPreferences.getInstance))!.getBool(PrefKeys.localTagsFirstPartOnly), isTrue);
    expect(f.c.read(settingsProvider).value!.localTagsFirstPartOnly, isTrue);
    expect((await saved()).tagsOnGpu, isFalse, reason: 'Tags, gists and summaries run on did not move');
  });

  for (final width in [320.0, 411.0]) {
    testWidgets('Tags on long recordings at text scale 2.0, $width dp wide: fits, the note whole', (tester) async {
      await pump(tester, textScale: 2, surface: Size(width, 30000));
      expect(tester.takeException(), isNull);
      final long = find.byKey(const ValueKey('local-long-recordings'));
      expect(tester.getRect(long).right, lessThanOrEqualTo(width));
      final note = find.textContaining('First 15 minutes only is faster');
      expect(tester.getRect(note).right, lessThanOrEqualTo(width));
      expect(tester.renderObject<RenderParagraph>(note).didExceedMaxLines, isFalse);
    });
  }

  testWidgets('right to left: rows mirror, the button sits on the left', (tester) async {
    await pump(tester, models: busy, gpu: tested, advanced: true, dir: TextDirection.rtl);
    expect(tester.takeException(), isNull);
    final name = tester.getRect(inRow(_xasr, _xasr.name));
    final delete = tester.getRect(inRow(_xasr, 'Delete'));
    expect(delete.right, lessThan(name.left), reason: 'Delete is on the left of the name');
  });
}
