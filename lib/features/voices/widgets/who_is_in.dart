// "Who's in this recording?" before a transcription (Transcribe, Transcribe
// again, Retry), and "Who was speaking?" after the recorder stops with
// Auto-transcribe on. Design: v2-voice.js vpPeopleStep / vpCostLine,
// v2-voice.css .vp-who*, v2-home.js dvAskWho, HANDOFF §6.15, FOR_CODE_AGENT D1
// notes 13–17 and 30.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/deepgram_client.dart';
import '../../../core/api/gemini_client.dart';
import '../../../core/api/meta_client.dart';
import '../../../core/api/openai_client.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../settings/providers/settings_provider.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../../transcription/services/gemini_voice_names_client.dart';
import '../../transcription/services/voice_lead_in_client.dart' show VoiceReferencesClient;
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../../transcription/widgets/transcript_states.dart'
    show HoloLogoLeading, HoloPrimaryButton, HoloTonalButton, HoloTextButton;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';
import '../voice_limits.dart';

/// Whether a stop should ask "Who was speaking?" instead of transcribing at
/// once: Auto-transcribe on, data use agreed, the Ask who was speaking switch
/// on, at least one voice profile saved, and a screen to ask on ([canAsk]:
/// the recorder's Stop; the widget and the notification can't).
bool shouldAskWhoWasSpeaking({
  required bool autoTranscribe,
  required bool consent,
  required bool askPref,
  required int people,
  required bool canAsk,
}) =>
    autoTranscribe && consent && askPref && people > 0 && canAsk;

/// The speech model a transcription would use now (the manager's rule: a
/// stale id falls back to the default) and its provider.
({String model, ApiProvider provider}) currentSpeechModel(SettingsState s) {
  final model = AppConstants.transcriptionModels.any((m) => m.id == s.defaultTranscriptionModel)
      ? s.defaultTranscriptionModel
      : AppConstants.defaultTranscriptionModel;
  return (model: model, provider: ApiProvider.fromId(ApiPricing.getProvider(model)) ?? ApiProvider.openai);
}

/// The longest piece of a recording one request to [p] takes (the client's
/// own `maxChunkSeconds`).
int speechChunkSecondsFor(ApiProvider p) => switch (p) {
      ApiProvider.meta => MetaClient(apiKey: '').maxChunkSeconds,
      ApiProvider.deepgram => DeepgramClient(apiKey: '').maxChunkSeconds,
      ApiProvider.gemini => GeminiClient(apiKey: '').maxChunkSeconds,
      _ => OpenAIClient(apiKey: '').maxChunkSeconds,
    };

/// What picking people does with [provider]'s speech model, the start of
/// the cost line.
String whoIsInCostSentence(ApiProvider provider) => switch (voiceStrategyFor(provider)) {
      VoiceStrategy.namesFromGeneralModel => 'Asks Gemini Flash who’s speaking in each piece',
      VoiceStrategy.nativeReferences => 'Sends one short clip per person with each piece',
      VoiceStrategy.leadIn => 'Adds up to 30 s of audio per person (plus short gaps) to each piece',
    };

/// The cost line under the chips: "[whoIsInCostSentence] · about $0.02
/// more" for [picked] on a recording of [recordingSec] through [model]: for
/// Gemini the general-model requests that name voices
/// ([GeminiVoiceNamesClient.estimateCostUsd]), for OpenAI one reference clip
/// per person and piece, else the lead-in audio. Nobody picked (or the
/// voices don't fit a piece) → just the sentence; a model without a price →
/// "· cost unknown".
String whoIsInCostLine({
  required List<VoicePerson> picked,
  required int recordingSec,
  required String model,
  required ApiProvider provider,
}) {
  final base = whoIsInCostSentence(provider);
  if (picked.isEmpty) return '$base.';
  if (ApiPricing.transcriptionPricing[model] == null) return '$base · cost unknown';
  final chunk = speechChunkSecondsFor(provider);
  final double extra;
  switch (voiceStrategyFor(provider)) {
    case VoiceStrategy.namesFromGeneralModel:
      // Gemini: a second request per piece (the piece + the clips) to the
      // general model that names the voices.
      if (recordingSec <= 0) return '$base.';
      final cost = GeminiVoiceNamesClient.estimateCostUsd(
        recordingSec: recordingSec,
        clipSeconds: picked.fold(0, (n, p) => n + p.totalMs) / 1000,
        chunkSeconds: chunk,
      );
      if (cost == null) return '$base · cost unknown';
      return '$base · about ${ApiPricing.formatCost(cost)} more';
    case VoiceStrategy.nativeReferences:
      // OpenAI: each person's clearest clip, cut to the reference limit,
      // with every piece.
      final refMs = picked.fold<int>(0, (n, p) {
        final c = VoiceReferencesClient.clearestClip(p.clips);
        return c == null ? n : n + c.durationMs.clamp(0, VoiceReferencesClient.maxReferenceMs);
      });
      extra = VoiceChunking.requestCount(recordingSec, chunk, 0) * refMs / 1000;
    case VoiceStrategy.leadIn:
      final lead = VoiceChunking.leadInSecondsFor([
        for (final p in picked) [for (final c in p.clips) c.durationMs],
      ]);
      extra = VoiceChunking.extraAudioSeconds(recordingSec, chunk, lead);
  }
  if (extra <= 0) return '$base.';
  final cost = ApiPricing.calculateTranscriptionCost(extra.ceil(), model: model);
  return '$base · about ${ApiPricing.formatCost(cost)} more';
}

/// Asks who is in [recordingId]. Null = cancelled; [] = nobody picked. With
/// no voice profiles it completes with [] at once and shows nothing. When a
/// tray is already open, it morphs into this step.
Future<List<String>?> askWhoIsIn(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  BuildContext? origin,
}) async {
  final people = await ref.read(voiceRepositoryProvider).getPeople();
  if (people.isEmpty) return const <String>[];
  if (!context.mounted) return null;
  return MorphingTray.show<List<String>>(
    context,
    origin: origin,
    step: _peopleStep(
      recordingId: recordingId,
      auto: false,
      onGo: (ctx, ids) => MorphingTray.of(ctx).close(ids),
    ),
  );
}

/// The same question as a step of another tray; [onGo] gets the picked ids
/// ([] for "Nobody I've saved"). It doesn't close the tray: the caller does.
TrayStep whoIsInStep({required String recordingId, required void Function(List<String> ids) onGo}) =>
    _peopleStep(recordingId: recordingId, auto: false, onGo: (_, ids) => onGo(ids));

/// After a stop: asks who was speaking, then starts the transcription itself
/// with the picked people. Skip, closing the sheet and Don't ask again all
/// start it with nobody; Don't ask again also turns the Ask who was speaking
/// switch off (toast with Undo).
Future<void> showWhoWasSpeakingSheet(BuildContext context, {required String recordingId}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final toasts = GlassToasts.of(context);
  var never = false;
  final picked = await MorphingTray.show<List<String>>(
    context,
    step: _peopleStep(
      recordingId: recordingId,
      auto: true,
      onGo: (ctx, ids) => MorphingTray.of(ctx).close(ids),
      onSkip: (ctx) => MorphingTray.of(ctx).close(const <String>[]),
      onNever: (ctx) {
        never = true;
        MorphingTray.of(ctx).close(const <String>[]);
      },
    ),
  );
  if (never) {
    final settings = container.read(settingsProvider.notifier);
    await settings.setAskWhoWasSpeaking(false);
    toasts.show(
      'holo won’t ask again',
      kind: ToastKind.info,
      sub: 'Turn it back on with Ask who was speaking in Settings › Models & defaults',
      undo: () => unawaited(settings.setAskWhoWasSpeaking(true)),
    );
  }
  // Deleted meanwhile, or started some other way (Transcribe on its page).
  if (await container.read(databaseProvider).getRecording(recordingId) == null) return;
  if (container.read(backgroundTranscriptionProvider).containsKey(recordingId)) return;
  await container
      .read(backgroundTranscriptionProvider.notifier)
      .startTranscription(recordingId, voiceProfileIds: picked ?? const <String>[]);
}

// ---------------------------------------------------------------------------

/// The pick, shared by the step's body and its pinned footer.
class _WhoFlow extends ChangeNotifier {
  _WhoFlow(this.recordingId);
  final String recordingId;

  final Set<String> picked = {};
  int? recordingSec;
  bool _started = false;

  /// Pre-ticks last time's pick (Transcribe again, Retry) and reads the
  /// recording's length for the cost line, once.
  void load(ProviderContainer c, int? cap) {
    if (_started) return;
    _started = true;
    unawaited(() async {
      try {
        final pick = await c.read(voiceRepositoryProvider).getRecordingPick(recordingId);
        final rec = await c.read(databaseProvider).getRecording(recordingId);
        picked.addAll(cap == null ? pick : pick.take(cap));
        recordingSec = rec == null ? null : rec.durationMs ~/ 1000;
      } catch (_) {}
      notifyListeners();
    }());
  }

  void toggle(String id, int? cap) {
    if (!picked.remove(id)) {
      if (cap != null && picked.length >= cap) return;
      picked.add(id);
    }
    notifyListeners();
  }

  /// The ticked people who still exist, in list order.
  List<String> idsIn(List<VoicePerson> people) => [
        for (final p in people)
          if (picked.contains(p.id)) p.id,
      ];
}

TrayStep _peopleStep({
  required String recordingId,
  required bool auto,
  required void Function(BuildContext ctx, List<String> ids) onGo,
  void Function(BuildContext ctx)? onSkip,
  void Function(BuildContext ctx)? onNever,
}) {
  final flow = _WhoFlow(recordingId);
  return TrayStep(
    title: auto ? 'Who was speaking?' : 'Who’s in this recording?',
    builder: (ctx) => _WhoBody(flow: flow, auto: auto),
    footer: (ctx) => Consumer(
      builder: (context, ref, _) {
        final people = ref.watch(voicePeopleProvider).valueOrNull ?? const <VoicePerson>[];
        final go = HoloPrimaryButton(
          label: 'Transcribe',
          expand: true,
          leading: HoloLogoLeading(color: context.holo.onGradient),
          onTap: () => onGo(context, flow.idsIn(people)),
        );
        if (!auto) {
          return _Actions(
            left: HoloTonalButton(label: 'Nobody I’ve saved', expand: true, onTap: () => onGo(context, const [])),
            right: go,
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Actions(
              left: HoloTonalButton(label: 'Skip', expand: true, onTap: () => onSkip?.call(context)),
              right: go,
            ),
            // `.vp-never-row`: the quiet "Don't ask again", centred, s1 below.
            Padding(
              padding: const EdgeInsets.only(top: HoloSpace.s1),
              child: Center(
                child: HoloTextButton(
                  label: 'Don’t ask again',
                  color: context.holo.textMuted,
                  onTap: () => onNever?.call(context),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _WhoBody extends ConsumerWidget {
  const _WhoBody({required this.flow, required this.auto});
  final _WhoFlow flow;
  final bool auto;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).valueOrNull ?? const SettingsState();
    final speech = currentSpeechModel(settings);
    final cap = maxVoicePeopleFor(speech.provider);
    final people = ref.watch(voicePeopleProvider).valueOrNull ?? const <VoicePerson>[];
    flow.load(ProviderScope.containerOf(context, listen: false), cap);

    return ListenableBuilder(
      listenable: flow,
      builder: (context, _) => WhoIsInBody(
        people: people,
        picked: flow.picked,
        model: speech.model,
        provider: speech.provider,
        recordingSec: flow.recordingSec ?? 0,
        auto: auto,
        onToggle: (id) => flow.toggle(id, cap),
        onWhy: () => MorphingTray.of(context).go(_whyFlashStep()),
      ),
    );
  }
}

/// The step's body for [people] with [picked] ticked, its cost line priced
/// for [model] on a [recordingSec] recording: what the tray shows, also
/// built with fixed data by the Help demo (name_speakers_demo.dart).
class WhoIsInBody extends StatelessWidget {
  const WhoIsInBody({
    super.key,
    required this.people,
    required this.picked,
    required this.model,
    required this.provider,
    required this.recordingSec,
    this.auto = false,
    this.onToggle,
    this.onWhy,
  });

  final List<VoicePerson> people;
  final Set<String> picked;
  final String model;
  final ApiProvider provider;
  final int recordingSec;

  /// "Who was speaking?" (after a stop) rather than "Who's in this recording?".
  final bool auto;
  final void Function(String id)? onToggle;

  /// Gemini's "Why?" link.
  final VoidCallback? onWhy;

  @override
  Widget build(BuildContext context) {
    final t = context.holo.textStyles;
    final cap = maxVoicePeopleFor(provider);
    final ids = [
      for (final p in people)
        if (picked.contains(p.id)) p.id,
    ];
    final full = cap != null && ids.length >= cap;
    final cost = whoIsInCostLine(
      picked: [
        for (final p in people)
          if (picked.contains(p.id)) p,
      ],
      recordingSec: recordingSec,
      model: model,
      provider: provider,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // `.sheet-sub`: 14 text-2, s3 below.
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s3),
          child: Text(
            auto
                ? 'Pick who was there, and holo names them in the transcript.'
                : 'Pick who’s there, and holo names them in the transcript. Picking nobody is fine.',
            style: t.secondary,
          ),
        ),
        // `.od-cluster.vp-who`: wrapping chips, gap s2.
        Semantics(
          container: true,
          label: 'Saved people',
          child: Wrap(
            spacing: HoloSpace.s2,
            children: [
              for (final p in people)
                _PersonChip(
                  person: p,
                  on: picked.contains(p.id),
                  enabled: picked.contains(p.id) || !full,
                  onTap: () => onToggle?.call(p.id),
                ),
            ],
          ),
        ),
        if (cap != null) _CapNote(full: full, cap: cap),
        // `.legal.vp-cost`: 12 text-3, s3 above. For Gemini a "Why?"
        // link after it opens [_whyFlashStep].
        Padding(
          padding: const EdgeInsets.only(top: HoloSpace.s3),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(cost, style: t.caption.copyWith(height: 1.6, fontWeight: FontWeight.w400)),
                ),
              ),
              if (voiceStrategyFor(provider) == VoiceStrategy.namesFromGeneralModel)
                _WhyLink(onTap: () => onWhy?.call()),
            ],
          ),
        ),
      ],
    );
  }
}

/// `.chip.vp-chip`: a 36 dp pill in a 44 dp target, 6 dp before a 28 dp
/// avatar; ticked = `text` fill with `bg` ink and a check; off (OpenAI's cap
/// reached) at 60 %.
class _PersonChip extends StatelessWidget {
  const _PersonChip({required this.person, required this.on, required this.enabled, required this.onTap});
  final VoicePerson person;
  final bool on;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final spk = h.speakerColorAt(person.profile.colorIndex);
    final ink = on ? h.onPill : h.textMuted;
    final dur = context.reduceMotion ? Duration.zero : const Duration(milliseconds: 120);
    return Opacity(
      opacity: enabled ? 1 : .6,
      child: HoloPressable(
        semanticLabel: person.name,
        // As the folder chips: the flag plus a spoken "selected" (QA2: the
        // flag alone may not be read out by TalkBack).
        semanticValue: on ? 'selected' : null,
        selected: on,
        onTap: enabled ? onTap : null,
        scale: .96,
        focusRadius: HoloRadius.pill,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: AnimatedContainer(
            duration: dur,
            curve: HoloMotion.out,
            constraints: const BoxConstraints(minHeight: 36, maxWidth: 240),
            padding: const EdgeInsets.fromLTRB(6, 4, HoloSpace.s4, 4),
            decoration: BoxDecoration(
              color: on ? h.pill : h.surface,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      // `[aria-pressed] .avatar`: the colour at 30 % over bg.
                      color: on ? Color.lerp(h.background, spk, .30) : h.speakerTint(spk),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      SpeakerAvatar.initialOf(person.name),
                      style: TextStyle(
                        fontFamily: HoloFonts.body,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: h.speakerInk(spk),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: h.textStyles.secondary.copyWith(color: ink, fontWeight: FontWeight.w500),
                  ),
                ),
                if (on) ...[
                  const SizedBox(width: 6),
                  HoloIcon(HoloIcons.check, size: 18, color: ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The quiet "Why?" after Gemini's cost line: the look-alike note's link
/// (caption, accentInk, 600) in a 48 dp target.
class _WhyLink extends StatelessWidget {
  const _WhyLink({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: 'Why Gemini Flash costs more',
      focusRadius: HoloRadius.control,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
        alignment: Alignment.center,
        child: Text('Why?', style: h.textStyles.caption.copyWith(color: h.accentInk, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// Why picking people on Gemini asks Flash too (live test 2026-11-21,
/// qa/voice-mech/out/report.md): matches the Help tip "How it knows who’s who".
/// A side trip: ← and Back return with the picks kept (the flow lives on).
TrayStep _whyFlashStep() => TrayStep(
      title: 'Why Gemini Flash?',
      closeGoesBack: true,
      builder: (ctx) {
        final t = ctx.holo.textStyles;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Gemini 3.5 Transcribe splits the speakers but can’t tell who they are: in tests it put the wrong '
              'name on up to about a third of the words.',
              style: t.secondary,
            ),
            const SizedBox(height: HoloSpace.s3),
            Text(
              'So holo also lets Gemini 3.8 Flash hear each person’s clips and the recording and say who’s who. '
              'With Flash, 97–100% of words got the right name, and that extra request is why it costs more.',
              style: t.secondary,
            ),
          ],
        );
      },
      footer: (ctx) => HoloTonalButton(label: 'Back', expand: true, onTap: () => MorphingTray.of(ctx).back()),
    );

/// `.vp-who-cap`: "OpenAI takes at most 4 people", text-3; once the cap is
/// reached it turns `text` 500 with an accent icon.
class _CapNote extends StatelessWidget {
  const _CapNote({required this.full, required this.cap});
  final bool full;
  final int cap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s3),
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            HoloIcon(HoloIcons.info, size: 18, color: full ? h.accentInk : h.textSubtle),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: Text(
                'OpenAI takes at most $cap people',
                style: h.textStyles.secondary.copyWith(
                  color: full ? h.text : h.textSubtle,
                  fontWeight: full ? FontWeight.w500 : FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `.tray-actions` for this step: two equal halves (min-width 0), gap s2.
class _Actions extends StatelessWidget {
  const _Actions({required this.left, required this.right});
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: left),
          const SizedBox(width: HoloSpace.s2),
          Expanded(child: right),
        ],
      );
}
