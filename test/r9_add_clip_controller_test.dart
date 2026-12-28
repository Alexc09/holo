// R9: AddClipController without widgets. A fake tray records where the flow
// goes; the audio is FakeAudioTools, the voice store a temp folder.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_theme_ext.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/morphing_tray.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/microphone_watch.dart';
import 'package:holo/features/voices/models/voice_models.dart' show VoiceUndo;
import 'package:holo/features/voices/services/add_clip_controller.dart';
import 'package:holo/features/voices/services/voice_clip_store.dart';
import 'package:holo/features/voices/services/voice_repository.dart';
import 'package:holo/features/voices/widgets/voice_live_take.dart';
import 'package:holo/features/voices/widgets/voice_trimmer.dart' show TrimHandle;
import 'package:holo/features/widgets/services/widget_data_service.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart';
import 'support/seed.dart' as seed;

/// Records every move; [step] is the latest.
class _Tray implements MorphingTrayController {
  final moves = <String>[];
  Object? result;
  bool closed = false;
  TrayStep? _step;

  @override
  void go(TrayStep step, {bool replace = false}) {
    moves.add(replace ? 'replace ${step.title}' : 'go ${step.title}');
    _step = step;
  }

  @override
  void back() => moves.add('back');

  @override
  void close([Object? result]) {
    moves.add('close');
    closed = true;
    this.result = result;
  }

  @override
  bool get canGoBack => moves.isNotEmpty;

  @override
  TrayStep get step => _step!;
}

class _FakeRecordPlatform extends RecordPlatform {
  String? path;
  RecordConfig? config;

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
    this.config = config;
  }

  @override
  Future<String?> stop(String recorderId) async => path;
  @override
  Future<Amplitude> getAmplitude(String recorderId) async => Amplitude(current: -20, max: -5);
  @override
  Future<void> dispose(String recorderId) async {}
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Phone extends MicrophoneWatch {
  bool isBusyAtStart = false;
  bool isOn = false;

  @override
  Future<void> start() async {
    isOn = true;
    if (isBusyAtStart) onSoundLost!(true);
  }

  @override
  Future<void> stop() async => isOn = false;
}

Future<void> _until(bool Function() done, [String what = 'condition']) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue, reason: 'timed out waiting for $what');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root, cache;
  late AppDatabase db;
  late VoiceProfileRepository repo;
  late ProviderContainer container;
  late GlassToasts toasts;
  late FakeAudioTools tools;
  late void Function() restoreTools;
  late _Tray tray;
  final lengths = <String, int?>{};
  final made = <AddClipController>[];

  setUp(() async {
    mockStorage(prefs: {'voice_consent_seen': true});
    (root, _, cache) = await mockAppDirs('r9_add_clip_ctl');
    db = memoryDb();
    repo = VoiceProfileRepository(db, store: VoiceClipStore(root: () async => Directory(p.join(root.path, 'voices'))));
    container = ProviderContainer(overrides: [
      headlessRecordingProvider.overrideWith((ref) => HeadlessRecordingController(AudioRecorderService(), db, WidgetDataService(db))),
    ]);
    toasts = GlassToasts();
    lengths
      ..clear()
      ..addAll({'cut': 7000, 'import': 12000, 'clip': null, 'trim': 9000, 'take': 9000});
    tools = FakeAudioTools(lengthMs: (path) {
      final prefix = RegExp(r'^([a-z]+)_').firstMatch(p.basename(path));
      return prefix == null ? null : lengths[prefix[1]];
    });
    restoreTools = useAudioTools(tools);
    tray = _Tray();
  });

  tearDown(() async {
    for (final c in made) {
      c.dispose();
    }
    made.clear();
    restoreTools();
    container.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('holo/hotkey'), null);
    await db.close();
    root.deleteSync(recursive: true);
  });

  AddClipController controller({bool showSavedToast = true}) {
    final c = AddClipController(
      repo: repo,
      db: db,
      container: container,
      toasts: toasts,
      showSavedToast: showSavedToast,
      steps: (flow, step) => TrayStep(title: step.name, builder: (_) => const SizedBox()),
    );
    made.add(c);
    return c;
  }

  Future<void> seedRecording() async {
    final audio = File(p.join(root.path, 'r1.m4a'))..writeAsBytesSync(const [0]);
    await seed.seedRecording(db, 'r1', title: 'Weekly product sync', audioPath: audio.path);
    await seed.seedTranscript(db, 'r1', id: 't1', lines: const [
      ('A', 'A', 0, 4000, 'Morning, everyone.'),
      ('B', 'B', 4000, 7200, 'Thanks, I have the numbers.'),
      ('A', 'A', 7200, 9000, 'Go ahead.'),
      ('B', 'B', 9000, 12800, 'Signups are up twelve percent.'),
    ]);
  }

  Future<String> seedPerson(String name, List<int> clipMs) async {
    final person = await repo.createPerson(name);
    for (final (i, ms) in clipMs.indexed) {
      final f = File(p.join(root.path, 'seed_${name}_$i.m4a'))..writeAsStringSync('audio $i');
      await repo.addClip(person.id, audioPath: f.path, durationMs: ms, source: VoiceClipSource.live);
    }
    return person.id;
  }

  Future<void> ready(AddClipController c) => _until(() => c.canGoOn, 'the trimmer audio');

  group('begin', () {
    test('Pick source: recordings with lines, the title, who it is for', () async {
      await seedRecording();
      await seed.seedRecording(db, 'r2', title: 'No transcript');
      final sarah = await seedPerson('Sarah', []);

      final any = controller();
      expect(await any.begin(const AddClipPickSource()), AddClipStep.source);
      expect([for (final r in any.recordings) (r.recording.id, r.speakerCount)], [('r1', 2)]);
      expect((any.flowTitle, any.target, any.isNew), ('Add a voice clip', null, false));

      final forSarah = controller();
      await forSarah.begin(AddClipPickSource(forProfileId: sarah));
      expect((forSarah.flowTitle, forSarah.target), ('Add a clip for Sarah', sarah));

      final gone = controller();
      await gone.begin(const AddClipPickSource(forProfileId: 'deleted', newPersonOnly: true));
      expect((gone.flowTitle, gone.target, gone.isNew, gone.forProfileId), ('Add a person', 'new', true, null));
    });

    test('From a speaker / from lines: the passages, or straight to the trimmer', () async {
      await seedRecording();
      final speaker = controller();
      expect(await speaker.begin(const AddClipFromSpeaker(recordingId: 'r1', speakerId: 'B')), AddClipStep.passages);
      expect(speaker.picked, [2]);
    expect((speaker.pickedMs, speaker.speakerName('B')), (3200, 'Speaker B'));

      // Lines that aren't this speaker's: the passages with the first ticked.
      final wrong = controller();
      expect(
          await wrong.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [1, 3])),
          AddClipStep.passages);
      expect(wrong.picked, [2]);

      final lines = controller();
      expect(await lines.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [4, 2])),
          AddClipStep.trim);
      expect(lines.source, AddClipSource.recording);
    expect(lines.picked, [2, 4]);
      await ready(lines);
    });

    // Emulator QA 2026-12-14: Rename speaker › type "Sarah" › Save voice to
    // a profile showed "Speaker A’s passages" and an empty New person.
    test('From a speaker with a typed name: the passages and Save to start from it', () async {
      await seedRecording();
      final emily = controller();
      await emily.begin(const AddClipFromSpeaker(recordingId: 'r1', speakerId: 'B', typedName: ' Emily '));
      expect((emily.passagesTitle, emily.target, emily.isNew, emily.name), ('Emily’s passages', 'new', true, 'Emily'));
      emily.source = AddClipSource.recording;
      emily.prepare();
      await ready(emily);
      expect(emily.trimSourceName, 'Emily · 1 passage');
      await emily.trimNext(tray);
      expect(tray.moves, ['go saveTo'], reason: 'Save to still shows, with New person filled in');

      // A saved person of that name (any case) is offered as that person.
      final sarah = await seedPerson('Sarah', [5000]);
      final picked = controller();
      await picked.begin(const AddClipFromSpeaker(recordingId: 'r1', speakerId: 'B', typedName: 'sarah'));
      expect((picked.target, picked.isNew, picked.name), (sarah, false, ''));
      picked.source = AddClipSource.recording;
      picked.prepare();
      await ready(picked);
      await picked.trimNext(tray);
      expect(tray.moves, ['go saveTo', 'go saveTo'], reason: 'asks, never saves straight to Sarah');

      // No typed name: as before.
      final plain = controller();
      await plain.begin(const AddClipFromSpeaker(recordingId: 'r1', speakerId: 'B'));
      expect((plain.passagesTitle, plain.target, plain.name), ('Speaker B’s passages', null, ''));
    });

    test('a deleted recording or clip: nothing to show', () async {
      expect(await controller().begin(const AddClipFromSpeaker(recordingId: 'nope', speakerId: 'A')), isNull);
      expect(await controller().begin(const AddClipTrimExisting(clipId: 'nope')), isNull);
    });
  });

  test('passages: ticks stay in transcript order; the speakers in order of first line', () async {
    await seedRecording();
    final c = controller();
    await c.begin(const AddClipPickSource());
    await c.pickRecording(c.recordings.single);
    final h = AppTheme.fromMode(HoloThemeId.light).extension<HoloTheme>()!;
    expect([for (final s in c.speakersOf(h)) (s.id, s.name, s.passages.length, s.totalMs)],
        [('A', 'Speaker A', 2, 5800), ('B', 'Speaker B', 2, 7000)]);
    c.pickSpeaker('B');
    expect(c.picked, [2]);
    c.togglePassage(4);
    c.togglePassage(2);
    c.togglePassage(2);
    expect(c.picked, [2, 4]);
    expect(c.pickedMs, 7000);
    c.togglePassage(2);
    expect(c.picked, [4]);
  });

  test('the trimmer audio: cut once per pick, a failed cut says why', () async {
    await seedRecording();
    final c = controller();
    await c.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));
    await ready(c);
    expect((c.window.sourceMs, c.window.lengthMs, c.peaks!.length), (7000, 7000, 64));
    expect(c.trimSourceName, 'Speaker B · 2 passages');
    final cut = c.prepared!;
    expect(File(cut).existsSync(), isTrue);

    // Same pick: nothing redone.
    final runs = tools.argRuns.length;
    c.prepare();
    expect((tools.argRuns.length, c.preparing), (runs, false));

    // Another pick: the old cut is deleted, a new one made; this one fails.
    tools.fails = (cmd) => cmd.contains('voice_clips/cut_');
    c.togglePassage(4);
    c.prepare();
    await _until(() => c.prepError != null, 'the error');
    expect(c.prepError, 'holo couldn’t read this recording’s audio. Is its file still on this phone?');
    expect((c.canGoOn, c.preparing), (false, false));
    await _until(() => !File(cut).existsSync(), 'the old cut to go');
  });

  test('Save to: name rules, then a new person with the reminder first', () async {
    mockStorage(); // the reminder hasn't been seen
    await seedRecording();
    await seedPerson('Sarah', [5000]);
    final c = controller();
    await c.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));
    await ready(c);
    await c.trimNext(tray);
    expect(tray.moves, ['go saveTo']);

    await c.saveToNext(tray); // nobody picked: nothing happens
    c.pickTarget('new');
    await c.saveToNext(tray);
    expect(c.nameError, 'Type their name.');
    c.name = ' SARAH ';
    await c.saveToNext(tray);
    expect(c.nameError, 'Sarah is already saved. Pick Sarah below.');
    c.name = 'Megan';
    await c.saveToNext(tray);
    expect(tray.moves, ['go saveTo', 'go consent']);
    expect(await repo.countPeople(), 1, reason: 'nothing saved before the reminder');

    await c.commit();
    expect(tray.closed, isTrue);
    final r = tray.result! as AddClipResult;
    expect((r.profileName, r.newPerson), ('Megan', true));
    final megan = (await repo.getPerson(r.profileId))!;
    expect((megan.clips.single.id, megan.clips.single.sourceStartMs), (r.clipId, 4000));
    expect((toasts.toasts.single.message, toasts.toasts.single.sub), ('Megan saved', '1 clip · 7 s of 30 s'));

    await r.undo();
    expect(await repo.getPerson(r.profileId), isNull);
  });

  test('a window that starts in the second passage saves where it starts in the recording', () async {
    await seedRecording();
    final sarah = await seedPerson('Sarah', [5000]);
    final c = controller();
    await c.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));
    await ready(c);
    // The cut is 4.0–7.2 s then 9.0–12.8 s back to back; 4.0 s into it is
    // 0.8 s into the second passage.
    c.setWindow(c.window.move(TrimHandle.start, 4000));
    expect(c.window.startMs, 4000);
    await c.trimNext(tray);
    c.pickTarget(sarah);
    await c.saveToNext(tray);
    await c.commit();
    final clips = (await repo.getPerson(sarah))!.clips;
    expect(clips.last.sourceStartMs, 9800);
  });

  test('saved, but removing the Make room picks fails: the new clip is taken back out', () async {
    await seedRecording();
    final sarah = await seedPerson('Sarah', [25000]);
    final old = (await repo.getPerson(sarah))!.clips.single.id;
    repo = _FailingDropRepo(db, store: repo.store, failOn: old);
    final c = controller();
    await c.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2, 4]));
    await ready(c);
    await c.trimNext(tray);
    c.pickTarget(sarah);
    await c.saveToNext(tray);
    final before = (await repo.getPerson(sarah))!.clips.map((x) => x.id).toList();
    c.toggleDrop(old);
    await c.commit();
    expect((await repo.getPerson(sarah))!.clips.map((x) => x.id).toList(), before);
    expect(toasts.toasts.last.message, 'The clip wasn’t saved');
  });

  test('a clip over the room left by less than 0.1 s is saved without Make room (QA 1.1.8 Bug 5)', () async {
    await seedRecording();
    lengths['cut'] = 7008;
    final kevin = await seedPerson('Kevin', [10000, 13000]); // 7 s left
    final c = controller(showSavedToast: false);
    await c.begin(AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: const [2, 4]));
    c.target = kevin;
    await ready(c);
    expect(c.window.lengthMs, 7008);
    await c.trimNext(tray);
    expect(tray.moves, isNot(contains('go makeRoom')));
    expect(tray.closed, isTrue);
    final total = (await repo.getPerson(kevin))!.totalMs;
    expect(total, inInclusiveRange(30000, 30099), reason: 'at most the 0.1 s the screen can’t show over 30 s');
  });

  test('Make room: over 30 s goes to Make room; the picks go on save; Undo brings them back', () async {
    await seedRecording();
    final sarah = await seedPerson('Sarah', [9000, 7000, 8000]);
    final ids = [for (final x in (await repo.getPerson(sarah))!.clips) x.id];
    final c = controller(showSavedToast: false);
    await c.begin(AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: const [2, 4]));
    c.target = sarah; // as if picked on Save to
    await ready(c);
    await c.trimNext(tray);
    expect(tray.moves, ['go makeRoom']);
    expect((c.roomPlan.overMs, c.roomPlan.status, c.roomPlan.button), (1000, 'Remove 1 s more', 'Save'));

    c.toggleDrop(ids[1]);
    expect((c.roomPlan.fits, c.roomPlan.button), (true, 'Remove 1 clip and save'));
    await c.consentThenSave();
    expect(tray.closed, isTrue);
    expect(toasts.toasts, isEmpty, reason: 'showSavedToast: false');
    final after = (await repo.getPerson(sarah))!.clips;
    expect([for (final x in after) x.durationMs], [9000, 8000, 7000]);

    await (tray.result! as AddClipResult).undo();
    expect([for (final x in (await repo.getPerson(sarah))!.clips) x.id], ids);
  });

  test('Record now: start, Stop, then the trimmer replaces the live step; the take is the audio', () async {
    final before = RecordPlatform.instance;
    final record = _FakeRecordPlatform();
    RecordPlatform.instance = record;
    addTearDown(() => RecordPlatform.instance = before);
    final c = controller();
    await c.begin(const AddClipPickSource());
    c.startLive(tray);
    expect(tray.moves, ['go live']);
    expect(c.source, AddClipSource.live);
    await _until(() => c.take?.isRecording ?? false, 'the take');

    await c.finishLive();
    expect(tray.moves, ['go live', 'replace trim']);
    expect(c.take, isNull);
    await ready(c);
    expect((c.prepared, c.window.sourceMs, c.trimSourceName), (record.path, 9000, 'Just recorded'));

    c.dispose();
    made.remove(c);
    await _until(() => !File(record.path!).existsSync(), 'the take to be deleted');
  });

  group('Record now and a call', () {
    late _FakeRecordPlatform record;
    late _Phone phone;
    late int limits;
    late VoiceTakeRecorder take;

    setUp(() {
      final before = RecordPlatform.instance;
      RecordPlatform.instance = record = _FakeRecordPlatform();
      addTearDown(() => RecordPlatform.instance = before);
      phone = _Phone();
      limits = 0;
      take = VoiceTakeRecorder(microphone: phone, onLimit: () => limits++);
      addTearDown(take.dispose);
    });

    test('a call ends the take as Stop does: what was said before it is kept', () async {
      await take.start();
      expect((take.isRecording, record.config!.audioInterruption), (true, AudioInterruptionMode.none));
      phone.onSoundLost!(true);
      expect(limits, 1);
      expect((await take.stop())!.path, record.path);
      expect(phone.isOn, isFalse);
      phone.onSoundLost!(true);
      expect(limits, 1);
    });

    test('a call already on: the take fails instead of recording silence, and its file is gone', () async {
      phone.isBusyAtStart = true;
      await take.start();
      expect((take.status, limits, phone.isOn), (VoiceTakeStatus.failed, 0, false));
      expect(File(record.path!).existsSync(), isFalse);
    });
  });

  test('Import a file: a cancelled picker goes nowhere; a picked file is converted and discarded after', () async {
    final picked = File(p.join(cache.path, 'picked', '1', 'Call with Ben.m4a'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(const [9]);
    var answer = <Map<String, Object>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('holo/hotkey'), (call) async => answer);
    final c = controller();
    await c.begin(const AddClipPickSource(newPersonOnly: true));
    await c.importFile(tray);
    expect(tray.moves, isEmpty);
    expect(c.source, isNull);

    answer = [
      {'name': 'Call with Ben.m4a', 'size': 1, 'path': picked.path},
    ];
    await c.importFile(tray);
    expect(tray.moves, ['go trim']);
    expect((c.source, c.trimSourceName), (AddClipSource.file, 'Call with Ben.m4a'));
    await ready(c);
    expect(c.window.sourceMs, 12000);

    c.dispose();
    made.remove(c);
    await _until(() => !picked.existsSync(), 'the picked copy to go');
  });

  test('Trim clip: the whole clip just closes; a cut window replaces the audio with Undo', () async {
    final mike = await seedPerson('Mike', [12000]);
    final clip = (await repo.getPerson(mike))!.clips.single;

    final whole = controller();
    expect(await whole.begin(AddClipTrimExisting(clipId: clip.id)), AddClipStep.trim);
    await ready(whole);
    expect((whole.trimSourceName, whole.window.isWhole), ('Recorded live', true));
    await whole.trimNext(tray);
    expect(tray.moves, ['close']);
    expect(tray.result, isNull);

    final cut = controller();
    final t2 = _Tray();
    await cut.begin(AddClipTrimExisting(clipId: clip.id));
    await ready(cut);
    cut.setWindow(cut.window.move(TrimHandle.start, 3000));
    await cut.trimNext(t2);
    final r = t2.result! as AddClipResult;
    expect((r.clipId, r.newPerson, r.profileName), (clip.id, false, 'Mike'));
    expect((await repo.getPerson(mike))!.clips.single.durationMs, 9000);
    expect(toasts.toasts.first.message, 'Clip trimmed to 9 s');
    await r.undo();
    expect((await repo.getPerson(mike))!.clips.single.durationMs, 12000);
  });

  test('a failed save: error toast, not busy, nobody created; a second tap while saving is ignored', () async {
    await seedRecording();
    final c = controller();
    await c.begin(const AddClipFromSegments(recordingId: 'r1', speakerId: 'B', segmentIds: [2]));
    await ready(c);
    c.target = 'new';
    c.name = 'Jake';
    // The kept window is all of the cut, so the clip is a file copy; make the
    // copy fail by removing the cut first.
    File(c.prepared!).deleteSync();
    final first = c.commit();
    final second = c.commit(); // busy: returns at once
    await second;
    await first;
    expect((c.busy, tray.closed), (false, false));
    expect(toasts.toasts.single.message, 'The clip wasn’t saved');
    expect(await repo.countPeople(), 0);
  });
}

/// Removing [failOn] throws, as a failed database write would.
class _FailingDropRepo extends VoiceProfileRepository {
  _FailingDropRepo(super.db, {super.store, required this.failOn});
  final String failOn;

  @override
  Future<VoiceUndo> removeClips(List<String> clipIds) {
    if (clipIds.contains(failOn)) throw StateError('write failed');
    return super.removeClips(clipIds);
  }
}
