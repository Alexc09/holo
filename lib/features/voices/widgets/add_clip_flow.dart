// The add-a-clip flow (D1, P1b): source → trimmer → Save to → Make room →
// first-save reminder → toast. One morphing tray; the flow's state lives in
// [AddClipController] (services/add_clip_controller.dart; a step is rebuilt
// fresh on Back, so steps keep no state of their own). The step bodies are
// the part add_clip_bodies.dart; the trimmer's playback is window_player.dart.
// Design: v2-voice.js vpAddClip … vpCommit, v2-voice.css; HANDOFF §6.15;
// FOR_CODE_AGENT D1 notes 4–10, 29.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/duration_formatter.dart';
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
import '../services/add_clip_controller.dart';
import 'voice_bar.dart' show voiceClipName, voiceSec;
import 'voice_consent.dart';
import 'voice_live_take.dart';
import 'voice_trimmer.dart';

export '../services/add_clip_controller.dart'
    show AddClipStart, AddClipPickSource, AddClipFromSpeaker, AddClipFromSegments, AddClipTrimExisting, AddClipResult, MakeRoomPlan;

part 'add_clip_bodies.dart';

/// Runs the flow in a tray; null when cancelled. [showSavedToast]: the flow
/// shows its own "Clip saved to …" toast with Undo.
Future<AddClipResult?> showAddClipFlow(
  BuildContext context,
  WidgetRef ref, {
  required AddClipStart start,
  BuildContext? origin,
  bool showSavedToast = true,
}) async {
  final flow = AddClipController(
    repo: ref.read(voiceRepositoryProvider),
    db: ref.read(databaseProvider),
    container: ProviderScope.containerOf(context, listen: false),
    toasts: GlassToasts.of(context),
    showSavedToast: showSavedToast,
    steps: _step,
  );
  try {
    final first = await flow.begin(start);
    if (first == null || !context.mounted) return null;
    return await MorphingTray.show<AddClipResult>(context, step: flow.step(first), origin: origin);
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

// ───────────────────────────────────────────────────────────────── steps

TrayStep _step(AddClipController f, AddClipStep step) => switch (step) {
      AddClipStep.source => _sourceStep(f),
      AddClipStep.pickRecording => _pickRecordingStep(f),
      AddClipStep.speaker => _speakerStep(f),
      AddClipStep.passages => _passagesStep(f),
      AddClipStep.live => _liveStep(f),
      AddClipStep.trim => _trimStep(f),
      AddClipStep.saveTo => _saveToStep(f),
      AddClipStep.makeRoom => _makeRoomStep(f),
      AddClipStep.consent => voiceConsentStep(onAccept: () => unawaited(f.commit())),
    };

TrayStep _sourceStep(AddClipController f) => TrayStep(
      title: f.flowTitle,
      builder: (ctx) => _SourceBody(flow: f),
    );

TrayStep _pickRecordingStep(AddClipController f) => TrayStep(
      title: 'Pick a recording',
      builder: (ctx) => _PickRecordingBody(flow: f),
    );

TrayStep _speakerStep(AddClipController f) => TrayStep(
      title: 'Whose voice?',
      builder: (ctx) => _SpeakerBody(flow: f),
    );

TrayStep _passagesStep(AddClipController f) => TrayStep(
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
              onTap: () {
                unawaited(f.stopPlay());
                tray.canGoBack ? tray.back() : tray.close();
              },
            ),
            right: HoloPrimaryButton(
              label: f.picked.isEmpty ? 'Pick a passage' : 'Next · ${voiceSec(f.pickedMs)}',
              expand: true,
              enabled: f.picked.isNotEmpty,
              onTap: () {
                f.source = AddClipSource.recording;
                f.prepare();
                f.tray = tray..go(_trimStep(f));
              },
            ),
          );
        },
      ),
    );

TrayStep _liveStep(AddClipController f) => TrayStep(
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

TrayStep _trimStep(AddClipController f) => TrayStep(
      title: f.source == AddClipSource.existing ? 'Trim clip' : 'Keep the best part',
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
              label: f.busy ? 'Saving…' : (f.source == AddClipSource.existing ? 'Save' : 'Next'),
              expand: true,
              enabled: f.canGoOn,
              onTap: () => unawaited(f.trimNext(MorphingTray.of(context))),
            ),
          );
        },
      ),
    );

TrayStep _saveToStep(AddClipController f) => TrayStep(
      title: f.newOnly ? 'Who is this?' : 'Save to',
      builder: (ctx) => _SaveToBody(flow: f),
      footer: (ctx) => ListenableBuilder(
        listenable: f,
        builder: (context, _) {
          final tray = MorphingTray.of(context);
          final t = f.target;
          final existing = t != null && t != 'new' ? f.people.where((x) => x.id == t).firstOrNull : null;
          final needsRoom = existing != null && !existing.hasRoomFor(f.window.lengthMs);
          return _Footer(
            left: HoloTonalButton(label: 'Back', expand: true, onTap: tray.back),
            right: HoloPrimaryButton(
              label: f.busy ? 'Saving…' : (needsRoom ? 'Next' : 'Save'),
              expand: true,
              enabled: t != null && !f.busy,
              onTap: () => unawaited(f.saveToNext(MorphingTray.of(context))),
            ),
          );
        },
      ),
    );

TrayStep _makeRoomStep(AddClipController f) => TrayStep(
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
