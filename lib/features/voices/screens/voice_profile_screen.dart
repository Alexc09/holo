// One person's page: `/voice/:profileId` (design v2-voice.js `R.voice`,
// v2-voice.css "Profile page", HANDOFF §6.15 "A person", FOR_CODE_AGENT D1
// notes 11–12).
//
// Name + rename pencil; a card with "24 s of 30 s", the 30 s bar (one segment
// per clip, a gap per 1 s pause), Play as the AI hears it (the clips back to
// back with 1 s pauses: VoiceLeadIn without the trailing gap) and the note;
// CLIPS (Play / Trim / Remove with Undo); Add a clip; Delete this person
// (asks first, Undo). Everything else (add, trim) is the add-a-clip flow.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/widgets/home_trays.dart' show TrayTextField;
import '../../settings/widgets/settings_kit.dart';
import '../../transcription/widgets/recording_player.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../../transcription/widgets/transcript_states.dart' show HoloTextButton;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';
import '../services/voice_lead_in.dart';
import '../services/voice_repository.dart';
import '../voice_limits.dart';
import '../widgets/add_clip_flow.dart';
import '../widgets/voice_bar.dart';
import 'voice_profiles_page.dart' show VoiceEmptyState;

class VoiceProfileScreen extends ConsumerStatefulWidget {
  const VoiceProfileScreen({super.key, required this.profileId});

  final String profileId;

  @override
  ConsumerState<VoiceProfileScreen> createState() => _VoiceProfileScreenState();
}

class _VoiceProfileScreenState extends ConsumerState<VoiceProfileScreen> {
  late final VoicePlayback _play = VoicePlayback(onError: _playFailed);

  /// Shown while the page pops after a delete (the stream already says null).
  VoicePerson? _last;
  bool _leaving = false;

  VoiceProfileRepository get _repo => ref.read(voiceRepositoryProvider);

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  void _playFailed() {
    if (mounted) showHoloToast(context, 'Couldn’t play the clips', kind: ToastKind.error, sub: 'The audio file may be missing');
  }

  // ---- Rename ----

  Future<void> _rename(VoicePerson person, BuildContext origin) async {
    await _play.stop();
    if (!mounted) return;
    final name = await MorphingTray.show<String>(
      context,
      origin: origin.mounted ? origin : null,
      step: TrayStep(
        title: 'Rename',
        builder: (_) => _RenameStep(person: person, repo: _repo),
      ),
    );
    if (name == null || name == person.name || !mounted) return;
    final undo = await _repo.renamePerson(person.id, name);
    if (!mounted) return;
    showHoloToast(
      context,
      '“${person.name}” is now “$name”',
      kind: ToastKind.success,
      sub: 'Transcripts already named keep the old name',
      undo: () => unawaited(undo.undo()),
    );
  }

  // ---- Delete ----

  Future<void> _askDelete(VoicePerson person, {String? message}) async {
    await _play.stop();
    if (!mounted) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${person.name}?',
      message: message ??
          '${person.name}’s ${plural(person.clips.length, 'voice clip')} will be deleted from this phone. '
              'Names already in transcripts stay.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: HoloIcons.trash,
    );
    if (!ok || !mounted) return;
    final toasts = GlassToasts.of(context);
    setState(() {
      _leaving = true;
      _last = person;
    });
    final undo = await _repo.deletePerson(person.id);
    if (!mounted) return;
    settingsBack(context, fallback: HoloRoutes.settingsPage(SettingsPage.voices));
    toasts.show(
      '${person.name} deleted',
      kind: ToastKind.delete,
      sub: 'Voice clips removed from this phone',
      undo: () => unawaited(undo.undo()),
    );
  }

  // ---- Clips ----

  Future<void> _remove(VoicePerson person, ProfileClip clip) async {
    if (person.clips.length == 1) {
      await _askDelete(
        person,
        message: 'This is ${person.name}’s only clip. Removing it deletes ${person.name} from your voice profiles.',
      );
      return;
    }
    await _play.stop();
    final undo = await _repo.removeClips([clip.id]);
    if (!mounted) return;
    showHoloToast(
      context,
      'Clip removed',
      kind: ToastKind.delete,
      sub: '${person.name} · ${voiceUse(person.clips.length - 1, person.totalMs - clip.durationMs)}',
      undo: () => unawaited(undo.undo()),
    );
  }

  Future<void> _trim(ProfileClip clip, BuildContext origin) async {
    await _play.stop();
    if (!mounted) return;
    await showAddClipFlow(context, ref, start: AddClipTrimExisting(clipId: clip.id), origin: origin.mounted ? origin : null);
  }

  Future<void> _addClip(VoicePerson person, BuildContext origin) async {
    await _play.stop();
    if (!mounted) return;
    await showAddClipFlow(context, ref, start: AddClipPickSource(forProfileId: person.id), origin: origin.mounted ? origin : null);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(voicePersonProvider(widget.profileId));
    final person = _leaving ? _last : async.valueOrNull;
    if (person == null) {
      return SettingsScaffold(
        barTitle: 'Voice profiles',
        children: [
          // Still loading: nothing yet (no flash of "deleted").
          if (async.hasValue)
            const VoiceEmptyState(
              title: 'This person was deleted',
              body: 'Their voice clips are gone from this phone.',
            ),
        ],
      );
    }
    _last = person;
    return SettingsScaffold(
      barTitle: 'Voice profiles',
      padded: false,
      children: [
        _Head(person: person, onRename: (origin) => _rename(person, origin)),
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s8),
          child: ListenableBuilder(
            listenable: _play,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _HearCard(
                  person: person,
                  play: _play,
                  onPlayAll: () => _play.isAll(person.id) ? _play.stop() : _play.playAll(person, _repo),
                ),
                const GroupLabel('Clips'),
                ValueListenableBuilder<int?>(
                  valueListenable: _play.playingIndex,
                  builder: (context, playing, _) => SettingsGroup(
                    bottom: HoloSpace.s3,
                    children: [
                      for (var i = 0; i < person.clips.length; i++)
                        _ClipRow(
                          clip: person.clips[i],
                          index: i,
                          playing: playing == i,
                          only: _play.isClip(person.id, i),
                          onPlay: () =>
                              _play.isClip(person.id, i) ? _play.stop() : _play.playClip(person, i, _repo),
                          onTrim: (origin) => _trim(person.clips[i], origin),
                          onRemove: () => _remove(person, person.clips[i]),
                        ),
                    ],
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Builder(
                    builder: (origin) => HoloButton(
                      label: 'Add a clip',
                      icon: HoloIcons.plus,
                      kind: HoloButtonKind.outline,
                      onTap: () => _addClip(person, origin),
                    ),
                  ),
                ),
                if (person.isFull) ...[
                  const SizedBox(height: HoloSpace.s2),
                  const LegalText('Full. A new clip asks which clips to remove.'),
                ],
                const SizedBox(height: HoloSpace.s6),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Transform.translate(
                    // `.vp-del`: pulled s3 to the start so the icon lines up.
                    offset: Offset(Directionality.of(context) == TextDirection.rtl ? HoloSpace.s3 : -HoloSpace.s3, 0),
                    // IntrinsicWidth: HoloTextButton centres its label in all
                    // the width it gets.
                    child: IntrinsicWidth(
                      child: HoloTextButton(
                        label: 'Delete this person',
                        icon: HoloIcons.trash,
                        color: context.holo.danger,
                        onTap: () => _askDelete(person),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// `.vp-head`: 40 dp avatar, the name (28/600, one line), rename pencil.
class _Head extends StatelessWidget {
  const _Head({required this.person, required this.onRename});
  final VoicePerson person;
  final void Function(BuildContext origin) onRename;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(HoloSpace.s5, HoloSpace.s2, HoloSpace.s4, HoloSpace.s4),
      child: Row(
        children: [
          SpeakerAvatar(name: person.name, color: h.speakerColorAt(person.profile.colorIndex), size: 40),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                person.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: h.textStyles.screenTitle.copyWith(letterSpacing: -0.015 * 28, height: 1.3),
              ),
            ),
          ),
          const SizedBox(width: HoloSpace.s3),
          Builder(
            builder: (origin) => HoloIconButton(
              icon: HoloIcons.edit,
              semanticLabel: 'Rename ${person.name}',
              onTap: () => onRename(origin),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.panel.vp-hear`: "24 s of 30 s" · "3 clips" (or the clock while
/// playing), the big bar, Play as the AI hears it / Stop, the note.
class _HearCard extends StatelessWidget {
  const _HearCard({required this.person, required this.play, required this.onPlayAll});
  final VoicePerson person;
  final VoicePlayback play;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    final all = play.isAll(person.id);
    final mine = play.personId == person.id;
    return SettingsPanel(
      bottom: HoloSpace.s5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  person.isFull ? 'Full' : '${voiceSec(person.totalMs)} of ${kVoiceMaxMs ~/ 1000} s',
                  style: t.secondary.copyWith(fontWeight: FontWeight.w600, color: h.text),
                ),
              ),
              const SizedBox(width: HoloSpace.s3),
              ValueListenableBuilder<String?>(
                valueListenable: play.clock,
                builder: (context, clock, _) => Text(
                  mine && clock != null ? clock : plural(person.clips.length, 'clip'),
                  maxLines: 1,
                  softWrap: false,
                  style: HoloType.tabular(t.secondary.copyWith(color: h.textSubtle)),
                ),
              ),
            ],
          ),
          VoiceBar(
            clipMs: [for (final c in person.clips) c.durationMs],
            colorIndex: person.profile.colorIndex,
            big: true,
            playhead: play.playhead,
          ),
          HoloButton(
            label: all ? 'Stop' : 'Play as the AI hears it',
            icon: all ? HoloIcons.stopFill : HoloIcons.play,
            kind: all ? HoloButtonKind.tonal : HoloButtonKind.primary,
            expand: true,
            onTap: person.clips.isEmpty ? null : onPlayAll,
          ),
          const SizedBox(height: HoloSpace.s3),
          const LegalText(
            'All clips back to back, with a 1 s pause between them. The pauses don’t count toward the 30 s. '
            'Several short clips from different recordings work better than one long one.',
          ),
        ],
      ),
    );
  }
}

/// `.row-item.vp-clip`: Play · where it came from + length · Trim · Remove.
class _ClipRow extends StatelessWidget {
  const _ClipRow({
    required this.clip,
    required this.index,
    required this.playing,
    required this.only,
    required this.onPlay,
    required this.onTrim,
    required this.onRemove,
  });

  final ProfileClip clip;
  final int index;

  /// This clip is sounding (on its own or as part of Play as the AI hears it).
  final bool playing;

  /// Playing on its own: its Play is a Stop.
  final bool only;
  final VoidCallback onPlay;
  final void Function(BuildContext origin) onTrim;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final n = index + 1;
    final at = clip.source == VoiceClipSource.recording && clip.sourceStartMs != null
        ? '${DurationFormat.length(Duration(milliseconds: clip.sourceStartMs!))} · '
        : '';
    final icon = switch (clip.source) {
      VoiceClipSource.recording => HoloIcons.waveform,
      VoiceClipSource.live => HoloIcons.mic,
      VoiceClipSource.file => HoloIcons.file,
    };
    return AnimatedContainer(
      duration: context.motionDuration(HoloMotion.xs),
      curve: HoloMotion.out,
      constraints: const BoxConstraints(minHeight: 64),
      color: playing ? Color.alphaBlend(h.accentSoft, h.surface) : h.surface,
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: HoloSpace.s2),
      child: Row(
        children: [
          HoloIconButton(
            icon: only ? HoloIcons.stopFill : HoloIcons.play,
            semanticLabel: only ? 'Stop' : 'Play clip $n',
            color: h.accentText,
            onTap: onPlay,
          ),
          const SizedBox(width: HoloSpace.s2),
          Expanded(
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(voiceClipName(clip), maxLines: 1, overflow: TextOverflow.ellipsis, style: rowLabelStyle(h)),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      HoloIcon(icon, size: 14, color: h.textSubtle),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          '$at${voiceSec(clip.durationMs)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HoloType.tabular(rowHelpStyle(h)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: HoloSpace.s2),
          Builder(
            builder: (origin) => HoloIconButton(
              icon: HoloIcons.sliders,
              semanticLabel: 'Trim clip $n',
              onTap: clip.durationMs <= kVoiceMinClipMs ? null : () => onTrim(origin),
            ),
          ),
          HoloIconButton(icon: HoloIcons.trash, semanticLabel: 'Remove clip $n', onTap: onRemove),
        ],
      ),
    );
  }
}

/// The rename tray's body: the Name field, its error, Cancel / Save.
class _RenameStep extends StatefulWidget {
  const _RenameStep({required this.person, required this.repo});
  final VoicePerson person;
  final VoiceProfileRepository repo;

  @override
  State<_RenameStep> createState() => _RenameStepState();
}

class _RenameStepState extends State<_RenameStep> {
  late String _draft = widget.person.name;
  String? _error;

  void _save() {
    final v = _draft.trim();
    if (v.isEmpty) {
      setState(() => _error = 'Type a name.');
      return;
    }
    if (widget.repo.nameTaken(v, exceptId: widget.person.id)) {
      setState(() => _error = '$v is already saved. Pick another name.');
      return;
    }
    MorphingTray.of(context).close(v);
  }

  @override
  Widget build(BuildContext context) {
    final tray = MorphingTray.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrayTextField(
          label: 'Name',
          initial: widget.person.name,
          selectAll: true,
          error: _error,
          onChanged: (v) {
            _draft = v;
            if (_error != null) setState(() => _error = null);
          },
          onSubmit: (_) => _save(),
        ),
        TrayActions(
          children: [
            HoloButton(label: 'Cancel', kind: HoloButtonKind.tonal, onTap: () => tray.close()),
            HoloButton(label: 'Save', onTap: _save),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Playback

/// Plays one clip, or all of a person's clips as the AI hears them (one WAV
/// from [VoiceLeadIn.build] without the trailing 3 s), and tells the bar,
/// the clock and the clip rows where it is. One at a time; starting another
/// stops the first.
class VoicePlayback extends ChangeNotifier {
  VoicePlayback({this.onError});

  /// The audio couldn't be prepared or played.
  final VoidCallback? onError;

  /// Whose clips are playing (null = nothing).
  String? personId;

  /// The clip playing on its own; null with [personId] set = all of them.
  int? only;

  /// The segment of the big bar and how far it has played.
  final ValueNotifier<VoiceBarPlayhead?> playhead = ValueNotifier(null);

  /// The clip sounding now (tints its row).
  final ValueNotifier<int?> playingIndex = ValueNotifier(null);

  /// "0:12 / 0:26" while playing.
  final ValueNotifier<String?> clock = ValueNotifier(null);

  RecordingPlayer? _player;
  VoiceLeadIn? _leadIn;
  List<({int clip, double start, double end})> _spans = const [];
  double _total = 0;
  bool _sawPlaying = false;
  int _gen = 0;
  bool _disposed = false;

  bool isAll(String id) => personId == id && only == null;
  bool isClip(String id, int i) => personId == id && only == i;

  Future<void> playAll(VoicePerson person, VoiceProfileRepository repo) async {
    if (person.clips.isEmpty) return;
    final gen = await _begin(person.id, null);
    final ms = [for (final c in person.clips) c.durationMs];
    _total = (ms.fold(0, (n, v) => n + v) + (ms.length - 1) * kVoiceGapSameMs) / 1000;
    _tick(Duration.zero);
    try {
      final paths = [for (final c in person.clips) await repo.clipPath(c)];
      final dir = p.join((await getTemporaryDirectory()).path, 'voice_play');
      final leadIn = await VoiceLeadIn.build(
        [LeadInPersonInput(profileId: person.id, name: person.name, clipPaths: paths)],
        workDir: dir,
        trailingGap: false,
      );
      if (gen != _gen || _disposed) {
        await leadIn.dispose();
        return;
      }
      _leadIn = leadIn;
      _spans = [for (final s in leadIn.plan.spans) (clip: s.clipIndex, start: s.start, end: s.end)];
      _total = leadIn.plan.seconds;
      _start(leadIn.wavPath, gen);
    } catch (_) {
      if (gen == _gen) {
        await stop();
        onError?.call();
      }
    }
  }

  Future<void> playClip(VoicePerson person, int index, VoiceProfileRepository repo) async {
    final clip = person.clips[index];
    final gen = await _begin(person.id, index);
    _total = clip.durationMs / 1000;
    _spans = [(clip: index, start: 0, end: _total)];
    _tick(Duration.zero);
    try {
      final path = await repo.clipPath(clip);
      if (gen != _gen || _disposed) return;
      _start(path, gen);
    } catch (_) {
      if (gen == _gen) {
        await stop();
        onError?.call();
      }
    }
  }

  Future<int> _begin(String id, int? clip) async {
    await stop();
    personId = id;
    only = clip;
    _sawPlaying = false;
    playingIndex.value = clip ?? 0;
    notifyListeners();
    return _gen;
  }

  void _start(String path, int gen) {
    final player = RecordingPlayer(filePath: path);
    _player = player;
    player.addListener(() {
      if (gen != _gen) return;
      if (player.playing) {
        _sawPlaying = true;
      } else if (_sawPlaying) {
        unawaited(stop()); // finished (or paused by the system)
      }
    });
    player.position.addListener(() {
      if (gen == _gen) _tick(player.position.value);
    });
    // just_audio's play() completes only when playback pauses: never await it.
    unawaited(player.toggle().catchError((Object _) {
      if (gen == _gen) {
        unawaited(stop());
        onError?.call();
      }
    }));
  }

  void _tick(Duration pos) {
    final t = pos.inMilliseconds / 1000;
    var at = 0;
    for (var i = 0; i < _spans.length; i++) {
      if (_spans[i].start <= t) at = i;
    }
    if (_spans.isNotEmpty) {
      final s = _spans[at];
      final len = s.end - s.start;
      final progress = len <= 0 ? 1.0 : ((t - s.start) / len).clamp(0.0, 1.0);
      playhead.value = VoiceBarPlayhead(s.clip, progress);
      playingIndex.value = s.clip;
    }
    String fmt(double sec) => DurationFormat.length(Duration(milliseconds: (sec * 1000).round()));
    clock.value = '${fmt(t.clamp(0, _total).toDouble())} / ${fmt(_total)}';
  }

  /// Stops and forgets the audio (the lead-in WAV is deleted).
  Future<void> stop() async {
    _gen++;
    final player = _player, leadIn = _leadIn;
    _player = null;
    _leadIn = null;
    _spans = const [];
    final was = personId != null;
    personId = null;
    only = null;
    if (!_disposed) {
      playhead.value = null;
      playingIndex.value = null;
      clock.value = null;
      if (was) notifyListeners();
    }
    if (player != null) {
      try {
        await player.pause();
      } catch (_) {
        // Best effort: the player is disposed next either way.
      }
      player.dispose();
    }
    await leadIn?.dispose();
  }

  @override
  void dispose() {
    unawaited(stop());
    _disposed = true;
    playhead.dispose();
    playingIndex.dispose();
    clock.dispose();
    super.dispose();
  }
}
