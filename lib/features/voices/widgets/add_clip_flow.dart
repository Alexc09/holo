// The add-a-clip flow (D1, P1b): source → trimmer → Save to → Make room →
// first-save reminder → toast. One morphing tray; the flow's state lives in
// [_Flow] (a step is rebuilt fresh on Back, so steps keep no state of their
// own). Design: v2-voice.js vpAddClip … vpCommit, v2-voice.css; HANDOFF
// §6.15; FOR_CODE_AGENT D1 notes 4–10, 29.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../recording/services/headless_recording_controller.dart' show headlessRecordingProvider;
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../../transcription/widgets/transcript_states.dart' show HoloPrimaryButton, HoloTonalButton;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';
import '../services/voice_audio.dart';
import '../services/voice_repository.dart';
import '../voice_limits.dart';
import 'voice_bar.dart' show voiceClipName, voicePersonUse, voiceSec;
import 'voice_consent.dart';
import 'voice_live_take.dart';
import 'voice_trimmer.dart';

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

/// "Save voice to a profile" on a speaker of a recording.
class AddClipFromSpeaker extends AddClipStart {
  const AddClipFromSpeaker({required this.recordingId, required this.speakerId});
  final String recordingId;
  final String speakerId;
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
  });

  final String profileId;
  final String profileName;
  final String clipId;
  final bool newPerson;
  final Future<void> Function() undo;
}

/// Runs the flow in a tray; null when cancelled. [showSavedToast]: the flow
/// shows its own "Clip saved to …" toast with Undo.
Future<AddClipResult?> showAddClipFlow(
  BuildContext context,
  WidgetRef ref, {
  required AddClipStart start,
  BuildContext? origin,
  bool showSavedToast = true,
}) async {
  final flow = _Flow(
    repo: ref.read(voiceRepositoryProvider),
    db: ref.read(databaseProvider),
    container: ProviderScope.containerOf(context, listen: false),
    toasts: GlassToasts.of(context),
    showSavedToast: showSavedToast,
  );
  try {
    final first = await flow.begin(start);
    if (first == null || !context.mounted) return null;
    return await MorphingTray.show<AddClipResult>(context, step: first, origin: origin);
  } finally {
    // A frame later: the tray's step widgets may still listen while its
    // route is torn down.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => flow.dispose())
      ..scheduleFrame();
  }
}

// ───────────────────────────────────────────────────────────────── formatting

String _plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// "1:36 · " for a clip from a recording, else ''.
String _clipAt(ProfileClip c) => c.source == VoiceClipSource.recording && c.sourceStartMs != null
    ? '${DurationFormat.length(Duration(milliseconds: c.sourceStartMs!))} · '
    : '';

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

  /// "Remove 8.4 s more" (rounded up, so it never reads 0 while over) or
  /// "Fits · 29.4 s of 30 s".
  String get status => fits
      ? 'Fits · ${voiceSec(keptMs + newClipMs)} of ${kVoiceMaxMs ~/ 1000} s'
      : 'Remove ${voiceSec((overMs / 100).ceil() * 100)} more';

  String get button => drop.isEmpty ? 'Save' : 'Remove ${_plural(drop.length, 'clip')} and save';
}

// ───────────────────────────────────────────────────────────────── state

enum _Src { recording, live, file, existing }

/// A recording that has a transcript (for "From a recording").
class _Rec {
  const _Rec({required this.recording, required this.transcript, required this.speakerCount});
  final Recording recording;
  final Transcript transcript;
  final int speakerCount;
}

/// A recording's speaker: name, colour, passages.
class _Speaker {
  const _Speaker({required this.id, required this.name, required this.color, required this.passages});
  final String id;
  final String name;
  final Color color;
  final List<TranscriptSegment> passages;
  int get totalMs => passages.fold(0, (n, s) => n + (s.endMs - s.startMs));
}

class _Flow extends ChangeNotifier {
  _Flow({
    required this.repo,
    required this.db,
    required this.container,
    required this.toasts,
    required this.showSavedToast,
  });

  final VoiceProfileRepository repo;
  final AppDatabase db;
  final ProviderContainer container;
  final GlassToasts toasts;
  final bool showSavedToast;

  bool _disposed = false;
  MorphingTrayController? tray;

  // Who the clip is for.
  String? forProfileId;
  bool newOnly = false;
  String? target; // 'new' or a profile id
  String name = '';
  String? nameError;
  List<VoicePerson> people = const [];

  // Where it comes from.
  _Src? source;
  List<_Rec> recordings = const [];
  _Rec? rec;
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
  final _player = _WindowPlayer();
  ValueListenable<int?> get playhead => _player.position;
  ValueListenable<bool> get playing => _player.playing;

  void changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _gen++;
    _player.dispose();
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
  Future<TrayStep?> begin(AddClipStart start) async {
    people = await repo.getPeople();
    switch (start) {
      case AddClipPickSource(:final forProfileId, :final newPersonOnly):
        this.forProfileId = people.any((x) => x.id == forProfileId) ? forProfileId : null;
        newOnly = newPersonOnly && this.forProfileId == null;
        target = this.forProfileId ?? (newOnly ? 'new' : null);
        recordings = await _loadRecordings();
        return _sourceStep(this);
      case AddClipFromSpeaker(:final recordingId, :final speakerId):
        if (!await _loadRecording(recordingId)) return null;
        _pickSpeaker(speakerId);
        return _passagesStep(this);
      case AddClipFromSegments(:final recordingId, :final speakerId, :final segmentIds):
        if (!await _loadRecording(recordingId)) return null;
        this.speakerId = speakerId;
        final ids = segmentIds.toSet();
        picked = [for (final s in _passagesOf(speakerId)) if (ids.contains(s.id)) s.id];
        if (picked.isEmpty) {
          _pickSpeaker(speakerId);
          return _passagesStep(this);
        }
        source = _Src.recording;
        prepare();
        return _trimStep(this);
      case AddClipTrimExisting(:final clipId):
        for (final person in people) {
          final c = person.clips.where((x) => x.id == clipId).firstOrNull;
          if (c != null) {
            clip = c;
            clipOwner = person;
          }
        }
        if (clip == null) return null;
        source = _Src.existing;
        prepare();
        return _trimStep(this);
    }
  }

  Future<List<_Rec>> _loadRecordings() async {
    final rows = await db.getRecordingsWithTranscript();
    final counts = await db.countSegmentsByTranscript();
    final speakers = await db.getSpeakersByTranscript();
    return [
      for (final r in rows)
        if (r.transcript != null && (counts[r.transcript!.id] ?? 0) > 0)
          _Rec(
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
    rec = _Rec(recording: r, transcript: t, speakerCount: 0);
    segments = await db.getSegments(t.id);
    source = _Src.recording;
    return true;
  }

  Future<void> pickRecording(_Rec r) async {
    rec = r;
    segments = await db.getSegments(r.transcript.id);
    speakerId = null;
    picked = [];
  }

  List<TranscriptSegment> _passagesOf(String id) =>
      [for (final s in segments) if (s.speakerId == id && s.endMs > s.startMs) s];

  /// Speakers of [segments] in order of first appearance, coloured as the
  /// transcript colours them.
  List<_Speaker> speakersOf(HoloTheme h) {
    final order = HoloTheme.speakerOrder(segments.map((s) => s.speakerId));
    final labels = <String, String>{};
    for (final s in segments) {
      labels.putIfAbsent(s.speakerId, () => s.speakerLabel);
    }
    return [
      for (final e in order.entries)
        _Speaker(
          id: e.key,
          name: TranscriptContext.nameFor(e.key, labels[e.key] ?? e.key),
          color: h.speakerColorAt(e.value),
          passages: _passagesOf(e.key),
        ),
    ];
  }

  String speakerName(String id) {
    final s = segments.where((x) => x.speakerId == id).firstOrNull;
    return s == null ? 'Speaker $id' : TranscriptContext.displayName(s);
  }

  /// Opens a speaker's passages with the first one ticked.
  void _pickSpeaker(String id) {
    speakerId = id;
    final ps = _passagesOf(id);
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
        _Src.recording => 'rec:${rec?.recording.id}:${picked.join(',')}',
        _Src.live => 'live:$prepared',
        _Src.file => 'file:$pickedPath',
        _Src.existing => 'clip:${clip?.id}',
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
    if (source != _Src.live) _dropPrepared();
    preparing = true;
    prepError = null;
    peaks = null;
    // What the readout shows while the audio loads.
    switch (source) {
      case _Src.recording:
        window = TrimWindow.initial(pickedMs);
      case _Src.existing:
        window = TrimWindow(sourceMs: clip!.durationMs);
      case _Src.live:
      case _Src.file:
      case null:
        break;
    }
    changed();

    Future<void> run() async {
      String path;
      int ms;
      var owns = true, isClip = true;
      switch (source!) {
        case _Src.recording:
          final ranges = [
            for (final s in segments)
              if (picked.contains(s.id)) (startMs: s.startMs, endMs: s.endMs),
          ];
          final piece = await VoiceAudio.cutRanges(rec!.recording.audioFilePath, ranges, outPath: await _tempPath('cut'));
          path = piece.path;
          ms = piece.durationMs;
        case _Src.file:
          final piece = await VoiceAudio.normalize(pickedPath!, outPath: await _tempPath('import'));
          path = piece.path;
          ms = piece.durationMs;
        case _Src.live:
          path = prepared!;
          ms = await VoiceAudio.durationMs(path) ?? window.sourceMs;
          isClip = false;
        case _Src.existing:
          path = await repo.clipPath(clip!);
          ms = clip!.durationMs; // measured when it was saved
          owns = false;
      }
      if (gen != _gen) {
        if (owns && source != _Src.live) await _deleteQuietly(path);
        return;
      }
      prepared = path;
      _ownsPrepared = owns;
      _preparedIsClip = isClip;
      _preparedKey = _sourceKey;
      window = source == _Src.existing ? TrimWindow(sourceMs: ms) : TrimWindow.initial(ms);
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
        _Src.file => 'holo can’t read this file. Go back and pick another audio file.',
        _Src.recording => 'holo couldn’t read this recording’s audio. Is its file still on this phone?',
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

  String get trimSourceName {
    switch (source) {
      case _Src.existing:
        final c = clip!;
        return c.source == VoiceClipSource.recording && c.sourceStartMs != null
            ? '${voiceClipName(c)} · ${_len(c.sourceStartMs!)}'
            : voiceClipName(c);
      case _Src.recording:
        return '${speakerName(speakerId ?? '')} · ${_plural(picked.length, 'passage')}';
      case _Src.file:
        return pickedName ?? 'Audio file';
      case _Src.live:
      case null:
        return 'Just recorded';
    }
  }

  // ── Live take ────────────────────────────────────────────────────────────

  bool get mainRecordingRunning => container.read(headlessRecordingProvider).isActive;

  void _retire(VoiceTakeRecorder? t) {
    if (t != null) _oldTakes.add(t);
  }

  void startLive(BuildContext context) {
    _retire(take);
    final t = VoiceTakeRecorder();
    take = t;
    t.onLimit = () => finishLive();
    source = _Src.live;
    tray = MorphingTray.of(context)..go(_liveStep(this));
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
    tray?.go(_trimStep(this), replace: true);
  }

  // ── Import a file ────────────────────────────────────────────────────────

  Future<void> importFile(BuildContext context) async {
    final ctl = MorphingTray.of(context);
    final file = await DocumentPicker.pickOne(type: 'audio/*');
    if (file == null || _disposed) {
      if (file != null) await DocumentPicker.discard(file.path);
      return;
    }
    await DocumentPicker.discard(pickedPath);
    pickedPath = file.path;
    pickedName = file.name;
    source = _Src.file;
    prepare();
    tray = ctl..go(_trimStep(this));
  }

  // ── Save ─────────────────────────────────────────────────────────────────

  bool get isNew => target == 'new' || newOnly;

  /// The trimmer's Next / Save.
  Future<void> trimNext(BuildContext context) async {
    if (!canGoOn) return;
    tray = MorphingTray.of(context);
    await stopPlay();
    if (source == _Src.existing) {
      await _saveTrim();
    } else if (target != null && target != 'new') {
      await _afterTarget();
    } else {
      tray!.go(_saveToStep(this));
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
  Future<void> saveToNext(BuildContext context) async {
    if (target == null || busy) return;
    tray = MorphingTray.of(context);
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
      if (!VoiceBudget.fits(person.clips.map((c) => c.durationMs), window.lengthMs)) {
        drop = {};
        tray?.go(_makeRoomStep(this));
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
      tray?.go(voiceConsentStep(onAccept: () => unawaited(commit())));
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
      final firstPicked = segments.where((s) => picked.contains(s.id)).firstOrNull;
      final saved = await repo.addClip(
        profileId,
        audioPath: audio.path,
        durationMs: audio.durationMs,
        source: switch (source) {
          _Src.recording => VoiceClipSource.recording,
          _Src.file => VoiceClipSource.file,
          _ => VoiceClipSource.live,
        },
        recordingId: source == _Src.recording ? rec?.recording.id : null,
        sourceTitle: switch (source) {
          _Src.recording => rec?.recording.title,
          _Src.file => pickedName,
          _ => null,
        },
        sourceStartMs: source == _Src.recording && firstPicked != null ? firstPicked.startMs + window.startMs : null,
      );
      audioPath = null; // moved into the store
      createdId = null;
      final removed = drop.length;
      final dropUndo = drop.isEmpty || created ? null : await repo.removeClips(drop.toList());
      Future<void> undo() async {
        if (created) {
          await repo.deletePerson(profileId);
        } else {
          await repo.removeClips([saved.id]);
          await dropUndo?.undo();
        }
      }

      final result = AddClipResult(
        profileId: profileId,
        profileName: profileName,
        clipId: saved.id,
        newPerson: created,
        undo: undo,
      );
      unawaited(HoloHaptics.success());
      final after = await repo.getPerson(profileId);
      tray?.close(result);
      if (showSavedToast) {
        toasts.undo(
          created ? '$profileName saved' : 'Clip saved to $profileName',
          () => unawaited(undo()),
          kind: ToastKind.success,
          sub: [
            if (after != null) voicePersonUse(after),
            if (removed > 0) '${_plural(removed, 'clip')} removed',
          ].join(' · '),
        );
      }
    } catch (_) {
      if (audioPath != null) await _deleteQuietly(audioPath);
      if (createdId != null) {
        try {
          await repo.deletePerson(createdId);
        } catch (_) {}
      }
      busy = false;
      changed();
      toasts.show('The clip wasn’t saved',
          kind: ToastKind.error,
          sub: 'holo couldn’t write the audio',
          action: ToastAction('Try again', () => unawaited(commit())));
    }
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
  } catch (_) {}
}

/// Plays the kept window of the trimmer's audio, with a moving playhead.
class _WindowPlayer {
  AudioPlayer? _player;
  String? _loaded;
  StreamSubscription<Duration>? _pos;
  StreamSubscription<PlayerState>? _state;
  int _offset = 0;
  final ValueNotifier<int?> position = ValueNotifier(null);
  final ValueNotifier<bool> playing = ValueNotifier(false);

  Future<void> play(String path, TrimWindow w) async {
    final pl = _player ??= AudioPlayer();
    try {
      if (_loaded != path) {
        await pl.setFilePath(path);
        _loaded = path;
      }
      await pl.setClip(start: Duration(milliseconds: w.startMs), end: Duration(milliseconds: w.endMs));
      await pl.seek(Duration.zero);
      _offset = w.startMs;
      playing.value = true;
      position.value = w.startMs;
      await _pos?.cancel();
      _pos = pl
          .createPositionStream(minPeriod: const Duration(milliseconds: 16), maxPeriod: const Duration(milliseconds: 33))
          .listen((d) {
        if (playing.value) position.value = _offset + d.inMilliseconds;
      });
      await _state?.cancel();
      _state = pl.playerStateStream.listen((s) {
        if (s.processingState == ProcessingState.completed) unawaited(stop());
      });
      unawaited(pl.play());
    } catch (_) {
      await stop();
    }
  }

  Future<void> stop() async {
    playing.value = false;
    position.value = null;
    await _pos?.cancel();
    _pos = null;
    await _state?.cancel();
    _state = null;
    try {
      await _player?.pause();
    } catch (_) {}
  }

  void dispose() {
    _pos?.cancel();
    _state?.cancel();
    _player?.dispose();
    _player = null;
    position.dispose();
    playing.dispose();
  }
}

// ───────────────────────────────────────────────────────────────── steps

TrayStep _sourceStep(_Flow f) => TrayStep(
      title: f.flowTitle,
      builder: (ctx) => _SourceBody(flow: f),
    );

TrayStep _pickRecordingStep(_Flow f) => TrayStep(
      title: 'Pick a recording',
      builder: (ctx) => _PickRecordingBody(flow: f),
    );

TrayStep _speakerStep(_Flow f) => TrayStep(
      title: 'Whose voice?',
      builder: (ctx) => _SpeakerBody(flow: f),
    );

TrayStep _passagesStep(_Flow f) => TrayStep(
      title: '${f.speakerName(f.speakerId ?? '')}’s passages',
      builder: (ctx) => _PassagesBody(flow: f),
      footer: (ctx) => ListenableBuilder(
        listenable: f,
        builder: (context, _) {
          final tray = MorphingTray.of(context);
          return _Footer(
            left: HoloTonalButton(
              label: tray.canGoBack ? 'Back' : 'Cancel',
              expand: true,
              onTap: () => tray.canGoBack ? tray.back() : tray.close(),
            ),
            right: HoloPrimaryButton(
              label: f.picked.isEmpty ? 'Pick a passage' : 'Next · ${voiceSec(f.pickedMs)}',
              expand: true,
              enabled: f.picked.isNotEmpty,
              onTap: () {
                f.source = _Src.recording;
                f.prepare();
                f.tray = tray..go(_trimStep(f));
              },
            ),
          );
        },
      ),
    );

TrayStep _liveStep(_Flow f) => TrayStep(
      title: 'Record their voice',
      builder: (ctx) => _LiveBody(flow: f),
      footer: (ctx) => ListenableBuilder(
        listenable: f.take ?? f,
        builder: (context, _) {
          final recording = f.take?.isRecording ?? false;
          return _Footer(
            left: HoloTonalButton(label: 'Cancel', expand: true, onTap: () => unawaited(f.cancelLive())),
            right: HoloPrimaryButton(
              label: 'Stop',
              icon: HoloIcons.stopFill,
              expand: true,
              enabled: recording,
              onTap: () => unawaited(f.finishLive()),
            ),
          );
        },
      ),
    );

TrayStep _trimStep(_Flow f) => TrayStep(
      title: f.source == _Src.existing ? 'Trim clip' : 'Keep the best part',
      builder: (ctx) => _TrimBody(flow: f),
      footer: (ctx) => ListenableBuilder(
        listenable: f,
        builder: (context, _) {
          final tray = MorphingTray.of(context);
          return _Footer(
            left: HoloTonalButton(
              label: tray.canGoBack ? 'Back' : 'Cancel',
              expand: true,
              onTap: () {
                unawaited(f.stopPlay());
                tray.canGoBack ? tray.back() : tray.close();
              },
            ),
            right: HoloPrimaryButton(
              label: f.busy ? 'Saving…' : (f.source == _Src.existing ? 'Save' : 'Next'),
              expand: true,
              enabled: f.canGoOn,
              onTap: () => unawaited(f.trimNext(context)),
            ),
          );
        },
      ),
    );

TrayStep _saveToStep(_Flow f) => TrayStep(
      title: f.newOnly ? 'Who is this?' : 'Save to',
      builder: (ctx) => _SaveToBody(flow: f),
      footer: (ctx) => ListenableBuilder(
        listenable: f,
        builder: (context, _) {
          final tray = MorphingTray.of(context);
          final t = f.target;
          final existing = t != null && t != 'new' ? f.people.where((x) => x.id == t).firstOrNull : null;
          final needsRoom = existing != null && existing.leftMs < f.window.lengthMs;
          return _Footer(
            left: HoloTonalButton(label: 'Back', expand: true, onTap: tray.back),
            right: HoloPrimaryButton(
              label: f.busy ? 'Saving…' : (needsRoom ? 'Next' : 'Save'),
              expand: true,
              enabled: t != null && !f.busy,
              onTap: () => unawaited(f.saveToNext(context)),
            ),
          );
        },
      ),
    );

TrayStep _makeRoomStep(_Flow f) => TrayStep(
      title: 'Make room',
      builder: (ctx) => _MakeRoomBody(flow: f),
      footer: (ctx) => ListenableBuilder(
        listenable: f,
        builder: (context, _) {
          final tray = MorphingTray.of(context);
          final plan = f.roomPlan;
          return _Footer(
            left: HoloTonalButton(label: 'Back', expand: true, onTap: tray.back),
            right: HoloPrimaryButton(
              label: f.busy ? 'Saving…' : plan.button,
              expand: true,
              enabled: plan.fits && !f.busy,
              onTap: () {
                f.tray = tray;
                unawaited(f.consentThenSave());
              },
            ),
          );
        },
      ),
    );

// ───────────────────────────────────────────────────────────────── bodies

class _SourceBody extends ConsumerWidget {
  const _SourceBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = flow;
    final busy = ref.watch(headlessRecordingProvider.select((s) => s.isActive));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Sub('Where is their voice?'),
        _OptList(children: [
          if (f.recordings.isNotEmpty)
            _Opt(
              icon: HoloIcons.waveform,
              label: 'From a recording',
              help: 'Pick what they said in a transcript',
              chevron: true,
              onTap: () {
                f.source = _Src.recording;
                f.tray = MorphingTray.of(context)..go(_pickRecordingStep(f));
              },
            ),
          _Opt(
            icon: HoloIcons.mic,
            label: 'Record now',
            help: busy ? 'Stop the recording you’re making first' : 'They talk for 10–20 s, right here',
            chevron: true,
            onTap: busy ? null : () => f.startLive(context),
          ),
          _Opt(
            icon: HoloIcons.fileUp,
            label: 'Import a file',
            help: 'An audio file on this phone',
            chevron: true,
            onTap: () => unawaited(f.importFile(context)),
          ),
        ]),
      ],
    );
  }
}

class _PickRecordingBody extends StatelessWidget {
  const _PickRecordingBody({required this.flow});
  final _Flow flow;

  static String _day(DateTime d) {
    final now = DateTime.now();
    return (d.year == now.year ? DateFormat.MMMd() : DateFormat.yMMMd()).format(d);
  }

  @override
  Widget build(BuildContext context) {
    final f = flow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Sub('Only recordings with a transcript.'),
        _OptList(children: [
          for (final r in f.recordings)
            _Opt(
              icon: HoloIcons.waveform,
              label: r.recording.title.trim().isEmpty ? 'Untitled' : r.recording.title,
              help: '${_day(r.recording.createdAt)} · ${_plural(r.speakerCount, 'speaker')}',
              chevron: true,
              onTap: () async {
                final tray = MorphingTray.of(context);
                await f.pickRecording(r);
                f.tray = tray..go(_speakerStep(f));
              },
            ),
        ]),
      ],
    );
  }
}

class _SpeakerBody extends StatelessWidget {
  const _SpeakerBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final speakers = f.speakersOf(context.holo);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Sub(f.rec?.recording.title ?? ''),
        _OptList(children: [
          for (final s in speakers)
            _Opt(
              leading: SpeakerAvatar(name: s.name, color: s.color, size: 36),
              label: s.name,
              help: s.passages.isEmpty
                  ? 'Doesn’t speak in this transcript'
                  : '${_plural(s.passages.length, 'passage')} · ${_len(s.totalMs)}',
              chevron: true,
              onTap: s.passages.isEmpty
                  ? null
                  : () {
                      f._pickSpeaker(s.id);
                      f.tray = MorphingTray.of(context)..go(_passagesStep(f));
                    },
            ),
        ]),
      ],
    );
  }
}

class _PassagesBody extends StatelessWidget {
  const _PassagesBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Sub('Pick one or more. You’ll keep the best part next.'),
          _OptList(children: [
            for (final s in f._passagesOf(f.speakerId ?? ''))
              _Opt(
                checkbox: true,
                on: f.picked.contains(s.id),
                alignTop: true,
                label: '“${s.segmentText.trim()}”',
                labelStyle: h.textStyles.secondary.copyWith(color: h.text),
                labelLines: 2,
                help: '${_len(s.startMs)} · ${voiceSec(s.endMs - s.startMs)}',
                onTap: () {
                  HoloHaptics.selection();
                  f.togglePassage(s.id);
                },
              ),
          ]),
        ],
      ),
    );
  }
}

class _LiveBody extends StatelessWidget {
  const _LiveBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context) {
    final take = flow.take;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Sub('Ask them to talk naturally for 10–20 s.'),
        if (take != null) VoiceLiveTake(recorder: take) else const SizedBox(height: 200),
      ],
    );
  }
}

class _TrimBody extends StatelessWidget {
  const _TrimBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final ready = f.peaks != null && f.prepError == null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sub(f.preparing
                ? '${f.trimSourceName}. Getting the audio ready…'
                : '${f.trimSourceName} · ${_len(f.window.sourceMs)}. Drag the handles to keep the clearest part.'),
            if (f.prepError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: HoloSpace.s4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    f.prepError!,
                    textAlign: TextAlign.center,
                    style: h.textStyles.secondary.copyWith(color: h.danger, fontWeight: FontWeight.w500),
                  ),
                ),
              )
            else ...[
              VoiceTrimmer(
                window: f.window,
                peaks: ready ? f.peaks : null,
                onChanged: f.setWindow,
                playheadMs: f.playhead,
              ),
              const SizedBox(height: HoloSpace.s3),
              Center(
                child: ValueListenableBuilder<bool>(
                  valueListenable: f.playing,
                  builder: (context, playing, _) => HoloTonalButton(
                    label: playing ? 'Stop' : 'Play selection',
                    icon: playing ? HoloIcons.stopFill : HoloIcons.play,
                    onTap: ready ? () => unawaited(f.togglePlay()) : null,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _SaveToBody extends StatelessWidget {
  const _SaveToBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    final len = f.window.lengthMs;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final field = _NameField(flow: f, autofocus: f.newOnly);
        if (f.newOnly) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_Sub('This ${voiceSec(len)} clip starts their voice profile.'), field],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sub('Whose voice is this ${voiceSec(len)} clip?'),
            _OptList(radioGroup: true, children: [
              _Opt(
                icon: HoloIcons.plus,
                label: 'New person',
                radio: true,
                on: f.isNew,
                onTap: () => f.pickTarget('new'),
              ),
              if (f.isNew)
                Padding(
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s1, HoloSpace.s3, HoloSpace.s3),
                  child: _NameField(flow: f, autofocus: true),
                ),
              for (final person in f.people)
                _Opt(
                  leading: SpeakerAvatar(name: person.name, color: h.speakerColorAt(person.profile.colorIndex), size: 36),
                  label: person.name,
                  help: person.leftMs >= len
                      ? '${voiceSec(person.leftMs)} left'
                      : person.leftMs > 0
                          ? '${voiceSec(person.leftMs)} left · you’ll remove a clip'
                          : 'Full · you’ll remove a clip',
                  radio: true,
                  on: f.target == person.id,
                  onTap: () => f.pickTarget(person.id),
                ),
            ]),
          ],
        );
      },
    );
  }
}

class _MakeRoomBody extends StatelessWidget {
  const _MakeRoomBody({required this.flow});
  final _Flow flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    final person = f.targetPerson!;
    final len = f.window.lengthMs;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final plan = f.roomPlan;
        final status = plan.fits ? h.success : h.danger;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sub('${person.leftMs > 0 ? '${person.name} has ${voiceSec(person.leftMs)} left' : '${person.name} is full'}. '
                'This clip is ${voiceSec(len)}, so pick clips to remove.'),
            _OptList(children: [
              for (final c in person.clips)
                _Opt(
                  checkbox: true,
                  on: f.drop.contains(c.id),
                  strike: f.drop.contains(c.id),
                  label: voiceClipName(c),
                  help: '${_clipAt(c)}${f.drop.contains(c.id) ? 'Will be removed' : 'Keep'}',
                  trail: voiceSec(c.durationMs),
                  onTap: () => f.toggleDrop(c.id),
                ),
            ]),
            const SizedBox(height: HoloSpace.s3),
            // `.vp-room-count`: surface box, 14/600 centred, red / green.
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
                decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
                child: Text(
                  plan.status,
                  textAlign: TextAlign.center,
                  style: HoloType.tabular(h.textStyles.secondary).copyWith(color: status, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "Their name": owns its controller (tray text-field trap). The error sits
/// under it in red; typing clears it.
class _NameField extends StatefulWidget {
  const _NameField({required this.flow, required this.autofocus});
  final _Flow flow;
  final bool autofocus;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final TextEditingController _c = TextEditingController(text: widget.flow.name);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final err = widget.flow.nameError;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Their name', style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500)),
        const SizedBox(height: 6),
        TextField(
          controller: _c,
          autofocus: widget.autofocus,
          style: h.textStyles.body,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: 'e.g. Sarah',
            error: err == null ? null : const SizedBox.shrink(),
          ),
          onChanged: (v) {
            widget.flow.name = v;
            if (widget.flow.nameError != null) {
              widget.flow.nameError = null;
              widget.flow.changed();
            }
          },
          onSubmitted: (_) => unawaited(widget.flow.saveToNext(context)),
        ),
        if (err != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(err, style: h.textStyles.caption.copyWith(color: h.danger, fontWeight: FontWeight.w500)),
          ),
        ],
      ],
    );
  }
}

// ───────────────────────────────────────────────────────────────── pieces

/// `.sheet-sub.tray-sub`: 14 text-2, 12 below.
class _Sub extends StatelessWidget {
  const _Sub(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: HoloSpace.s3),
        child: Text(text, style: context.holo.textStyles.secondary),
      );
}

/// `.opt-list`: rows 2 dp apart, reaching 12 dp past the body padding.
class _OptList extends StatelessWidget {
  const _OptList({required this.children, this.radioGroup = false});
  final List<Widget> children;
  final bool radioGroup;

  @override
  Widget build(BuildContext context) {
    final list = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 2), children[i]],
      ],
    );
    return _Bleed(child: radioGroup ? Semantics(container: true, child: list) : list);
  }
}

/// Lays its child out [HoloSpace.s3] wider on each side than itself and
/// paints it centred (CSS `margin: 0 -12px`).
class _Bleed extends SingleChildRenderObjectWidget {
  const _Bleed({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBleed();
}

class _RenderBleed extends RenderShiftedBox {
  _RenderBleed() : super(null);

  static const _b = HoloSpace.s3;

  @override
  void performLayout() {
    final c = child;
    if (c == null || !constraints.hasBoundedWidth) {
      size = constraints.smallest;
      c?.layout(constraints, parentUsesSize: true);
      if (c != null) size = constraints.constrain(c.size);
      return;
    }
    final w = constraints.maxWidth + 2 * _b;
    c.layout(constraints.copyWith(minWidth: w, maxWidth: w), parentUsesSize: true);
    (c.parentData! as BoxParentData).offset = const Offset(-_b, 0);
    size = constraints.constrain(Size(constraints.maxWidth, c.size.height));
  }
}

/// `.opt`: 52 dp min, 22 dp icon (text-2), 16/500 label, 12 text-3 help,
/// optional trail / chevron / ✓; accent-soft when on. Checkbox rows lead
/// with a box (accent-ink); radio rows end with a ✓.
class _Opt extends StatelessWidget {
  const _Opt({
    required this.label,
    this.icon,
    this.leading,
    this.help,
    this.trail,
    this.onTap,
    this.chevron = false,
    this.checkbox = false,
    this.radio = false,
    this.on = false,
    this.strike = false,
    this.alignTop = false,
    this.labelStyle,
    this.labelLines = 1,
  });

  final String label;
  final HoloIcons? icon;
  final Widget? leading;
  final String? help;
  final String? trail;
  final VoidCallback? onTap;
  final bool chevron;
  final bool checkbox;
  final bool radio;
  final bool on;
  final bool strike;
  final bool alignTop;
  final TextStyle? labelStyle;
  final int labelLines;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final enabled = onTap != null;
    final lead = checkbox
        ? HoloIcon(on ? HoloIcons.checkboxOn : HoloIcons.checkbox, size: 22, color: h.accentInk)
        : leading ?? (icon == null ? null : HoloIcon(icon!, size: 22, color: h.textMuted));
    final baseLabel = labelStyle ?? h.textStyles.body.copyWith(fontWeight: FontWeight.w500, color: h.text);
    final row = Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
      decoration: BoxDecoration(
        color: on ? h.accentSoft : null,
        borderRadius: BorderRadius.circular(HoloRadius.control),
      ),
      child: Row(
        crossAxisAlignment: alignTop ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          if (lead != null) ...[
            Padding(padding: EdgeInsets.only(top: alignTop ? 2 : 0), child: ExcludeSemantics(child: lead)),
            const SizedBox(width: HoloSpace.s3),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: labelLines,
                  overflow: TextOverflow.ellipsis,
                  style: strike
                      ? baseLabel.copyWith(decoration: TextDecoration.lineThrough, color: h.textSubtle)
                      : baseLabel,
                ),
                if (help != null)
                  Text(help!, style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400))),
              ],
            ),
          ),
          if (trail != null) ...[
            const SizedBox(width: HoloSpace.s3),
            Text(trail!, style: HoloType.tabular(h.textStyles.secondary.copyWith(color: h.textSubtle))),
          ],
          if (radio && on) ...[
            const SizedBox(width: HoloSpace.s3),
            HoloIcon(HoloIcons.check, size: 20, color: h.accentText),
          ],
          if (chevron) ...[
            const SizedBox(width: HoloSpace.s2),
            ExcludeSemantics(child: HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle)),
          ],
        ],
      ),
    );
    final semantic = [label, ?help, ?trail].join(', ');
    Widget out = HoloPressable(
      onTap: onTap,
      semanticLabel: semantic,
      selected: radio ? on : null,
      focusRadius: HoloRadius.control,
      child: row,
    );
    if (checkbox || radio) {
      out = MergeSemantics(
        child: Semantics(checked: on, inMutuallyExclusiveGroup: radio, child: out),
      );
    }
    return Opacity(opacity: enabled ? 1 : .45, child: out);
  }
}

/// `.tray-actions`: two equal halves, gap s2; the primary keeps its label on
/// one line when it needs more than half.
class _Footer extends StatelessWidget {
  const _Footer({required this.left, required this.right});
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final half = (c.maxWidth - HoloSpace.s2) / 2;
        return Row(
          children: [
            Expanded(child: left),
            const SizedBox(width: HoloSpace.s2),
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: half, maxWidth: math.max(half, c.maxWidth - HoloSpace.s2 - 104)),
              child: IntrinsicWidth(child: right),
            ),
          ],
        );
      });
}
