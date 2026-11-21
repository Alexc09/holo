// "Any known speakers?" before a transcription (Transcribe, Transcribe
// again, Retry), and again after the recorder stops with Auto-transcribe
// on. Design: v2-voice.js vpPeopleStep / vpCostLine,
// v2-voice.css .vp-who*, v2-home.js dvAskWho, HANDOFF §6.15 and §6.16,
// FOR_CODE_AGENT D1 notes 13–17 and 30, D3 notes 16–22 (OpenAI's limit and
// Change model: who_limit_note.dart).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/provider_registry.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../../local_ai/providers/ai_place.dart' show JobPlace, aiRoutingProvider;
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel;
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/model_select.dart' show showTranscriptionModelMenu;
import '../../transcription/providers/phone_ai_view.dart' show cloudSpeechModelProvider;
import '../../transcription/services/background_transcription_manager.dart';
import '../../transcription/services/gemini_voice_names_client.dart';
import '../../transcription/services/voice_lead_in_client.dart' show VoiceReferencesClient;
import '../../transcription/widgets/transcript_states.dart'
    show HoloLogoLeading, HoloPrimaryButton, HoloTonalButton, HoloTextButton;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';
import '../services/who_pick.dart';
import '../voice_limits.dart';
import 'who_limit_note.dart';
import 'who_person_chip.dart';

/// Whether a stop should ask "Any known speakers?" instead of transcribing
/// at once: Auto-transcribe on, data use agreed, the Ask for known speakers
/// switch on, at least one voice profile saved, and a screen to ask on ([canAsk]:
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
/// stale id falls back to the default) and its provider, always one with
/// speech models.
({String model, ApiProvider provider}) currentSpeechModel(SettingsState s) {
  final model = AppConstants.transcriptionModels.any((m) => m.id == s.defaultTranscriptionModel)
      ? s.defaultTranscriptionModel
      : AppConstants.defaultTranscriptionModel;
  return (model: model, provider: ProviderRegistry.speechProviderOf(model) ?? ApiProvider.openai);
}

/// The speech model "Any known speakers?" is about, where the job will run
/// (the manager's rule, [transcribesOnPhone]): [model] when the caller runs
/// that cloud model (Re-transcribe in the cloud); this phone's while speech
/// runs here ([speechPlace] not cloud; On this phone with its model missing
/// too, where the job says what to download); else the cloud pick, which in
/// Phone and cloud is the remembered [cloudPick] ([cloudTranscriptionModel])
/// while the phone model is the pick. Only the phone's is free and has no
/// limit on people.
({String model, ApiProvider provider}) whoIsInSpeechModel(
  SettingsState settings, {
  required JobPlace speechPlace,
  String? model,
  String? cloudPick,
}) {
  ({String model, ApiProvider provider}) cloud(String id) =>
      (model: id, provider: ProviderRegistry.speechProviderOf(id) ?? ApiProvider.openai);
  if (model != null) return cloud(model);
  if (speechPlace != JobPlace.cloud) return (model: AppConstants.transcriptionModelLocal, provider: ApiProvider.local);
  if (cloudPick != null && isLocalTranscriptionModel(settings.defaultTranscriptionModel)) return cloud(cloudPick);
  return currentSpeechModel(settings);
}

/// The longest piece of a recording one request to [p] takes (the same
/// number as the client's own `maxChunkSeconds`).
int speechChunkSecondsFor(ApiProvider p) => ProviderRegistry.speechTraits(p).maxChunkSeconds;

/// What picking people does with [provider]'s speech model, the start of
/// the cost line.
String whoIsInCostSentence(ApiProvider provider) => switch (voiceStrategyFor(provider)) {
      VoiceStrategy.namesFromGeneralModel => 'Asks Gemini Flash who’s speaking in each piece',
      VoiceStrategy.nativeReferences => 'Sends one short clip per person with each piece',
      VoiceStrategy.leadIn => 'Adds up to 30 s of audio per person (plus short gaps) to each piece',
      // The user's wording (2026-11-21, approved for 1.1.8): only while the
      // job runs on the phone ([whoIsInSpeechModel]).
      VoiceStrategy.onPhone => 'Matched on this phone · free',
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
  // On the phone nothing is sent, so there is nothing to price.
  if (picked.isEmpty || voiceStrategyFor(provider) == VoiceStrategy.onPhone) return '$base.';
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
    case VoiceStrategy.onPhone:
      extra = 0; // returned above
  }
  if (extra <= 0) return '$base.';
  final cost = ApiPricing.calculateTranscriptionCost(extra.ceil(), model: model);
  return '$base · about ${ApiPricing.formatCost(cost)} more';
}

/// Asks who is in [recordingId]. Null = cancelled; [] = nobody picked. With
/// no voice profiles it completes with [] at once and shows nothing. When a
/// tray is already open, it morphs into this step. [model]: the cloud speech
/// model this run uses instead of the usual one ([whoIsInSpeechModel]).
Future<List<String>?> askWhoIsIn(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  BuildContext? origin,
  String? model,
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
      model: model,
      onGo: (ctx, ids) => MorphingTray.of(ctx).close(ids),
    ),
  );
}

/// The same question as a step of another tray; [onGo] gets the picked ids
/// ([] for "Nobody I've saved"). It doesn't close the tray: the caller does.
/// [model] as in [askWhoIsIn].
TrayStep whoIsInStep({required String recordingId, required void Function(List<String> ids) onGo, String? model}) =>
    _peopleStep(recordingId: recordingId, auto: false, model: model, onGo: (_, ids) => onGo(ids));

/// After a stop: asks for known speakers, then starts the transcription
/// itself with the picked people. Skip, closing the sheet and Don't ask again
/// all start it with nobody; Don't ask again also turns the Ask for known
/// speakers switch off (toast with Undo).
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
      sub: 'Turn it back on with Ask for known speakers in Settings › Models & defaults',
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

TrayStep _peopleStep({
  required String recordingId,
  required bool auto,
  required void Function(BuildContext ctx, List<String> ids) onGo,
  void Function(BuildContext ctx)? onSkip,
  void Function(BuildContext ctx)? onNever,
  String? model,
}) {
  final flow = WhoPick(recordingId);
  final transcribe = _FocusSlot();
  return TrayStep(
    title: 'Any known speakers?',
    builder: (ctx) => _WhoBody(flow: flow, transcribe: transcribe, model: model),
    footer: (ctx) => Consumer(
      builder: (context, ref, _) {
        final people = ref.watch(voicePeopleProvider).valueOrNull ?? const <VoicePerson>[];
        final go = _TranscribeButton(slot: transcribe, onTap: () => onGo(context, flow.idsIn(people)));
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

/// Where the footer's Transcribe button puts its focus node, so the body can
/// move focus there after Change model (D3 note 18).
class _FocusSlot {
  FocusNode? node;
}

/// The step's Transcribe: the primary button, its focus node in [slot].
class _TranscribeButton extends StatefulWidget {
  const _TranscribeButton({required this.slot, required this.onTap});
  final _FocusSlot slot;
  final VoidCallback onTap;

  @override
  State<_TranscribeButton> createState() => _TranscribeButtonState();
}

class _TranscribeButtonState extends State<_TranscribeButton> {
  final _focus = FocusNode(debugLabel: 'Transcribe');

  @override
  void initState() {
    super.initState();
    widget.slot.node = _focus;
  }

  @override
  void dispose() {
    if (widget.slot.node == _focus) widget.slot.node = null;
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HoloPrimaryButton(
        label: 'Transcribe',
        expand: true,
        focusNode: _focus,
        leading: HoloLogoLeading(color: context.holo.onGradient),
        onTap: widget.onTap,
      );
}

class _WhoBody extends ConsumerStatefulWidget {
  const _WhoBody({required this.flow, required this.transcribe, this.model});
  final WhoPick flow;
  final _FocusSlot transcribe;

  /// The cloud speech model this run uses, when the caller chose one.
  final String? model;

  @override
  ConsumerState<_WhoBody> createState() => _WhoBodyState();
}

class _WhoBodyState extends ConsumerState<_WhoBody> {
  /// Taps past the provider's limit so far: each one shakes the chip and
  /// flashes the notice.
  int _nudges = 0;

  WhoPick get _flow => widget.flow;

  /// A 5th person on OpenAI: nothing is ticked; the chip shakes, a light
  /// haptic, the notice flashes and is read out again (D3, HANDOFF §6.16).
  void _toggle(String id, int? cap, ApiProvider provider) {
    if (_flow.toggle(id, cap) != PickTap.overLimit) return;
    unawaited(HoloHaptics.light());
    setState(() => _nudges++);
    unawaited(SemanticsService.sendAnnouncement(
      View.of(context),
      whoLimitReachedAnnouncement(provider, cap!),
      Directionality.of(context),
    ));
  }

  /// Change model: the Settings › Models & defaults › Transcription menu over
  /// the tray. The pick is app-wide (D3 note 17); the picker redraws from the
  /// setting, then focus moves to Transcribe (note 18).
  Future<void> _changeModel(Rect anchor, String current) async {
    final picked = await showTranscriptionModelMenu(
      context,
      ref,
      anchor: anchor,
      current: current,
      note: 'Also changes Settings › Models & defaults.',
    );
    if (picked == null || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.transcribe.node?.requestFocus());
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull ?? const SettingsState();
    final speech = whoIsInSpeechModel(
      settings,
      speechPlace: ref.watch(aiRoutingProvider.select((r) => r.speech)),
      model: widget.model,
      cloudPick: isLocalTranscriptionModel(settings.defaultTranscriptionModel)
          ? ref.watch(cloudSpeechModelProvider).valueOrNull
          : null,
    );
    final cap = maxVoicePeopleFor(speech.provider);
    final people = ref.watch(voicePeopleProvider).valueOrNull ?? const <VoicePerson>[];
    _flow.load(ProviderScope.containerOf(context, listen: false), cap);

    return ListenableBuilder(
      listenable: _flow,
      builder: (context, _) => WhoIsInBody(
        people: people,
        picked: _flow.picked,
        model: speech.model,
        provider: speech.provider,
        recordingSec: _flow.recordingSec ?? 0,
        onToggle: (id) => _toggle(id, cap, speech.provider),
        onWhy: () => MorphingTray.of(context).go(_whyFlashStep()),
        overLimitId: _flow.overLimitTap,
        nudges: _nudges,
        onChangeModel: (anchor) => unawaited(_changeModel(anchor, speech.model)),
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
    this.onToggle,
    this.onWhy,
    this.overLimitId,
    this.nudges = 0,
    this.onChangeModel,
  });

  final List<VoicePerson> people;
  final Set<String> picked;
  final String model;
  final ApiProvider provider;
  final int recordingSec;
  final void Function(String id)? onToggle;

  /// Gemini's "Why?" link.
  final VoidCallback? onWhy;

  /// The person last tapped past the provider's limit ([WhoPick.overLimitTap]):
  /// their chip shakes on each new [nudges] value.
  final String? overLimitId;

  /// Taps past the limit so far ([WhoLimitNote.nudges]).
  final int nudges;

  /// The notice's Change model, with the button's GLOBAL rect.
  final void Function(Rect anchor)? onChangeModel;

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
            'Tick anyone you’ve saved who speaks in this recording. Other voices are fine: they stay Speaker A, B '
            'and so on.',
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
                WhoChipShake(
                  nudge: p.id == overLimitId ? nudges : null,
                  child: WhoPersonChip(
                    person: p,
                    on: picked.contains(p.id),
                    available: picked.contains(p.id) || !full,
                    onTap: () => onToggle?.call(p.id),
                  ),
                ),
            ],
          ),
        ),
        if (cap != null)
          WhoLimitNote(provider: provider, cap: cap, ticked: ids.length, nudges: nudges, onChangeModel: onChangeModel),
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
/// A side trip: Back, ←, × and Escape return with the picks kept (the flow
/// lives on).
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
      // Focused on arrival so Escape goes back at once, as in the prototype
      // (the tray's Escape needs focus inside it).
      footer: (ctx) =>
          HoloTonalButton(label: 'Back', expand: true, autofocus: true, onTap: () => MorphingTray.of(ctx).back()),
    );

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
