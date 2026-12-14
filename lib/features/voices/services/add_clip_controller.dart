// The add-a-clip flow's controller (D1, P1b; split out of add_clip_flow.dart
// in R9): the state behind the tray's steps and the database, voice-store,
// file and audio work. The steps themselves are add_clip_flow.dart's.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../recording/services/headless_recording_controller.dart' show headlessRecordingProvider;
import '../models/voice_models.dart';
import '../voice_limits.dart';
import '../widgets/voice_bar.dart' show voiceClipName, voicePersonUse, voiceSec;
import '../widgets/voice_consent.dart';
import '../widgets/voice_live_take.dart';
import '../widgets/voice_trimmer.dart';
import '../widgets/window_player.dart';
import 'voice_audio.dart';
import 'voice_repository.dart';

/// Where the flow starts.
sealed class AddClipStart {
  const AddClipStart();
}

/// "Add a clip" / "Add a person": pick the source first (a recording, record
/// live, or a file). [forProfileId]: the clip goes to that person (person
/// page); [newPersonOnly]: Save to offers only a new person.
class AddClipPickSource extends AddClipStart {
  const AddClipPickSource({this.forProfileId, this.newPersonOnly = false});
  final String? forProfileId;
  final bool newPersonOnly;
}

/// "Save voice to a profile" on a speaker of a recording. [typedName]: the
/// name typed in the Rename speaker field: the passages title and Save to
/// start from it (that saved person picked, else New person filled in).
class AddClipFromSpeaker extends AddClipStart {
  const AddClipFromSpeaker({required this.recordingId, required this.speakerId, this.typedName});
  final String recordingId;
  final String speakerId;
  final String? typedName;
}

/// "Save as voice clip" from selected transcript lines of one speaker.
class AddClipFromSegments extends AddClipStart {
  const AddClipFromSegments({required this.recordingId, required this.speakerId, required this.segmentIds});
  final String recordingId;
  final String speakerId;
  final List<int> segmentIds;
}

/// Trim an existing clip.
class AddClipTrimExisting extends AddClipStart {
  const AddClipTrimExisting({required this.clipId});
  final String clipId;
}

/// What a finished flow saved. [undo] takes the whole save back.
class AddClipResult {
  const AddClipResult({
    required this.profileId,
    required this.profileName,
    required this.clipId,
    required this.newPerson,
    required this.undo,
    this.sub = '',
  });

  final String profileId;
  final String profileName;
  final String clipId;
  final bool newPerson;
  final Future<void> Function() undo;

  /// The saved toast's second line, as the flow shows it ("3 clips · 22 s
  /// of 30 s · 1 clip removed"); empty when unknown.
  final String sub;
}

// ───────────────────────────────────────────────────────────────── formatting

String _plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';

String _len(int ms) => DurationFormat.length(Duration(milliseconds: ms));

// ───────────────────────────────────────────────────────────────── Make room

/// The Make room maths and words: which of a person's clips stay, what must
/// still go, the status line and the button.
class MakeRoomPlan {
  const MakeRoomPlan({required this.clipMs, required this.newClipMs, required this.drop});

  /// The person's clips (id → length), in list order.
  final Map<String, int> clipMs;
  final int newClipMs;

  /// Clips ticked for removal.
  final Set<String> drop;

  int get keptMs => clipMs.entries.where((e) => !drop.contains(e.key)).fold(0, (n, e) => n + e.value);

  /// Voice still to remove before the new clip fits; 0 when it fits.
  int get overMs => VoiceBudget.mustRemoveMs([keptMs], newClipMs);

  bool get fits => overMs == 0;

  /// "Remove 8.4 s more" (never 0: less than 0.1 s over fits) or "Fits ·
  /// 29.4 s of 30 s" (never past 30 s: a clip that fits can be a few ms over).
  String get status => fits
      ? 'Fits · ${voiceSec((keptMs + newClipMs).clamp(0, kVoiceMaxMs))} of ${kVoiceMaxMs ~/ 1000} s'
      : 'Remove ${voiceSec(overMs)} more';

  String get button => drop.isEmpty ? 'Save' : 'Remove ${_plural(drop.length, 'clip')} and save';
}

// ───────────────────────────────────────────────────────────────── state

/// Where the clip comes from.
enum AddClipSource { recording, live, file, existing }

/// The flow's tray steps; add_clip_flow.dart builds each.
enum AddClipStep { source, pickRecording, speaker, passages, live, trim, saveTo, makeRoom, consent }

/// A recording that has a transcript (for "From a recording").
class AddClipRecording {
  const AddClipRecording({required this.recording, required this.transcript, required this.speakerCount});
  final Recording recording;
  final Transcript transcript;
  final int speakerCount;
}

/// A recording's speaker: name, colour, passages.
class AddClipSpeaker {
  const AddClipSpeaker({required this.id, required this.name, required this.color, required this.passages});
  final String id;
  final String name;
  final Color color;
  final List<TranscriptSegment> passages;
  int get totalMs => passages.fold(0, (n, s) => n + (s.endMs - s.startMs));
}

/// The add-a-clip flow's state and work: who the clip is for, where it comes
/// from (transcript lines, a live take, a file, or an existing clip to trim),
/// the trimmer's audio, Make room and the save with Undo. The tray's steps
/// are built by add_clip_flow.dart ([step]); the audio goes through
/// [VoiceAudio], so through `AudioTools.instance` (tests swap it).
class AddClipController extends ChangeNotifier {
  AddClipController({
    required this.repo,
    required this.db,
    required this.container,
    required this.toasts,
    required this.showSavedToast,
    required this.steps,
  });

  final VoiceProfileRepository repo;
  final AppDatabase db;
  final ProviderContainer container;
  final GlassToasts toasts;
  final bool showSavedToast;

  /// Builds the tray step for each [AddClipStep] (add_clip_flow.dart's).
  final TrayStep Function(AddClipController flow, AddClipStep step) steps;

  /// The tray step for [kind].
  TrayStep step(AddClipStep kind) => steps(this, kind);

  bool _disposed = false;
  MorphingTrayController? tray;

  // Who the clip is for.
  String? forProfileId;
  bool newOnly = false;
  String? target; // 'new' or a profile id

  /// [target] came from a typed name, not a person page: Save to still
  /// shows, with it picked.
  bool _targetSuggested = false;

  /// The name typed before the flow (Rename speaker), for the passages title.
  String? typedName;
  String name = '';
  String? nameError;
  List<VoicePerson> people = const [];

  // Where it comes from.
  AddClipSource? source;
  List<AddClipRecording> recordings = const [];
  AddClipRecording? rec;
  List<TranscriptSegment> segments = const [];
  String? speakerId;
  List<int> picked = [];
  VoiceTakeRecorder? take;

  /// Finished takes: disposed with the flow (a step leaving the tray may
  /// still be listening to one).
  final List<VoiceTakeRecorder> _oldTakes = [];
  String? pickedPath;
  String? pickedName;
  ProfileClip? clip;
  VoicePerson? clipOwner;

  // The audio the trimmer works on.
  String? _preparedKey;
  String? prepared;
  bool _ownsPrepared = false;
  bool _preparedIsClip = false;
  bool preparing = false;
  String? prepError;
  List<double>? peaks;
  TrimWindow window = TrimWindow(sourceMs: 0);
  int _gen = 0;

  // Make room.
  VoicePerson? targetPerson;
  Set<String> drop = {};

  bool busy = false;
  late final _player = WindowPlayer()..playing.addListener(_onPlaying);
  ValueListenable<int?> get playhead => _player.position;
  ValueListenable<bool> get playing => _player.playing;

  /// A passage's ▶ turns back once the player stops (its end, Stop, another
  /// passage, or the next step).
  void _onPlaying() {
    if (!_player.playing.value) playingPassage.value = null;
  }

  void changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _gen++;
    _player.playing.removeListener(_onPlaying);
    _player.dispose();
    playingPassage.dispose();
    take?.dispose();
    take = null;
    for (final t in _oldTakes) {
      t.dispose();
    }
    _dropPrepared();
    unawaited(DocumentPicker.discard(pickedPath));
    super.dispose();
  }

  // ── Start ────────────────────────────────────────────────────────────────

  String get flowTitle {
    final forName = people.where((x) => x.id == forProfileId).firstOrNull?.name;
    if (forName != null) return 'Add a clip for $forName';
    return newOnly ? 'Add a person' : 'Add a voice clip';
  }

  /// Loads what the first step needs; null when there is nothing to show
  /// (a deleted recording or clip).
  Future<AddClipStep?> begin(AddClipStart start) async {
    people = await repo.getPeople();
    switch (start) {
      case AddClipPickSource(:final forProfileId, :final newPersonOnly):
        this.forProfileId = people.any((x) => x.id == forProfileId) ? forProfileId : null;
        newOnly = newPersonOnly && this.forProfileId == null;
        target = this.forProfileId ?? (newOnly ? 'new' : null);
        recordings = await _loadRecordings();
        return AddClipStep.source;
      case AddClipFromSpeaker(:final recordingId, :final speakerId, :final typedName):
        if (!await _loadRecording(recordingId)) return null;
        pickSpeaker(speakerId);
        _startFromName(typedName);
        return AddClipStep.passages;
      case AddClipFromSegments(:final recordingId, :final speakerId, :final segmentIds):
        if (!await _loadRecording(recordingId)) return null;
        this.speakerId = speakerId;
        final ids = segmentIds.toSet();
        picked = [for (final s in passagesOf(speakerId)) if (ids.contains(s.id)) s.id];
        if (picked.isEmpty) {
          pickSpeaker(speakerId);
          return AddClipStep.passages;
        }
        source = AddClipSource.recording;
        prepare();
        return AddClipStep.trim;
      case AddClipTrimExisting(:final clipId):
        for (final person in people) {
          final c = person.clips.where((x) => x.id == clipId).firstOrNull;
          if (c != null) {
            clip = c;
            clipOwner = person;
          }
        }
        if (clip == null) return null;
        source = AddClipSource.existing;
        prepare();
        return AddClipStep.trim;
    }
  }

  Future<List<AddClipRecording>> _loadRecordings() async {
    final rows = await db.getRecordingsWithTranscript();
    final counts = await db.countSegmentsByTranscript();
    final speakers = await db.getSpeakersByTranscript();
    return [
      for (final r in rows)
        if (r.transcript != null && (counts[r.transcript!.id] ?? 0) > 0)
          AddClipRecording(
            recording: r.recording,
            transcript: r.transcript!,
            speakerCount: {for (final (id, _) in speakers[r.transcript!.id] ?? const <(String, String)>[]) id}.length,
          ),
    ];
  }

  Future<bool> _loadRecording(String recordingId) async {
    final r = await db.getRecording(recordingId);
    final t = await db.getTranscriptForRecording(recordingId);
    if (r == null || t == null) return false;
    rec = AddClipRecording(recording: r, transcript: t, speakerCount: 0);
    segments = await db.getSegments(t.id);
    source = AddClipSource.recording;
    return true;
  }

  Future<void> pickRecording(AddClipRecording r) async {
    rec = r;
    segments = await db.getSegments(r.transcript.id);
    speakerId = null;
    picked = [];
  }

  List<TranscriptSegment> passagesOf(String id) =>
      [for (final s in segments) if (s.speakerId == id && s.endMs > s.startMs) s];

  /// Speakers of [segments] in order of first appearance, coloured as the
  /// transcript colours them.
  List<AddClipSpeaker> speakersOf(HoloTheme h) {
    final order = HoloTheme.speakerOrder(segments.map((s) => s.speakerId));
    final labels = <String, String>{};
    for (final s in segments) {
      labels.putIfAbsent(s.speakerId, () => s.speakerLabel);
    }
    return [
      for (final e in order.entries)
        AddClipSpeaker(
          id: e.key,
          name: TranscriptContext.nameFor(e.key, labels[e.key] ?? e.key),
          color: h.speakerColorAt(e.value),
          passages: passagesOf(e.key),
        ),
    ];
  }

  /// A typed name picks the saved person of that name (any case), else
  /// fills in New person.
  void _startFromName(String? typed) {
    final v = typed?.trim() ?? '';
    if (v.isEmpty) return;
    typedName = v;
    final twin = people.where((x) => x.name.trim().toLowerCase() == v.toLowerCase()).firstOrNull;
    target = twin?.id ?? 'new';
    name = twin == null ? v : '';
    _targetSuggested = true;
  }

  /// "Sarah’s passages": the typed name, else the speaker's.
  String get passagesTitle => '${typedName ?? speakerName(speakerId ?? '')}’s passages';

  String speakerName(String id) {
    final s = segments.where((x) => x.speakerId == id).firstOrNull;
    return s == null ? 'Speaker $id' : TranscriptContext.displayName(s);
  }

  /// Opens a speaker's passages with the first one ticked.
  void pickSpeaker(String id) {
    speakerId = id;
    final ps = passagesOf(id);
    picked = ps.isEmpty ? [] : [ps.first.id];
  }

  void togglePassage(int id) {
    final s = picked.toSet();
    s.contains(id) ? s.remove(id) : s.add(id);
    // In transcript order.
    picked = [for (final x in segments) if (s.contains(x.id)) x.id];
    changed();
  }

  int get pickedMs => segments.where((s) => picked.contains(s.id)).fold(0, (n, s) => n + (s.endMs - s.startMs));

  // ── The audio for the trimmer ────────────────────────────────────────────

  String get _sourceKey => switch (source) {
        AddClipSource.recording => 'rec:${rec?.recording.id}:${picked.join(',')}',
        AddClipSource.live => 'live:$prepared',
        AddClipSource.file => 'file:$pickedPath',
        AddClipSource.existing => 'clip:${clip?.id}',
        null => '',
      };

  void _dropPrepared() {
    final path = prepared;
    if (_ownsPrepared && path != null) unawaited(_deleteQuietly(path));
    prepared = null;
    _ownsPrepared = false;
    _preparedKey = null;
  }

  Future<String> _tempPath(String prefix) async {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'voice_clips'));
    await dir.create(recursive: true);
    return p.join(dir.path, '${prefix}_${DateTime.now().microsecondsSinceEpoch}.m4a');
  }

  /// Gets the trimmer's audio ready (cut, converted or measured) unless it
  /// already is for this source; then its waveform.
  void prepare() {
    final key = _sourceKey;
    if (key == _preparedKey && prepared != null && prepError == null) return;
    unawaited(_player.stop());
    final gen = ++_gen;
    if (source != AddClipSource.live) _dropPrepared();
    preparing = true;
    prepError = null;
    peaks = null;
    // What the readout shows while the audio loads.
    switch (source) {
      case AddClipSource.recording:
        window = TrimWindow.initial(pickedMs);
      case AddClipSource.existing:
        window = TrimWindow(sourceMs: clip!.durationMs);
      case AddClipSource.live:
      case AddClipSource.file:
      case null:
        break;
    }
    changed();

    Future<void> run() async {
      String path;
      int ms;
      var owns = true, isClip = true;
      switch (source!) {
        case AddClipSource.recording:
          final ranges = [
            for (final s in segments)
              if (picked.contains(s.id)) (startMs: s.startMs, endMs: s.endMs),
          ];
          final piece = await VoiceAudio.cutRanges(rec!.recording.audioFilePath, ranges, outPath: await _tempPath('cut'));
          path = piece.path;
          ms = piece.durationMs;
        case AddClipSource.file:
          final piece = await VoiceAudio.normalize(pickedPath!, outPath: await _tempPath('import'));
          path = piece.path;
          ms = piece.durationMs;
        case AddClipSource.live:
          path = prepared!;
          ms = await VoiceAudio.durationMs(path) ?? window.sourceMs;
          isClip = false;
        case AddClipSource.existing:
          path = await repo.clipPath(clip!);
          ms = clip!.durationMs; // measured when it was saved
          owns = false;
      }
      if (gen != _gen) {
        if (owns && source != AddClipSource.live) await _deleteQuietly(path);
        return;
      }
      prepared = path;
      _ownsPrepared = owns;
      _preparedIsClip = isClip;
      _preparedKey = _sourceKey;
      window = source == AddClipSource.existing ? TrimWindow(sourceMs: ms) : TrimWindow.initial(ms);
      preparing = false;
      changed();
      List<double> bars;
      try {
        bars = await VoiceAudio.peaks(path, bars: 64);
      } catch (_) {
        bars = List.filled(64, 0);
      }
      if (gen != _gen) return;
      peaks = bars;
      changed();
    }

    run().catchError((Object _) {
      if (gen != _gen) return;
      preparing = false;
      prepError = switch (source) {
        AddClipSource.file => 'holo can’t read this file. Go back and pick another audio file.',
        AddClipSource.recording => 'holo couldn’t read this recording’s audio. Is its file still on this phone?',
        _ => 'holo couldn’t read this audio.',
      };
      changed();
    });
  }

  bool get canGoOn => !preparing && prepError == null && prepared != null && peaks != null && !window.tooShort && !busy;

  void setWindow(TrimWindow w) {
    if (_player.playing.value) unawaited(_player.stop());
    window = w;
    changed();
  }

  Future<void> togglePlay() async {
    if (_player.playing.value) {
      await _player.stop();
    } else if (prepared != null) {
      await _player.play(prepared!, window);
    }
  }

  Future<void> stopPlay() => _player.stop();

  /// The passage playing from the passages list (its ▶), or null. Shares the
  /// trimmer's player, so only one thing plays at a time.
  final ValueNotifier<int?> playingPassage = ValueNotifier(null);

  /// Plays [s] from the recording's own audio, or stops it if it's playing.
  Future<void> togglePassagePlay(TranscriptSegment s) async {
    final again = playingPassage.value == s.id;
    playingPassage.value = null; // also while the audio is still loading
    await _player.stop();
    if (again || rec == null) return;
    playingPassage.value = s.id;
    await _player.play(rec!.recording.audioFilePath, TrimWindow(sourceMs: s.endMs, startMs: s.startMs, endMs: s.endMs));
  }

  String get trimSourceName {
    switch (source) {
      case AddClipSource.existing:
        final c = clip!;
        return c.source == VoiceClipSource.recording && c.sourceStartMs != null
            ? '${voiceClipName(c)} · ${_len(c.sourceStartMs!)}'
            : voiceClipName(c);
      case AddClipSource.recording:
        return '${typedName ?? speakerName(speakerId ?? '')} · ${_plural(picked.length, 'passage')}';
      case AddClipSource.file:
        return pickedName ?? 'Audio file';
      case AddClipSource.live:
      case null:
        return 'Just recorded';
    }
  }

  // ── Live take ────────────────────────────────────────────────────────────

  bool get mainRecordingRunning => container.read(headlessRecordingProvider).isActive;

  void _retire(VoiceTakeRecorder? t) {
    if (t != null) _oldTakes.add(t);
  }

  void startLive(MorphingTrayController tray) {
    _retire(take);
    final t = VoiceTakeRecorder();
    take = t;
    t.onLimit = () => finishLive();
    source = AddClipSource.live;
    this.tray = tray..go(step(AddClipStep.live));
    unawaited(t.start());
  }

  Future<void> cancelLive() async {
    final t = take;
    take = null;
    _retire(t);
    await t?.discard();
    tray?.back();
  }

  Future<void> finishLive() async {
    final t = take;
    if (t == null || !t.isRecording) return;
    t.onLimit = null;
    final got = await t.stop();
    take = null;
    _retire(t);
    if (_disposed) {
      if (got != null) await _deleteQuietly(got.path);
      return;
    }
    if (got == null) {
      tray?.back();
      return;
    }
    _gen++;
    _dropPrepared();
    prepared = got.path;
    _ownsPrepared = true;
    window = TrimWindow.initial(got.durationMs);
    prepare();
    tray?.go(step(AddClipStep.trim), replace: true);
  }

  // ── Import a file ────────────────────────────────────────────────────────

  Future<void> importFile(MorphingTrayController ctl) async {
    final file = await DocumentPicker.pickOne(type: 'audio/*');
    if (file == null || _disposed) {
      if (file != null) await DocumentPicker.discard(file.path);
      return;
    }
    await DocumentPicker.discard(pickedPath);
    pickedPath = file.path;
    pickedName = file.name;
    source = AddClipSource.file;
    prepare();
    tray = ctl..go(step(AddClipStep.trim));
  }

  // ── Save ─────────────────────────────────────────────────────────────────

  bool get isNew => target == 'new' || newOnly;

  /// The trimmer's Next / Save.
  Future<void> trimNext(MorphingTrayController tray) async {
    if (!canGoOn) return;
    this.tray = tray;
    await stopPlay();
    if (source == AddClipSource.existing) {
      await _saveTrim();
    } else if (target != null && target != 'new' && !_targetSuggested) {
      await _afterTarget();
    } else {
      tray.go(step(AddClipStep.saveTo));
    }
  }

  void pickTarget(String id) {
    if (target == id) return;
    HoloHaptics.selection();
    target = id;
    nameError = null;
    changed();
  }

  /// Save to's Save / Next.
  Future<void> saveToNext(MorphingTrayController tray) async {
    if (target == null || busy) return;
    this.tray = tray;
    if (isNew) {
      final v = name.trim();
      if (v.isEmpty) {
        nameError = 'Type their name.';
        changed();
        return;
      }
      final twin = people.where((x) => x.name.trim().toLowerCase() == v.toLowerCase()).firstOrNull;
      if (twin != null || repo.nameTaken(v)) {
        final t = twin?.name ?? v;
        nameError = newOnly ? '$t is already saved. Use another name.' : '$t is already saved. Pick $t below.';
        changed();
        return;
      }
    }
    await _afterTarget();
  }

  /// Make room when the clip won't fit, then the reminder, then save.
  Future<void> _afterTarget() async {
    if (!isNew) {
      final person = await repo.getPerson(target!);
      if (person == null) {
        toasts.show('That person was deleted', kind: ToastKind.error, sub: 'Pick someone else to save to',
            action: ToastAction('OK', () {}));
        return;
      }
      targetPerson = person;
      if (!person.hasRoomFor(window.lengthMs)) {
        drop = {};
        tray?.go(step(AddClipStep.makeRoom));
        return;
      }
    }
    drop = {};
    await consentThenSave();
  }

  MakeRoomPlan get roomPlan => MakeRoomPlan(
        clipMs: {for (final c in targetPerson?.clips ?? const <ProfileClip>[]) c.id: c.durationMs},
        newClipMs: window.lengthMs,
        drop: drop,
      );

  void toggleDrop(String clipId) {
    HoloHaptics.selection();
    drop.contains(clipId) ? drop.remove(clipId) : drop.add(clipId);
    changed();
  }

  Future<void> consentThenSave() async {
    if (!await VoiceConsent.seen()) {
      tray?.go(step(AddClipStep.consent));
    } else {
      await commit();
    }
  }

  /// The final clip file: the prepared audio itself when it already is a
  /// clip and all of it is kept, else the window cut out (and converted).
  Future<AudioPiece> _finalAudio() async {
    final src = prepared!;
    if (_preparedIsClip && window.isWhole) {
      final out = await _tempPath('clip');
      await File(src).copy(out);
      return AudioPiece(path: out, durationMs: await VoiceAudio.durationMs(out) ?? window.lengthMs);
    }
    if (window.isWhole && !_preparedIsClip) {
      return VoiceAudio.normalize(src, outPath: await _tempPath('clip'));
    }
    return VoiceAudio.trim(src, startMs: window.startMs, endMs: window.endMs, outPath: await _tempPath('clip'));
  }

  /// Saves the new clip (and removes the Make room picks), closes the tray
  /// with the result and shows the toast.
  Future<void> commit() async {
    if (busy || _disposed) return;
    busy = true;
    changed();
    String? audioPath;
    String? createdId;
    try {
      final audio = await _finalAudio();
      audioPath = audio.path;
      final created = isNew;
      final String profileId;
      final String profileName;
      if (created) {
        final profile = await repo.createPerson(name.trim());
        profileId = createdId = profile.id;
        profileName = profile.name;
      } else {
        profileId = target!;
        profileName = targetPerson?.name ?? people.firstWhere((x) => x.id == target).name;
      }
      final saved = await repo.addClip(
        profileId,
        audioPath: audio.path,
        durationMs: audio.durationMs,
        source: switch (source) {
          AddClipSource.recording => VoiceClipSource.recording,
          AddClipSource.file => VoiceClipSource.file,
          _ => VoiceClipSource.live,
        },
        recordingId: source == AddClipSource.recording ? rec?.recording.id : null,
        sourceTitle: switch (source) {
          AddClipSource.recording => rec?.recording.title,
          AddClipSource.file => pickedName,
          _ => null,
        },
        sourceStartMs: source == AddClipSource.recording ? _keptStartInRecording() : null,
      );
      audioPath = null; // moved into the store
      createdId = null;
      final removed = drop.length;
      VoiceUndo? dropUndo;
      if (drop.isNotEmpty && !created) {
        try {
          dropUndo = await repo.removeClips(drop.toList());
        } catch (_) {
          // Take the new clip back out, so "wasn't saved" is true and
          // Try again doesn't add a second copy.
          try {
            await repo.removeClips([saved.id]);
          } catch (e) {
            // The first error is the one shown (rethrown below); logged so a clip left behind shows up.
            if (kDebugMode) debugPrint('[AddClip] new clip not taken back out: $e');
          }
          rethrow;
        }
      }
      Future<void> undo() async {
        if (created) {
          await repo.deletePerson(profileId);
        } else {
          await repo.removeClips([saved.id]);
          await dropUndo?.undo();
        }
      }

      // Saved by now: a failed re-read only drops the toast's sub line.
      final after = await repo.getPerson(profileId).catchError((_) => null);
      final result = AddClipResult(
        profileId: profileId,
        profileName: profileName,
        clipId: saved.id,
        newPerson: created,
        undo: undo,
        sub: [
          if (after != null) voicePersonUse(after),
          if (removed > 0) '${_plural(removed, 'clip')} removed',
        ].join(' · '),
      );
      unawaited(HoloHaptics.success());
      tray?.close(result);
      if (showSavedToast) {
        toasts.undo(
          created ? '$profileName saved' : 'Clip saved to $profileName',
          () => unawaited(undo()),
          kind: ToastKind.success,
          sub: result.sub,
        );
      }
    } catch (_) {
      if (audioPath != null) await _deleteQuietly(audioPath);
      if (createdId != null) {
        try {
          await repo.deletePerson(createdId);
        } catch (e) {
          // The toast below says it wasn't saved; logged so a person left behind shows up.
          if (kDebugMode) debugPrint('[AddClip] new person not taken back out: $e');
        }
      }
      busy = false;
      changed();
      toasts.show('The clip wasn’t saved',
          kind: ToastKind.error,
          sub: 'holo couldn’t write the audio',
          action: ToastAction('Try again', () => unawaited(commit())));
    }
  }

  /// Where the kept window starts in the recording. The picked passages are
  /// cut and joined back to back (in transcript order), so [window]'s start
  /// is walked through them; null when nothing is picked.
  int? _keptStartInRecording() {
    var offset = window.startMs;
    int? lastEnd;
    for (final s in segments) {
      if (!picked.contains(s.id) || s.endMs <= s.startMs) continue;
      final len = s.endMs - s.startMs;
      if (offset < len) return s.startMs + offset;
      offset -= len;
      lastEnd = s.endMs;
    }
    return lastEnd;
  }

  /// Trim an existing clip: new audio for the same clip, with Undo.
  Future<void> _saveTrim() async {
    final c = clip!, owner = clipOwner!;
    if (window.isWhole) {
      tray?.close();
      return;
    }
    busy = true;
    changed();
    String? out;
    try {
      final piece = await VoiceAudio.trim(prepared!,
          startMs: window.startMs, endMs: window.endMs, outPath: out = await _tempPath('trim'));
      final undo = await repo.replaceClipAudio(c.id, audioPath: piece.path, durationMs: piece.durationMs);
      out = null;
      final after = await repo.getPerson(owner.id);
      final result = AddClipResult(
        profileId: owner.id,
        profileName: owner.name,
        clipId: c.id,
        newPerson: false,
        undo: undo.undo,
      );
      unawaited(HoloHaptics.success());
      tray?.close(result);
      if (showSavedToast) {
        toasts.undo(
          'Clip trimmed to ${voiceSec(piece.durationMs)}',
          () => unawaited(undo.undo()),
          kind: ToastKind.success,
          sub: '${owner.name}${after == null ? '' : ' · ${voicePersonUse(after)}'}',
        );
      }
    } catch (_) {
      if (out != null) await _deleteQuietly(out);
      busy = false;
      changed();
      toasts.show('The clip wasn’t trimmed',
          kind: ToastKind.error,
          sub: 'holo couldn’t write the audio',
          action: ToastAction('Try again', () => unawaited(_saveTrim())));
    }
  }
}

Future<void> _deleteQuietly(String path) async {
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } on FileSystemException {
    // Best effort: a stray working file only takes space.
  }
}
