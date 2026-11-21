// R9 pins for the add-a-clip flow, driven through its public entry point
// (showAddClipFlow) with the audio on FakeAudioTools: a clip from transcript
// lines, a live take, an imported file, Trim clip, the 30 s Make room limit,
// and naming + saving a new person. Each pins the ffmpeg commands, what lands
// in the voice store, the toast, Undo and the temp files left behind.
// Written on the old add_clip_flow.dart and kept unchanged through the split.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/features/home/providers/recordings_provider.dart' show databaseProvider;
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/transcription/widgets/transcript_states.dart' show HoloPrimaryButton;
import 'package:holo/features/voices/providers/voice_providers.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/widgets/add_clip_flow.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart' as seed;

class _Recorder extends HeadlessRecordingController {
  _Recorder(AppDatabase db) : super(AudioRecorderService(), db, WidgetDataService(db));
}

/// The `record` plugin without a microphone: permission granted, start
/// writes a few bytes at the path, stop hands the path back.
class _FakeRecordPlatform extends RecordPlatform {
  String? path;

  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async => true;
  @override
  Future<void> start(String recorderId, RecordConfig config, {required String path}) async {
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(const [1, 2, 3]);
    this.path = path;
  }

  @override
  Future<String?> stop(String recorderId) async => path;
  @override
  Future<Amplitude> getAmplitude(String recorderId) async => Amplitude(current: -20, max: -5);
  @override
  Future<bool> isRecording(String recorderId) async => path != null;
  @override
  Future<bool> isPaused(String recorderId) async => false;
  @override
  Future<void> dispose(String recorderId) async {}
  @override
  Future<void> cancel(String recorderId) async {}
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _consentSeen = 'voice_consent_seen';

void main() {
  late Directory root, cache;
  late AppDatabase db;
  late VoiceProfileRepository repo;
  late _Recorder recorder;
  late GlassToasts toasts;
  late FakeAudioTools tools;
  late void Function() restoreTools;
  late RecordPlatform recordBefore;
  late _FakeRecordPlatform record;

  /// ffmpeg output lengths by file-name prefix (cut_, import_, clip_, trim_, take_).
  final lengths = <String, int?>{};

  setUp(() async {
    mockStorage(prefs: {_consentSeen: true});
    (root, _, cache) = await mockAppDirs('r9_add_clip');
    db = memoryDb();
    repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => Directory(p.join(root.path, 'voices'))));
    recorder = _Recorder(db);
    toasts = GlassToasts();
    lengths
      ..clear()
      ..addAll({'cut': 7000, 'import': 12000, 'clip': null, 'trim': 11000, 'take': 9000});
    tools = FakeAudioTools(lengthMs: (path) {
      final prefix = RegExp(r'^([a-z]+)_').firstMatch(p.basename(path));
      return prefix == null ? null : lengths[prefix[1]];
    });
    restoreTools = useAudioTools(tools);
    recordBefore = RecordPlatform.instance;
    record = _FakeRecordPlatform();
    RecordPlatform.instance = record;
  });

  tearDown(() async {
    restoreTools();
    RecordPlatform.instance = recordBefore;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('holo/hotkey'), null);
    await db.close();
    root.deleteSync(recursive: true);
  });

  // ── fixtures ──────────────────────────────────────────────────────────────

  /// r1 "Weekly product sync": A 0–4 s, B 4–7.2 s, A 7.2–9 s, B 9–12.8 s
  /// (segment ids 1–4).
  Future<String> seedRecording() async {
    final audio = File(p.join(root.path, 'r1.m4a'))..writeAsBytesSync(const [0]);
    await seed.seedRecording(db, 'r1', title: 'Weekly product sync', audioPath: audio.path);
    await seed.seedTranscript(db, 'r1', id: 't1', lines: const [
      ('A', 'A', 0, 4000, 'Morning, everyone.'),
      ('B', 'B', 4000, 7200, 'Thanks, I have the numbers.'),
      ('A', 'A', 7200, 9000, 'Go ahead.'),
      ('B', 'B', 9000, 12800, 'Signups are up twelve percent.'),
    ]);
    return audio.path;
  }

  /// A person with clips of [clipMs] (each a small file in the store).
  Future<String> seedPerson(String name, List<int> clipMs) async {
    final person = await repo.createPerson(name);
    for (final (i, ms) in clipMs.indexed) {
      final f = File(p.join(root.path, 'seed_${name}_$i.m4a'))..writeAsStringSync('audio $i');
      await repo.addClip(person.id, audioPath: f.path, durationMs: ms, source: VoiceClipSource.live);
    }
    return person.id;
  }

  /// The document picker hands back [name] (a copy in cache/picked/1/).
  String pickerReturns(String name) {
    final file = File(p.join(cache.path, 'picked', '1', name))
      ..createSync(recursive: true)
      ..writeAsBytesSync(const [9, 9]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('holo/hotkey'), (call) async {
      if (call.method == 'pickDocuments') {
        return [
          {'name': name, 'size': 2, 'path': file.path},
        ];
      }
      return null;
    });
    return file.path;
  }

  // ── driving ───────────────────────────────────────────────────────────────

  /// Lets real work (database, files, the fake ffmpeg) run between frames.
  Future<void> settle(WidgetTester tester, {bool Function()? until, bool animations = true}) async {
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 20));
      if (until != null && until() && i > 3) break;
    }
    if (animations) await tester.pumpAndSettle();
    // Work a closing tray starts a frame later (the flow's clean-up).
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    if (until != null) expect(until(), isTrue);
  }

  AddClipResult? result;
  var closed = false;

  Future<void> open(WidgetTester tester, AddClipStart start) async {
    result = null;
    closed = false;
    await tester.pumpWidget(testApp(
      overrides: [
        databaseProvider.overrideWithValue(db),
        voiceRepositoryProvider.overrideWithValue(repo),
        headlessRecordingProvider.overrideWith((ref) => recorder),
        glassToastsProvider.overrideWithValue(toasts),
      ],
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () async {
            result = await showAddClipFlow(context, ref, start: start);
            closed = true;
          },
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text, {bool Function()? until}) async {
    await tester.tap(find.text(text));
    await settle(tester, until: until);
  }

  /// [path] as `<folder>/<name>`, a temp file's time stamp as `*`
  /// (`voice_clips/cut_*`).
  String short(String path) {
    final name = p.basename(path).replaceFirstMapped(RegExp(r'^([a-z]+)_\d+.*$'), (m) => '${m[1]}_*');
    return '${p.basename(p.dirname(path))}/$name';
  }

  /// Every ffmpeg run's arguments, paths [short].
  List<String> runs() => [
        for (final a in tools.argRuns) a.map((s) => s.startsWith('/') ? short(s) : s).join(' '),
      ];

  /// The step's main button reads [label] and can be pressed (the trimmer's
  /// Next waits for the waveform).
  bool ready(String label) =>
      find.byType(HoloPrimaryButton).evaluate().map((e) => e.widget as HoloPrimaryButton).any((b) => b.label == label && b.enabled);

  List<String> tempClips() {
    final dir = Directory(p.join(cache.path, 'voice_clips'));
    return dir.existsSync() ? [for (final f in dir.listSync()) p.basename(f.path)] : const [];
  }

  HoloToast lastToast() => toasts.toasts.first;

  // ── tests ─────────────────────────────────────────────────────────────────

  testWidgets('transcript lines → new person: cut, reminder, save, toast, Undo', (tester) async {
    mockStorage(); // the reminder hasn't been seen yet
    final audio = (await tester.runAsync(seedRecording))!;
    await open(tester, const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));

    expect(find.text('Keep the best part'), findsOneWidget);
    expect(find.text('Speaker B · 2 passages · 0:07. Drag the handles to keep the clearest part.'), findsOneWidget);
    expect(find.text('7.0 s'), findsOneWidget);
    expect(runs(), [
      '-y -ss 4.000 -t 3.200 -i ${short(audio)} -ss 9.000 -t 3.800 '
          '-i ${short(audio)} -filter_complex [0:a][1:a]concat=n=2:v=0:a=1[out] '
          '-map [out] -vn -ac 1 -ar 24000 -c:a aac -b:a 64k voice_clips/cut_*',
      '-y -i voice_clips/cut_* -vn -ac 1 -ar 4000 -f s16le -c:a pcm_s16le cache/pcm_*',
    ]);

    await tap(tester, 'Next');
    expect(find.text('Save to'), findsOneWidget);
    expect(find.text('Whose voice is this 7 s clip?'), findsOneWidget);
    expect(find.text('New person'), findsOneWidget);
    // Nothing picked yet: Save is off.
    await tap(tester, 'Save');
    expect(find.text('Save to'), findsOneWidget);

    await tap(tester, 'New person');
    expect(find.text('Their name'), findsOneWidget);
    await tap(tester, 'Save');
    expect(find.text('Type their name.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Sarah ');
    await settle(tester);
    expect(find.text('Type their name.'), findsNothing, reason: 'typing clears the error');
    await tap(tester, 'Save');
    expect(find.text('Before you save'), findsOneWidget);
    await tap(tester, 'I understand', until: () => closed);

    expect(find.text('Before you save'), findsNothing);
    final people = (await tester.runAsync(repo.getPeople))!;
    expect(people.map((x) => x.name), ['Sarah']);
    final clip = people.single.clips.single;
    expect((clip.durationMs, clip.source, clip.recordingId, clip.sourceTitle, clip.sourceStartMs),
        (7000, VoiceClipSource.recording, 'r1', 'Weekly product sync', 4000));
    expect(result!.profileName, 'Sarah');
    expect(result!.newPerson, isTrue);
    expect(result!.clipId, clip.id);
    // All of the cut is kept, so the clip is a copy of it (no third ffmpeg run).
    expect(tools.argRuns, hasLength(2));
    expect(tempClips(), isEmpty, reason: 'the cut and the copy are gone once the tray closes');

    final t = lastToast();
    expect((t.message, t.sub, t.kind), ('Sarah saved', '1 clip · 7 s of 30 s', ToastKind.success));
    t.undo!();
    await settle(tester, until: () => true);
    expect(await tester.runAsync(repo.countPeople), 0);
  });

  testWidgets('a new person needs a name nobody has (Save to)', (tester) async {
    await tester.runAsync(seedRecording);
    await tester.runAsync(() => seedPerson('Sarah', [5000]));
    await open(tester, const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2]));
    await tap(tester, 'Next');
    await tap(tester, 'New person');
    await tester.enterText(find.byType(TextField), ' sarah');
    await tap(tester, 'Save');
    expect(find.text('Sarah is already saved. Pick Sarah below.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Emily');
    await settle(tester);
    expect(find.textContaining('already saved'), findsNothing);
    await tap(tester, 'Save', until: () => closed);
    final names = [for (final x in (await tester.runAsync(repo.getPeople))!) x.name];
    expect(names, containsAll(['Sarah', 'Emily']));
    expect(lastToast().message, 'Emily saved');
  });

  testWidgets('Add a person + Import a file: Who is this?, name rules, Done on the keyboard saves', (tester) async {
    await tester.runAsync(() => seedPerson('Sarah', [5000]));
    final picked = pickerReturns('Call with Ben.m4a');
    await open(tester, const AddClipPickSource(newPersonOnly: true));
    expect(find.text('Add a person'), findsOneWidget);
    await tap(tester, 'Import a file', until: () => ready('Next'));

    expect(find.text('Keep the best part'), findsOneWidget);
    expect(find.text('Call with Ben.m4a · 0:12. Drag the handles to keep the clearest part.'), findsOneWidget);
    expect(find.text('12.0 s'), findsOneWidget);
    expect(runs().first, '-y -i 1/Call with Ben.m4a -vn -ac 1 -ar 24000 -c:a aac -b:a 64k voice_clips/import_*');

    await tap(tester, 'Next');
    expect(find.text('Who is this?'), findsOneWidget);
    expect(find.text('This 12 s clip starts their voice profile.'), findsOneWidget);
    expect(find.text('New person'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Sarah');
    await tap(tester, 'Save');
    expect(find.text('Sarah is already saved. Use another name.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Ben');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester, until: () => closed);

    final ben = (await tester.runAsync(repo.getPeople))!.firstWhere((x) => x.name == 'Ben');
    final clip = ben.clips.single;
    expect((clip.durationMs, clip.source, clip.recordingId, clip.sourceTitle, clip.sourceStartMs),
        (12000, VoiceClipSource.file, null, 'Call with Ben.m4a', null));
    expect(lastToast().message, 'Ben saved');
    expect(File(picked).existsSync(), isFalse, reason: 'the picked copy is discarded with the flow');
    expect(tempClips(), isEmpty);
  });

  testWidgets('Import a file for a person: a long file keeps 20 s, cut on save', (tester) async {
    final mike = (await tester.runAsync(() => seedPerson('Mike', [])))!;
    lengths['import'] = 40000;
    lengths['trim'] = 20000;
    pickerReturns('Standup.m4a');
    await open(tester, AddClipPickSource(forProfileId: mike));
    expect(find.text('Add a clip for Mike'), findsOneWidget);
    await tap(tester, 'Import a file', until: () => ready('Next'));
    expect(find.text('Standup.m4a · 0:40. Drag the handles to keep the clearest part.'), findsOneWidget);

    // The person is already chosen: Next saves straight away.
    await tap(tester, 'Next', until: () => closed);
    expect(runs().last, '-y -ss 0.000 -t 20.000 -i voice_clips/import_* -filter_complex [0:a]concat=n=1:v=0:a=1[out] -map [out] -vn -ac 1 -ar 24000 -c:a aac -b:a 64k voice_clips/clip_*');
    final clip = (await tester.runAsync(() => repo.getPerson(mike)))!.clips.single;
    expect((clip.durationMs, clip.source, clip.sourceTitle), (20000, VoiceClipSource.file, 'Standup.m4a'));
    final t = lastToast();
    expect((t.message, t.sub), ('Clip saved to Mike', '1 clip · 20 s of 30 s'));
    expect(result!.newPerson, isFalse);
    expect(tempClips(), isEmpty);
  });

  testWidgets('Record now: a live take, Stop, then saved to the person (converted)', (tester) async {
    final mike = (await tester.runAsync(() => seedPerson('Mike', [4000])))!;
    await open(tester, AddClipPickSource(forProfileId: mike));
    expect(find.text('They talk for 10–20 s, right here'), findsOneWidget);
    await tester.tap(find.text('Record now'));
    await settle(tester, until: () => record.path != null, animations: false);
    expect(find.text('Record their voice'), findsOneWidget);
    expect(find.text('Ask them to talk naturally for 10–20 s.'), findsOneWidget);
    final take = record.path!;

    await tester.tap(find.text('Stop'));
    await settle(tester, until: () => ready('Next'));
    expect(find.text('Keep the best part'), findsOneWidget);
    expect(find.text('Just recorded · 0:09. Drag the handles to keep the clearest part.'), findsOneWidget);
    expect(tools.lengthCalls.map((c) => p.basename(c.$1)), [p.basename(take)]);

    lengths['clip'] = 9000;
    await tap(tester, 'Next', until: () => closed);
    expect(runs().last, '-y -i ${short(take)} -vn -ac 1 -ar 24000 -c:a aac -b:a 64k voice_clips/clip_*');
    final clips = (await tester.runAsync(() => repo.getPerson(mike)))!.clips;
    expect([for (final c in clips) (c.durationMs, c.source, c.sourceTitle)],
        [(4000, VoiceClipSource.live, null), (9000, VoiceClipSource.live, null)]);
    expect(lastToast().message, 'Clip saved to Mike');
    expect(File(take).existsSync(), isFalse, reason: 'the take is deleted with the flow');
  });

  testWidgets('Record now, then Cancel: back on the source step, nothing kept', (tester) async {
    await open(tester, const AddClipPickSource());
    await tester.tap(find.text('Record now'));
    await settle(tester, until: () => record.path != null, animations: false);
    final take = record.path!;
    await tester.tap(find.text('Cancel'));
    await settle(tester, until: () => find.text('Where is their voice?').evaluate().isNotEmpty);
    expect(File(take).existsSync(), isFalse);
    expect(tools.argRuns, isEmpty);
  });

  testWidgets('a clip a few ms over the room left reads as fitting and saves (QA 1.1.8 Bug 5)', (tester) async {
    await tester.runAsync(seedRecording);
    lengths['cut'] = 7008; // reads "7 s"
    final kevin = (await tester.runAsync(() => seedPerson('Kevin', [10000, 13000])))!;
    await open(tester, const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));
    await tap(tester, 'Next');
    expect(find.text('7 s left'), findsOneWidget);
    expect(find.text('7 s left · you’ll remove a clip'), findsNothing);
    await tap(tester, 'Kevin');
    await tap(tester, 'Save', until: () => closed);
    expect(find.text('Make room'), findsNothing);
    expect((await tester.runAsync(() => repo.getPerson(kevin)))!.clips, hasLength(3));
  });

  testWidgets('Make room: a clip that is over 30 s asks which clips go, then saves and Undo puts them back',
      (tester) async {
    await tester.runAsync(seedRecording);
    // Sarah: 9 + 7 + 8 = 24 s; the new clip is 7 s, 1 s over.
    final sarah = (await tester.runAsync(() => seedPerson('Sarah', [9000, 7000, 8000])))!;
    final before = [for (final c in (await tester.runAsync(() => repo.getPerson(sarah)))!.clips) c.id];
    await open(tester, const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));
    await tap(tester, 'Next');
    expect(find.text('6 s left · you’ll remove a clip'), findsOneWidget);
    await tap(tester, 'Sarah');
    // Room is needed, so Save to's button reads Next.
    expect(find.text('Next'), findsOneWidget);
    await tap(tester, 'Next');

    expect(find.text('Make room'), findsOneWidget);
    expect(find.text('Sarah has 6 s left. This clip is 7 s, so pick clips to remove.'), findsOneWidget);
    expect(find.text('Remove 1 s more'), findsOneWidget);
    expect(find.text('Keep'), findsNWidgets(3));
    await tap(tester, 'Save'); // off until it fits
    expect(find.text('Make room'), findsOneWidget);

    await tester.tap(find.text('9 s'));
    await settle(tester);
    expect(find.text('Will be removed'), findsOneWidget);
    expect(find.text('Fits · 22 s of 30 s'), findsOneWidget);
    await tap(tester, 'Remove 1 clip and save', until: () => closed);

    final clips = (await tester.runAsync(() => repo.getPerson(sarah)))!.clips;
    expect([for (final c in clips) c.durationMs], [7000, 8000, 7000]);
    final t = lastToast();
    expect((t.message, t.sub), ('Clip saved to Sarah', '3 clips · 22 s of 30 s · 1 clip removed'));

    await tester.runAsync(result!.undo);
    final back = (await tester.runAsync(() => repo.getPerson(sarah)))!.clips;
    expect([for (final c in back) c.id], before);
  });

  testWidgets('Trim clip: moving the start trims it in place, with Undo', (tester) async {
    final semantics = tester.ensureSemantics();
    final mike = (await tester.runAsync(() => seedPerson('Mike', [12000])))!;
    final clip = (await tester.runAsync(() => repo.getPerson(mike)))!.clips.single;
    final stored = (await tester.runAsync(() => repo.clipPath(clip)))!;
    await open(tester, AddClipTrimExisting(clipId: clip.id));
    expect(find.text('Trim clip'), findsOneWidget);
    expect(find.text('Recorded live · 0:12. Drag the handles to keep the clearest part.'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(runs(), ['-y -i ${short(stored)} -vn -ac 1 -ar 4000 -f s16le -c:a pcm_s16le cache/pcm_*']);

    for (var i = 0; i < 10; i++) {
      tester.semantics.increase(find.semantics.byLabel('Start'));
      await tester.pump();
    }
    await settle(tester);
    expect(find.text('11.0 s'), findsOneWidget);

    await tap(tester, 'Save', until: () => closed);
    expect(runs().last, '-y -ss 1.000 -t 11.000 -i ${short(stored)} -filter_complex [0:a]concat=n=1:v=0:a=1[out] -map [out] -vn -ac 1 -ar 24000 -c:a aac -b:a 64k voice_clips/trim_*');
    final after = (await tester.runAsync(() => repo.getPerson(mike)))!.clips.single;
    expect((after.id, after.durationMs), (clip.id, 11000));
    final t = lastToast();
    expect((t.message, t.sub), ('Clip trimmed to 11 s', 'Mike · 1 clip · 11 s of 30 s'));
    expect((result!.profileName, result!.clipId, result!.newPerson), ('Mike', clip.id, false));

    await tester.runAsync(result!.undo);
    expect((await tester.runAsync(() => repo.getPerson(mike)))!.clips.single.durationMs, 12000);
    expect(tempClips(), isEmpty);
    semantics.dispose();
  });

  testWidgets('a save whose audio fails: error toast with Try again, nobody created', (tester) async {
    await tester.runAsync(seedRecording);
    lengths['import'] = 40000;
    tools.fails = (cmd) => cmd.contains('voice_clips/clip_');
    pickerReturns('Standup.m4a');
    await open(tester, const AddClipPickSource(newPersonOnly: true));
    await tap(tester, 'Import a file', until: () => ready('Next'));
    await tap(tester, 'Next');
    await tester.enterText(find.byType(TextField), 'Jake');
    await tap(tester, 'Save', until: () => toasts.toasts.isNotEmpty);
    final t = lastToast();
    expect((t.message, t.sub, t.kind, t.action?.label),
        ('The clip wasn’t saved', 'holo couldn’t write the audio', ToastKind.error, 'Try again'));
    expect(find.text('Who is this?'), findsOneWidget, reason: 'the tray stays open');
    expect(find.text('Save'), findsOneWidget, reason: 'not stuck on Saving…');
    expect(await tester.runAsync(repo.countPeople), 0);
    expect(closed, isFalse);
  });
}
