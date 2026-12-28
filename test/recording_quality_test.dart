// "Recording quality" in Settings › Storage & backup.
// New recordings default to Standard (mono, 64 kbps AAC); High is stereo,
// 128 kbps (every recording before E9). Old recordings are untouched. The
// mic level is polled only while the recorder sheet listens to it.
//
// Trap: in testWidgets, `await sub.cancel()` resumes outside the fake clock
// (a broadcast cancel returns an already-completed root-zone future), and
// every later await then hangs. Cancel without awaiting; onCancel runs
// inside cancel() anyway.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/services/android_sdk.dart';
import 'package:holo/core/services/device_storage.dart';
import 'package:holo/core/widgets/segmented_control.dart';
import 'package:holo/features/backup/services/backup_service.dart';
import 'package:holo/features/home/providers/recordings_provider.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/storage_page.dart';

import 'support/app_harness.dart';
import 'support/platform_mocks.dart';

/// The plugin's recorder without the microphone: keeps the config it was
/// started with and counts level reads.
class _PluginRecorder implements AudioRecorder {
  RecordConfig? config;
  String? path;
  int amplitudeReads = 0;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    this.config = config;
    this.path = path;
  }

  @override
  Future<Amplitude> getAmplitude() async {
    amplitudeReads++;
    return Amplitude(current: -30, max: 0);
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<String?> stop() async => path;

  @override
  Future<bool> isRecording() async => true;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late List<_PluginRecorder> made;
  AudioRecorderService service() => AudioRecorderService(createRecorder: () {
        final r = _PluginRecorder();
        made.add(r);
        return r;
      });

  setUp(() {
    made = [];
    mockStorage();
    // No Android answers in a widget test's fake clock.
    AndroidSdk.read = () async => null;
  });

  group('the RecordConfig a recording starts with', () {
    test('unset: Standard, mono 64 kbps AAC-LC at 44.1 kHz', () async {
      final s = service();
      await s.start('/rec/a.m4a');
      final c = made.last.config!;
      expect(c.encoder, AudioEncoder.aacLc);
      expect(c.sampleRate, 44100);
      expect(c.numChannels, 1);
      expect(c.bitRate, 64000);
      expect(made.last.path, '/rec/a.m4a');
      await s.dispose();
    });

    test('High: stereo 128 kbps, the same encoder and sample rate', () async {
      mockStorage(prefs: {PrefKeys.recordingQuality: 'high'});
      final s = service();
      await s.start('/rec/b.m4a');
      final c = made.last.config!;
      expect(c.encoder, AudioEncoder.aacLc);
      expect(c.sampleRate, 44100);
      expect(c.numChannels, 2);
      expect(c.bitRate, 128000);
      await s.dispose();
    });

    test('Android 10 records as for a video, so "Hey Google" can\'t take the microphone; no other version does', () async {
      addTearDown(AndroidSdk.reset);
      for (final sdk in [24, 28, 29, 30, 36, null]) {
        AndroidSdk.reset();
        AndroidSdk.read = () async => sdk;
        final s = service()
          ..piecesDir = Directory.systemTemp.createTempSync('holo_pieces').path
          ..pieceLength = const Duration(milliseconds: 20)
          ..pieceTick = const Duration(milliseconds: 10);
        addTearDown(() => Directory(s.piecesDir!).deleteSync(recursive: true));
        final first = made.length;
        await s.start('/rec/a.m4a');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await s.stop();
        final sources = made.skip(first).map((r) => r.config?.androidConfig.audioSource).nonNulls.toList();
        expect(sources.length, greaterThan(1), reason: 'the later pieces too ($sdk)');
        expect(sources.toSet(), {sdk == 29 ? AndroidAudioSource.camcorder : AndroidAudioSource.defaultSource},
            reason: '$sdk');
        await s.dispose();
      }
    });

    test('Standard saved explicitly, and an unknown saved value, both record Standard', () async {
      for (final stored in ['standard', 'ultra']) {
        mockStorage(prefs: {PrefKeys.recordingQuality: stored});
        final s = service();
        await s.start('/rec/c.m4a');
        expect((made.last.config!.numChannels, made.last.config!.bitRate), (1, 64000), reason: stored);
        await s.dispose();
      }
    });

    test('read at each start: a change applies to the next recording', () async {
      final s = service();
      await s.start('/rec/1.m4a');
      await s.stop();
      await (await SharedPreferences.getInstance()).setString(PrefKeys.recordingQuality, 'high');
      await s.start('/rec/2.m4a');
      expect(made.map((r) => r.config!.numChannels), [1, 2]);
      await s.dispose();
    });
  });

  group('the mic level is polled only while the sheet listens', () {
    testWidgets('no listener: no level reads for the whole recording', (tester) async {
      final s = service();
      await s.start('/rec/a.m4a');
      await tester.pump(const Duration(seconds: 2));
      expect(s.isPollingAmplitude, isFalse);
      expect(made.last.amplitudeReads, 0);
      await s.dispose();
    });

    testWidgets('listen, cancel, listen again (sheet closed and reopened)', (tester) async {
      final s = service();
      await s.start('/rec/a.m4a');
      final r = made.last;

      final levels = <double>[];
      var sub = s.amplitudeStream.listen(levels.add);
      expect(s.isPollingAmplitude, isTrue);
      await tester.pump(const Duration(milliseconds: 350));
      expect(r.amplitudeReads, 3, reason: 'every 100 ms');
      expect(levels, hasLength(3));
      // -30 dB → 0.5 linear, smoothed 0.3 / 0.7 as before.
      expect(levels.first, closeTo(0.35, 1e-9));
      expect(levels[1], closeTo(0.455, 1e-9));

      unawaited(sub.cancel());
      expect(s.isPollingAmplitude, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(r.amplitudeReads, 3, reason: 'sheet closed: no reads');

      sub = s.amplitudeStream.listen(levels.add);
      await tester.pump(const Duration(milliseconds: 250));
      expect(r.amplitudeReads, 5);
      expect(levels, hasLength(5));
      unawaited(sub.cancel());
      await s.dispose();
    });

    testWidgets('paused: no reads; resumed: reads again; stopped: none', (tester) async {
      final s = service();
      await s.start('/rec/a.m4a');
      final r = made.last;
      final sub = s.amplitudeStream.listen((_) {});
      await tester.pump(const Duration(milliseconds: 150));
      expect(r.amplitudeReads, 1);

      await s.pause();
      expect(s.isPollingAmplitude, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(r.amplitudeReads, 1);

      await s.resume();
      await tester.pump(const Duration(milliseconds: 250));
      expect(r.amplitudeReads, 3);

      await s.stop();
      expect(s.isPollingAmplitude, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(r.amplitudeReads, 3);
      unawaited(sub.cancel());
      await s.dispose();
    });

    testWidgets('the sheet listening before the recording starts gets levels once it does', (tester) async {
      final s = service();
      final levels = <double>[];
      final sub = s.amplitudeStream.listen(levels.add);
      await tester.pump(const Duration(milliseconds: 300));
      expect(s.isPollingAmplitude, isFalse);
      await s.start('/rec/a.m4a');
      expect(s.isPollingAmplitude, isTrue);
      await tester.pump(const Duration(milliseconds: 250));
      expect(levels, hasLength(2));
      unawaited(sub.cancel());
      await s.dispose();
    });
  });

  group('the setting', () {
    test('defaults to Standard, saves, and reloads', () async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).recordingQuality, RecordingQuality.standard);
      await c.read(settingsProvider.notifier).setRecordingQuality(RecordingQuality.high);
      expect(c.read(settingsProvider).requireValue.recordingQuality, RecordingQuality.high);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.recordingQuality), 'high');
      final c2 = ProviderContainer();
      addTearDown(c2.dispose);
      expect((await c2.read(settingsProvider.future)).recordingQuality, RecordingQuality.high);
      expect(await AudioRecorderService.savedQuality(), RecordingQuality.high);
    });

    test('an unknown saved value reads as Standard', () async {
      mockStorage(prefs: {PrefKeys.recordingQuality: 'lossless'});
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).recordingQuality, RecordingQuality.standard);
    });
  });

  group('settings export / import and full backup (the same map)', () {
    final backup = BackupService();
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('holo_quality_'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<void> importFile(Map<String, dynamic> json) async {
      final f = File('${dir.path}/in.json')..writeAsStringSync(jsonEncode(json));
      await backup.importSettings(f.path);
    }

    test('High round-trips through an exported file', () async {
      mockStorage(prefs: {PrefKeys.recordingQuality: 'high'});
      final (root, _, _) = await mockAppDirs('holo_quality_dirs_');
      addTearDown(() => root.deleteSync(recursive: true));
      final map = await backup.buildSettingsMap();
      expect(map['recording_quality'], 'high');
      final file = File(await backup.exportSettings());
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(json['recording_quality'], 'high');

      mockStorage();
      expect((await backup.buildSettingsMap())['recording_quality'], 'standard', reason: 'a fresh install exports the default');
      await importFile(json);
      expect((await SharedPreferences.getInstance()).getString(PrefKeys.recordingQuality), 'high');
      expect(await AudioRecorderService.savedQuality(), RecordingQuality.high);
    });

    test('a settings file from before E9 (no recording_quality) imports, and recording stays Standard', () async {
      await importFile({'version': 1, 'auto_tag': false, 'sort_order': 'oldest'});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('auto_tag'), isFalse, reason: 'the rest of the file is applied');
      expect(prefs.containsKey(PrefKeys.recordingQuality), isFalse);
      expect(await AudioRecorderService.savedQuality(), RecordingQuality.standard);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect((await c.read(settingsProvider.future)).recordingQuality, RecordingQuality.standard);
      expect((await backup.buildSettingsMap())['recording_quality'], 'standard');
    });

    test('an unknown id or a wrong type is not written; the rest imports', () async {
      for (final bad in <Object>['ultra', true, 3, <String>['high']]) {
        mockStorage(prefs: {PrefKeys.recordingQuality: 'high'});
        await importFile({'version': 1, 'auto_tag': false, 'recording_quality': bad});
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(PrefKeys.recordingQuality), 'high', reason: '$bad keeps this phone\'s value');
        expect(prefs.getBool('auto_tag'), isFalse);
      }
    });
  });

  testWidgets('Storage & backup shows "Recording quality" (Standard first) and saves a pick', (tester) async {
    installChannelMocks();
    final db = memoryDb();
    await tester.pumpWidget(testApp(
      const StoragePage(),
      overrides: [
        databaseProvider.overrideWithValue(db),
        storageStatsProvider.overrideWith((ref) async => const StorageStats(recordingCount: 0, audioBytes: 0, databaseBytes: 0)),
        deviceStorageProvider.overrideWith((ref) async => null),
      ],
    ));
    await settleAsync(tester);

    expect(find.text('Recording quality'), findsOneWidget);
    expect(
      find.text('Standard saves mono audio, about 29 MB per hour. High saves stereo, about 58 MB per hour. Only new '
          'recordings change.'),
      findsOneWidget,
    );
    final control = find.byKey(const ValueKey('recording-quality'));
    expect(tester.widget<SegmentedControl<RecordingQuality>>(control).value, RecordingQuality.standard);
    expect(find.descendant(of: control, matching: find.text('Standard')), findsOneWidget);
    expect(find.descendant(of: control, matching: find.text('High')), findsOneWidget);
    // Above the backup sections, under the recordings folder.
    expect(tester.getTopLeft(control).dy, greaterThan(tester.getTopLeft(find.text('Recordings folder')).dy));
    expect(tester.getTopLeft(control).dy, lessThan(tester.getTopLeft(find.text('FULL BACKUP')).dy));

    await tester.tap(find.descendant(of: control, matching: find.text('High')));
    await settleAsync(tester);
    expect((await tester.runAsync(SharedPreferences.getInstance))!.getString(PrefKeys.recordingQuality), 'high');
    expect(tester.widget<SegmentedControl<RecordingQuality>>(control).value, RecordingQuality.high);

    await tester.tap(find.descendant(of: control, matching: find.text('Standard')));
    await settleAsync(tester);
    expect((await tester.runAsync(SharedPreferences.getInstance))!.getString(PrefKeys.recordingQuality), 'standard');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(db.close);
  });
}
