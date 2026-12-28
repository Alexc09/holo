// Crash-safe recording (F1): the recorder starts a new m4a every
// `recording.pieceMinutes` of recording time and joins the pieces into one
// file at Stop (FFmpeg concat, -c copy). A recording cut off when holo is
// closed keeps every finished piece; the next start joins them and says how
// much was kept. A join that fails keeps every piece for the next start.
//
// The joins run this computer's ffmpeg (HostAudioTools) on real AAC m4a
// pieces; those tests skip without ffmpeg.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/app_container.dart';
import 'package:holo/core/services/background_work_keeper.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_host.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';
import 'package:holo/features/recording/services/headless_recording_controller.dart';
import 'package:holo/features/recording/services/recording_host.dart';
import 'package:holo/features/recording/services/recording_journal.dart';
import 'package:holo/features/recording/services/recording_pieces.dart';
import 'package:holo/features/widgets/services/widget_data_service.dart';

import 'support/app_harness.dart';
import 'support/audio_tools_fakes.dart';
import 'support/platform_mocks.dart';
import 'unfinished_audio_test.dart' show unfinishedM4a;

/// The plugin's recorder without a microphone: logs what it is asked to do.
class _PluginRecorder implements AudioRecorder {
  _PluginRecorder(this.log, {this.stopThrows = false, this.deaf = false, this.writes = true});
  final List<String> log;
  final bool stopThrows;

  /// iOS refused the start: the plugin doesn't say so, the level stays lowest.
  final bool deaf;

  /// Puts something in its file, as a recorder that records does.
  final bool writes;
  String? path;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    this.path = path;
    log.add('start ${p.basename(path)}${config.iosConfig.manageAudioSession ? '' : ' (microphone as it is)'}');
    if (writes) File(path).writeAsBytesSync([1]);
  }

  @override
  Future<String?> stop() async {
    log.add('stop ${p.basename(path!)}');
    if (stopThrows) throw Exception('stop failed');
    return path;
  }

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> resume() async => log.add('resume');

  @override
  Future<bool> isRecording() async => true;

  @override
  Future<void> dispose() async {}

  @override
  Future<Amplitude> getAmplitude() async => Amplitude(current: deaf ? -160 : -30, max: 0);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

/// A recorder whose start fails.
class _RefusedRecorder extends _PluginRecorder {
  _RefusedRecorder(super.log);

  @override
  Future<void> start(RecordConfig config, {required String path}) async => throw Exception('refused');
}

/// The microphone for the controller: writes a real m4a tone for the first
/// piece and [extra] more pieces into the pieces folder, as the recorder
/// would after that many switches.
class _PiecesAudio extends AudioRecorderService {
  _PiecesAudio({this.extra = 2, this.firstUnfinished = false});
  final int extra;

  /// The first piece's stop failed: it has no index.
  final bool firstUnfinished;
  static const seconds = 2.0;
  String? _first;
  final _made = <String>[];

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<void> start(String path) async {
    _first = path;
    _made.clear();
    if (firstUnfinished) {
      await File(path).create(recursive: true);
      await File(path).writeAsBytes(unfinishedM4a());
    } else {
      await HostAudioTools.tone(path, seconds);
    }
    for (var n = 2; n < extra + 2; n++) {
      _made.add(await HostAudioTools.tone(piecePath(piecesDir!, n), seconds, hz: 440 + 110 * n));
    }
  }

  @override
  List<String> get extraPieces => List.unmodifiable(_made);

  @override
  Future<String?> stop() async => _first;
}

Future<double> _seconds(String path) async => (await HostAudioTools().probeSeconds(path))!;

/// FFmpeg whose join keeps only [keep]'s audio (a join that lost the rest).
class _ShortJoin extends HostAudioTools {
  _ShortJoin(this.keep);
  final String keep;

  @override
  Future<bool> ffmpegArgs(List<String> args) async {
    if (!args.contains('concat')) return super.ffmpegArgs(args);
    await File(keep).copy(args.last);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final ffmpegSkip = HostAudioTools.skipReason;

  late Directory root;
  late Future<String> Function() oldRoot;
  late bool Function() oldInPieces;
  late Future<int?> Function() oldFree;

  setUp(() async {
    oldFree = recordingFreeBytes;
    root = await Directory.systemTemp.createTemp('rec_pieces_');
    SharedPreferences.setMockInitialValues({});
    oldRoot = recordingPiecesRoot;
    oldInPieces = recordsInPieces;
    recordingPiecesRoot = () async => p.join(root.path, 'support', 'recording_pieces');
    recordsInPieces = () => true;
  });

  tearDown(() async {
    recordingFreeBytes = oldFree;
    recordingPiecesRoot = oldRoot;
    recordsInPieces = oldInPieces;
    await root.delete(recursive: true);
  });

  group('the recorder starts a new piece every pieceLength of recording time', () {
    late List<String> log;
    late AudioRecorderService service;

    setUp(() {
      log = [];
      service = AudioRecorderService(createRecorder: () => _PluginRecorder(log))
        ..pieceTick = const Duration(milliseconds: 10)
        ..pieceLength = const Duration(milliseconds: 100);
    });

    tearDown(() => service.dispose());

    test('switches on time, pauses don\'t count, Stop returns the first piece and the rest in order', () async {
      final dir = p.join(root.path, 'pieces');
      service.piecesDir = dir;
      await service.start(p.join(root.path, 'Talk.m4a'));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(log, ['start Talk.m4a'], reason: 'not a full piece yet');

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(log, ['start Talk.m4a', 'stop Talk.m4a', 'start piece_0002.m4a'],
          reason: 'the old piece is stopped (its index written) before the next one starts');
      expect(Directory(dir).existsSync(), isTrue);

      await service.pause();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(log.last, 'pause', reason: 'paused time is not recording time');

      await service.resume();
      // Real timers: stop as soon as the third piece starts.
      for (var i = 0; i < 100 && !log.contains('start piece_0003.m4a'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(log.where((l) => l.startsWith('start')), ['start Talk.m4a', 'start piece_0002.m4a', 'start piece_0003.m4a']);

      final first = await service.stop();
      expect(first, p.join(root.path, 'Talk.m4a'));
      expect(service.extraPieces, [piecePath(dir, 2), piecePath(dir, 3)]);
      expect(log.last, 'stop piece_0003.m4a');
    });

    test('the first piece\'s stop failed at the switch: Stop still returns the first piece, never the last', () async {
      var made = 0;
      service = AudioRecorderService(createRecorder: () => _PluginRecorder(log, stopThrows: made++ == 0))
        ..pieceTick = const Duration(milliseconds: 10)
        ..pieceLength = const Duration(milliseconds: 100);
      final dir = p.join(root.path, 'pieces');
      service.piecesDir = dir;
      await service.start(p.join(root.path, 'Talk.m4a'));
      for (var i = 0; i < 100 && !log.contains('start piece_0002.m4a'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final first = await service.stop();
      expect(first, p.join(root.path, 'Talk.m4a'), reason: 'the recording is the first piece on, whatever its stop said');
      expect(service.extraPieces, [piecePath(dir, 2)]);
    });

    test('a second Stop returns nothing and no pieces (never the same pieces twice)', () async {
      final dir = p.join(root.path, 'pieces');
      service.piecesDir = dir;
      await service.start(p.join(root.path, 'Talk.m4a'));
      for (var i = 0; i < 100 && !log.contains('start piece_0002.m4a'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(await service.stop(), p.join(root.path, 'Talk.m4a'));
      expect(await service.stop(), isNull);
      expect(service.extraPieces, isEmpty);
    });

    test('no pieces folder: one file', () async {
      await service.start(p.join(root.path, 'One.m4a'));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(log, ['start One.m4a']);
      expect(await service.stop(), p.join(root.path, 'One.m4a'));
      expect(service.extraPieces, isEmpty);
    });

    group('iPhone: off screen, iOS refuses a microphone that was let go', () {
      const next = 'start piece_0002.m4a (microphone as it is)';

      AudioRecorderService iphone(AudioRecorder Function(int number) make) {
        var made = 0;
        return AudioRecorderService(createRecorder: () => make(++made), overlapPieces: true)
          ..pieceTick = const Duration(milliseconds: 10)
          ..pieceLength = const Duration(milliseconds: 100)
          ..piecesDir = p.join(root.path, 'pieces');
      }

      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 400 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      test('the next piece records before the current one is stopped, and leaves the microphone set-up alone', () async {
        service = iphone((_) => _PluginRecorder(log));
        await service.start(p.join(root.path, 'Talk.m4a'));
        await until(() => log.length >= 3);
        expect(log.take(3), ['start Talk.m4a', next, 'stop Talk.m4a']);
        expect(await service.stop(), p.join(root.path, 'Talk.m4a'));
        expect(service.extraPieces.first, piecePath(p.join(root.path, 'pieces'), 2));
      });

      test('a next piece that hears nothing is dropped and the current one goes on; the next try works', () async {
        service = iphone((n) => _PluginRecorder(log, deaf: n == 2));
        var ended = false;
        service.onPieceFailed = () => ended = true;
        await service.start(p.join(root.path, 'Talk.m4a'));
        await until(() => log.contains(next));
        // The first piece still records.
        File(p.join(root.path, 'Talk.m4a')).writeAsBytesSync([1, 2]);
        await until(() => log.contains('stop Talk.m4a'));
        expect(log.take(4), ['start Talk.m4a', next, next, 'stop Talk.m4a']);
        expect(ended, isFalse);
        await service.stop();
        expect(service.extraPieces.first, piecePath(p.join(root.path, 'pieces'), 2));
      });

      test('neither records (a phone call has the microphone): the recording ends with what there is', () async {
        service = iphone((n) => n == 1 ? _PluginRecorder(log, writes: false) : _RefusedRecorder(log));
        var ended = false;
        service.onPieceFailed = () => ended = true;
        await service.start(p.join(root.path, 'Talk.m4a'));
        await until(() => ended);
        expect(ended, isTrue);
        expect(await service.stop(), p.join(root.path, 'Talk.m4a'));
        expect(service.extraPieces, isEmpty);
      });
    });

    test('app.json: a new piece every 5 minutes, on the iPhone too', () {
      expect(AudioRecorderService().pieceLength, isNull, reason: 'null means app.json');
      final t = parseAppTuning(File('assets/config/app.json').readAsStringSync(), problem: fail);
      expect((t.recordingPieceLength, t.recordingPiecesOnIphone), (const Duration(minutes: 5), true));
    });
  });

  group('the controller joins the pieces at Stop', () {
    late AppDatabase db;
    late FakeForegroundTask fgs;
    late void Function() undoTools;

    setUp(() async {
      RecordingHost.send = (_) async {};
      await BackgroundWorkKeeper.resetForTest();
      BackgroundWorkKeeper.backend = const PluginForegroundServiceBackend();
      BackgroundWorkKeeper.stopGrace = Duration.zero;
      fgs = FakeForegroundTask()..install();
      messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), (call) async => p.join(root.path, 'docs'));
      messenger.setMockMethodCallHandler(const MethodChannel('home_widget'), (call) async => true);
      db = memoryDb();
      undoTools = useAudioTools(HostAudioTools());
    });

    tearDown(() async {
      undoTools();
      await db.close();
      fgs.uninstall();
      for (final c in [const MethodChannel('plugins.flutter.io/path_provider'), const MethodChannel('home_widget')]) {
        messenger.setMockMethodCallHandler(c, null);
      }
    });

    test('one m4a under the recording\'s name, as long as the pieces together; pieces and note gone', () async {
      final rec = HeadlessRecordingController(_PiecesAudio(extra: 2), db, WidgetDataService(db));
      expect(await rec.startRecording(title: 'Standup'), isTrue);
      final path = rec.state.recordingPath!;
      final note = (await RecordingJournal.entries()).single;
      expect(note.piecesDir, isNotNull, reason: 'the note knows where the later pieces are');

      final id = await rec.stopRecording();
      final r = (await db.select(db.recordings).get()).single;
      expect(r.id, id);
      expect(r.audioFilePath, path, reason: 'same name and folder as a one-file recording');
      expect(await _seconds(path), closeTo(6.0, 0.1), reason: 'three 2 s pieces, no re-encode');
      expect(r.durationMs, closeTo(6000, 100));
      expect(Directory(note.piecesDir!).existsSync(), isFalse, reason: 'nothing left in the pieces folder');
      expect(Directory(p.dirname(path)).listSync().map((e) => p.basename(e.path)), ['Standup.m4a']);
      expect(await RecordingJournal.entries(), isEmpty);
      rec.dispose();
    }, skip: ffmpegSkip);

    test('a join that fails keeps every piece and the note, and says so', () async {
      undoTools();
      undoTools = useAudioTools(FakeAudioTools()..fails = (_) => true);
      final rec = HeadlessRecordingController(_PiecesAudio(extra: 1), db, WidgetDataService(db));
      await rec.startRecording(title: 'Budget');
      final path = rec.state.recordingPath!;
      await expectLater(rec.stopRecording(), throwsA(isA<RecordingPiecesKeptException>()));
      expect(rec.state.lastEnd?.kind, RecordingEndKind.failed);
      expect(rec.state.lastEnd?.piecesKept, isTrue);
      expect(await db.select(db.recordings).get(), isEmpty);
      final note = (await RecordingJournal.entries()).single;
      expect(note.path, path);
      expect([File(path).existsSync(), ...piecesIn(note.piecesDir).map((f) => File(f).existsSync())], [true, true]);

      // The next start joins them: nothing was lost.
      undoTools();
      undoTools = useAudioTools(HostAudioTools());
      final said = <RecoveredPieces>[];
      expect(await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add), 1);
      final r = (await db.select(db.recordings).get()).single;
      expect((r.title, r.audioFilePath, r.jobStatus), ('Budget (recovered)', path, JobStatus.idle));
      expect(await _seconds(path), closeTo(4.0, 0.1));
      expect((said.single.lostEnd, said.single.joinFailed, said.single.keptMs ~/ 1000), (false, false, 4));
      expect(Directory(note.piecesDir!).existsSync(), isFalse);
      rec.dispose();
    }, skip: ffmpegSkip);

    test('a first piece that wasn\'t finished: the finished ones are joined next to it, under its name', () async {
      final rec = HeadlessRecordingController(_PiecesAudio(extra: 2, firstUnfinished: true), db, WidgetDataService(db));
      await rec.startRecording(title: 'Standup');
      final path = rec.state.recordingPath!;
      final note = (await RecordingJournal.entries()).single;
      final id = await rec.stopRecording();
      final r = (await db.select(db.recordings).get()).single;
      expect((r.id, r.audioFilePath), (id, path));
      expect(await _seconds(path), closeTo(4.0, 0.1), reason: 'pieces 2 and 3');
      expect(Directory(note.piecesDir!).existsSync(), isFalse);
      expect(Directory(p.dirname(path)).listSync().map((e) => p.basename(e.path)), ['Standup.m4a']);
      expect(await RecordingJournal.entries(), isEmpty);
      rec.dispose();
    }, skip: ffmpegSkip);

    test('a second Stop during the join gets the first one\'s result: one join, one row, Discard ignored', () async {
      final tools = HostAudioTools();
      undoTools();
      undoTools = useAudioTools(tools);
      final rec = HeadlessRecordingController(_PiecesAudio(extra: 2), db, WidgetDataService(db));
      await rec.startRecording(title: 'Standup');
      final path = rec.state.recordingPath!;
      final first = rec.stopRecording();
      final second = rec.stopRecording();
      final discard = rec.cancelRecording();
      final ids = await Future.wait([first, second]);
      await discard;
      expect(ids[0], isNotNull);
      expect(ids[1], ids[0]);
      expect(tools.runs.where((a) => a.contains('concat')).length, 1);
      expect((await db.select(db.recordings).get()).single.audioFilePath, path);
      expect(File(path).existsSync(), isTrue);
      expect(await RecordingJournal.entries(), isEmpty);
      rec.dispose();
    }, skip: ffmpegSkip);

    test('no space for the join: every piece kept, and the line says how much to free', () async {
      recordingFreeBytes = () async => 1000;
      final rec = HeadlessRecordingController(_PiecesAudio(extra: 1), db, WidgetDataService(db));
      await rec.startRecording(title: 'Budget');
      final path = rec.state.recordingPath!;
      final needed = File(path).lengthSync() + piecesIn((await RecordingJournal.entries()).single.piecesDir).map((f) => File(f).lengthSync()).reduce((a, b) => a + b);
      Object? error;
      try {
        await rec.stopRecording();
      } catch (e) {
        error = e;
      }
      expect(error, isA<RecordingPiecesKeptException>());
      expect(rec.state.lastEnd?.freeUpBytes, needed - 1000);
      expect('$error', piecesKeptLine(needed - 1000));
      expect(AppText.recordingPiecesNoSpace('120 MB'),
          'The phone is full. Its audio is kept: free up 120 MB, then open holo again.');
      expect(File(path).existsSync(), isTrue);
      expect(await db.select(db.recordings).get(), isEmpty);
      rec.dispose();
    }, skip: ffmpegSkip);

    test('Discard deletes the pieces too', () async {
      final rec = HeadlessRecordingController(_PiecesAudio(extra: 1), db, WidgetDataService(db));
      await rec.startRecording(title: 'Oops');
      final note = (await RecordingJournal.entries()).single;
      await rec.cancelRecording();
      expect(Directory(note.piecesDir!).existsSync(), isFalse);
      expect(File(note.path).existsSync(), isFalse);
      rec.dispose();
    }, skip: ffmpegSkip);
  });

  group('after holo was closed mid-recording', () {
    late AppDatabase db;
    late void Function() undoTools;

    setUp(() {
      db = memoryDb();
      undoTools = useAudioTools(HostAudioTools());
    });

    tearDown(() async {
      undoTools();
      await db.close();
    });

    /// The first piece in the recordings folder, finished pieces 2 and 3,
    /// and piece 4 cut off (no index), with the note the recorder left.
    Future<({String path, String dir})> killed({bool lastReadable = false}) async {
      final path = await HostAudioTools.tone(p.join(root.path, 'rec', 'Meeting.m4a'), 2);
      final dir = p.join(root.path, 'support', 'recording_pieces', '1');
      await HostAudioTools.tone(piecePath(dir, 2), 2, hz: 550);
      await HostAudioTools.tone(piecePath(dir, 3), 2, hz: 660);
      if (lastReadable) {
        await HostAudioTools.tone(piecePath(dir, 4), 1, hz: 770);
      } else {
        await File(piecePath(dir, 4)).writeAsBytes(unfinishedM4a());
      }
      await RecordingJournal.add(InProgressRecording(
          path: path, title: 'Meeting', folder: 'Work', startedAt: DateTime(2026, 12, 14, 9), piecesDir: dir));
      return (path: path, dir: dir);
    }

    test('the finished pieces are joined into the recording; the cut-off one is dropped and said', () async {
      final k = await killed();
      final said = <RecoveredPieces>[];
      expect(await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add), 1);
      final r = (await db.select(db.recordings).get()).single;
      expect((r.title, r.folder, r.audioFilePath, r.jobStatus, r.jobError), ('Meeting (recovered)', 'Work', k.path, JobStatus.idle, null));
      expect(await _seconds(k.path), closeTo(6.0, 0.1));
      expect(r.durationMs, closeTo(6000, 100));
      expect((said.single.id, said.single.lostEnd, said.single.keptMs ~/ 1000), (r.id, true, 6));
      expect(Directory(k.dir).existsSync(), isFalse, reason: 'no pieces left behind');
      expect(Directory(p.dirname(k.path)).listSync().map((e) => p.basename(e.path)), ['Meeting.m4a']);
      expect(await RecordingJournal.entries(), isEmpty);
    }, skip: ffmpegSkip);

    test('iPhone: an update moved the app’s folder since: the pieces are found in the new one', () async {
      String container(String id) => p.join(root.path, 'Data', 'Application', id);
      final before = container('11111111-1111-1111-1111-111111111111');
      final now = container('22222222-2222-2222-2222-222222222222');
      final path = await HostAudioTools.tone(p.join(now, 'Documents', 'holo', 'Meeting.m4a'), 2);
      final dir = p.join(now, 'Library', 'Application Support', 'recording_pieces', '1');
      await HostAudioTools.tone(piecePath(dir, 2), 2, hz: 550);
      final half = p.join(now, 'Documents', 'holo', 'Meeting (1).m4a');
      await File(half).writeAsBytes(unfinishedM4a());
      String old(String f) => f.replaceFirst(now, before);
      await RecordingJournal.add(InProgressRecording(
          path: old(path), title: 'Meeting', folder: 'Work', startedAt: DateTime(2026, 12, 14, 9), piecesDir: old(dir), joining: old(half)));
      final wasMoving = appContainerMoves;
      appContainerMoves = () => true;
      messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), (_) async => p.join(now, 'Documents'));
      addTearDown(() {
        appContainerMoves = wasMoving;
        messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
      });

      expect(await recoverInterruptedRecordings(db, activePath: () => null), 1);
      expect((await db.select(db.recordings).get()).single.audioFilePath, path);
      expect(await _seconds(path), closeTo(4.0, 0.1));
      expect((Directory(dir).existsSync(), File(half).existsSync()), (false, false), reason: 'nothing left behind');
      expect(await RecordingJournal.entries(), isEmpty);
    }, skip: ffmpegSkip);

    test('a last piece that can be read is kept too', () async {
      final k = await killed(lastReadable: true);
      final said = <RecoveredPieces>[];
      await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add);
      expect(await _seconds(k.path), closeTo(7.0, 0.1));
      expect(said.single.lostEnd, isFalse);
    }, skip: ffmpegSkip);

    test('closed again in the middle of that join: the half-written file is thrown away, the join redone', () async {
      final k = await killed();
      final half = p.join(root.path, 'rec', 'Meeting (1).m4a');
      await File(half).writeAsBytes(unfinishedM4a());
      final note = (await RecordingJournal.entries()).single;
      await RecordingJournal.add(InProgressRecording(
          path: note.path, title: note.title, folder: note.folder, startedAt: note.startedAt, piecesDir: note.piecesDir, joining: half));
      expect(await recoverInterruptedRecordings(db, activePath: () => null), 1);
      expect(await _seconds(k.path), closeTo(6.0, 0.1));
      expect(File(half).existsSync(), isFalse);
    }, skip: ffmpegSkip);

    test('closed right after a join finished: that file is the recording, the pieces go', () async {
      final k = await killed();
      final done = await HostAudioTools.tone(p.join(root.path, 'rec', 'Meeting (1).m4a'), 6);
      final note = (await RecordingJournal.entries()).single;
      await RecordingJournal.add(InProgressRecording(
          path: note.path, title: note.title, folder: note.folder, startedAt: note.startedAt, piecesDir: note.piecesDir, joining: done));
      expect(await recoverInterruptedRecordings(db, activePath: () => null), 1);
      final r = (await db.select(db.recordings).get()).single;
      expect(r.audioFilePath, k.path, reason: 'renamed back to the recording\'s name');
      expect(await _seconds(k.path), closeTo(6.0, 0.1));
      expect(Directory(k.dir).existsSync(), isFalse);
    }, skip: ffmpegSkip);

    test('closed after its row was saved but before the note went: no second row', () async {
      final path = await HostAudioTools.tone(p.join(root.path, 'rec', 'Meeting.m4a'), 6);
      await db.insertRecording(RecordingsCompanion.insert(
          id: 'saved', title: 'Meeting (recovered)', audioFilePath: path));
      await RecordingJournal.add(InProgressRecording(
          path: path,
          title: 'Meeting',
          folder: 'Work',
          startedAt: DateTime(2026, 12, 14, 9),
          piecesDir: p.join(root.path, 'support', 'recording_pieces', '1'),
          joining: p.join(root.path, 'rec', 'Meeting (1).m4a')));
      final said = <RecoveredPieces>[];
      expect(await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add), 0);
      expect((await db.select(db.recordings).get()).single.id, 'saved');
      expect(said, isEmpty, reason: 'nothing new to say');
      expect(File(path).existsSync(), isTrue);
      expect(await RecordingJournal.entries(), isEmpty);
    }, skip: ffmpegSkip);

    test('no space at the next start: kept, and it says how much to free', () async {
      final k = await killed();
      recordingFreeBytes = () async => 0;
      final said = <RecoveredPieces>[];
      expect(await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add), 0);
      final needed = [k.path, piecePath(k.dir, 2), piecePath(k.dir, 3)].map((f) => File(f).lengthSync()).reduce((a, b) => a + b);
      expect((said.single.joinFailed, said.single.freeUpBytes), (true, needed));
      expect(piecesIn(k.dir).length, 3);
      expect((await RecordingJournal.entries()).single.path, k.path);
    }, skip: ffmpegSkip);

    test('a join shorter than its pieces together is not trusted: every piece kept', () async {
      final k = await killed();
      undoTools();
      undoTools = useAudioTools(_ShortJoin(k.path));
      final said = <RecoveredPieces>[];
      expect(await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add), 0);
      expect(said.single.joinFailed, isTrue);
      expect(await _seconds(k.path), closeTo(2.0, 0.1));
      expect(piecesIn(k.dir).length, 3);
      expect(File(p.join(root.path, 'rec', 'Meeting (1).m4a')).existsSync(), isFalse);
      expect(await db.select(db.recordings).get(), isEmpty);
    }, skip: ffmpegSkip);

    test('the join output never goes in the pieces folder (that folder is deleted)', () async {
      final k = await killed();
      final pieces = [piecePath(k.dir, 2), piecePath(k.dir, 3)];
      final joined = await joinRecordingPieces(pieces: pieces, piecesDir: k.dir, outputDir: k.dir, title: 'Meeting');
      expect(joined.path, isNull);
      expect(pieces.every((f) => File(f).existsSync()), isTrue);
    }, skip: ffmpegSkip);

    test('a join that fails at the next start: every piece and the note stay, and it says so', () async {
      final k = await killed();
      undoTools();
      final fake = FakeAudioTools()..fails = (_) => true;
      undoTools = useAudioTools(fake);
      final said = <RecoveredPieces>[];
      expect(await recoverInterruptedRecordings(db, activePath: () => null, onPieces: said.add), 0);
      expect(fake.argRuns.single, joinArgs(p.join(k.dir, 'join.txt'), p.join(root.path, 'rec', 'Meeting (1).m4a')));
      expect(said.single.joinFailed, isTrue);
      expect(await db.select(db.recordings).get(), isEmpty);
      expect(File(k.path).existsSync(), isTrue);
      expect(piecesIn(k.dir).length, 3, reason: 'even the cut-off piece is kept');
      expect(File(p.join(root.path, 'rec', 'Meeting (1).m4a')).existsSync(), isFalse);
      expect((await RecordingJournal.entries()).single.path, k.path, reason: 'tried again at the next start');
    }, skip: ffmpegSkip);
  });

  // The no-space line in full under both titles, on a 320 dp phone at text
  // size 100 % and 170 % (the longest sizes formatModelSize gives).
  for (final scale in [1.0, 1.7]) {
    for (final (title, sub) in [
      (AppText.recordingJoinFailedTitle('“Recording Dec 14, 10_42 AM”'), piecesKeptLine(999 * 1024 * 1024)),
      ('Couldn’t save the recording', piecesKeptLine(1234 * 1024 * 1024)),
    ]) {
      testWidgets('the no-space toast at text size ${scale * 100} % shows its whole line: $title', (tester) async {
        await tester.runAsync(loadAppFonts);
        tester.view.physicalSize = const Size(320 * 3, 800 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        final toastsShown = GlassToasts();
        addTearDown(toastsShown.dispose);
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            theme: AppTheme.fromMode(HoloThemeId.pastel),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
              child: ToastHost(controller: toastsShown, child: child!),
            ),
            home: const Scaffold(body: SizedBox.expand()),
          ),
        ));
        final shown = toastsShown.show(title, kind: ToastKind.error, sub: sub);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.renderObject<RenderParagraph>(find.text(title)).didExceedMaxLines, isFalse);
        expect(tester.renderObject<RenderParagraph>(find.text(sub)).didExceedMaxLines, isFalse, reason: 'the line is cut off');
        shown.dismiss();
        await tester.pump(const Duration(seconds: 1));
      });
    }
  }
}
