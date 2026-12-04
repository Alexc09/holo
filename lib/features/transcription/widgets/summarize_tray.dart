import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/custom_models.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/local_ai/phone_ai_support.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../../core/widgets/prompt_editor.dart';
import '../../../core/widgets/rich_select.dart';
import '../../local_ai/providers/local_models_provider.dart';
import '../../local_ai/services/local_ai.dart' show localTextPackFor;
import '../../local_ai/services/rough_notes.dart' show isRoughNotesModel;
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/screens/phone/local_model_lines.dart' show downloadLocalModels;
import '../../settings/screens/phone/models_phone_parts.dart' show phoneModelMissing, phoneSummaryMenuModels;
import '../../settings/services/model_pick.dart' show ModelJob, allowRunWith;
import '../../settings/widgets/add_key.dart';
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../settings/widgets/model_select.dart';
import '../providers/transcription_provider.dart';
import '../services/background_summary_manager.dart';
import '../services/summary_service.dart';
import 'transcript_states.dart';

/// The Summarize tray: model (creatures, hold for price) →
/// style preset + prompt → cost estimate → Write summary. The tray hands back
/// and the Summary tab's button becomes the progress. On a phone that can
/// run phone AI the list ends with the local text models (Qwen3.5 0.8B
/// fine-tuned, then LFM2.5 1.2B): picked,
/// step 1's button writes the summary on the phone at once (free, its own
/// Settings › Prompts › Local summary prompt, so no style or cost step), or
/// downloads the model first.
Future<void> showSummarizeTray(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  required TranscriptData data,
  bool isRetry = false,
  BuildContext? origin,
}) async {
  final settings = await ref.read(settingsProvider.future);
  // Awaited: nothing may be watching it yet (§4).
  final phoneAi = await ref.read(phoneAiSupportProvider.future);
  if (!context.mounted) return;
  final phone = phoneAi ? phoneSummaryMenuModels(ref.read(localModelsProvider)) : const <AIModel>[];
  final models = [...ref.read(allModelsProvider), ...phone];
  final flow = _SummarizeFlow(
    recordingId: recordingId,
    transcriptChars: data.transcript.fullText.length,
    lineCount: data.segments.length,
    speakers: TranscriptContext.speakers(data.segments),
    savedPrompt: settings.summaryPrompt,
    model: matchModel(models, AIModel(id: settings.defaultSummaryModel, displayName: '', provider: '')),
    preset: SummaryPreset.fromId(data.transcript.summaryPreset),
  );
  // A model without a key can't be picked (design §5.8): the saved default
  // may still need one (its ✓ shows faded), so Next stays off until a model
  // with a key is picked. Keys are read live: a key added through a row's
  // Add key comes back to this step (QA2 N3).
  ProviderKeys keysNow(WidgetRef ref) => ref.watch(settingsProvider).valueOrNull?.providerKeys ?? settings.providerKeys;
  bool keyed(AIModel? m, ProviderKeys keys) => m != null && keys.hasForModel(m.id, m.apiProvider);
  await MorphingTray.show<void>(
    context,
    origin: origin,
    step: TrayStep(
      title: isRetry
          ? 'Retry summary'
          : (data.transcript.summary ?? '').trim().isNotEmpty
              ? 'Regenerate summary'
              : 'Summarize with',
      builder: (ctx) => Consumer(builder: (_, ref, _) => _ModelStep(flow: flow, models: models, keys: keysNow(ref))),
      // Pinned under the list: ~19 models overflow the tray, and Next must
      // not need scrolling to reach.
      footer: (ctx) => Consumer(
        builder: (_, ref, _) {
          final keys = keysNow(ref);
          return ListenableBuilder(
            listenable: flow,
            builder: (context, _) => _TrayFooter(
              left: HoloTonalButton(label: 'Cancel', expand: true, onTap: () => MorphingTray.of(context).close()),
              right: isRoughNotesModel(flow.model?.id)
                  ? _phoneButton(context, ref, flow)
                  : HoloPrimaryButton(
                      label: 'Next',
                      expand: true,
                      enabled: keyed(flow.model, keys),
                      onTap: () {
                        if (keyed(flow.model, keys)) MorphingTray.of(context).go(_styleStep(flow));
                      },
                    ),
            ),
          );
        },
      ),
    ),
  );
}

/// Step 1's button with the phone's model picked: "Summarize · Free" starts
/// it on the phone (through [BackgroundSummaryManager.startSummary], like
/// every summary); while the model isn't on the phone, Download.
Widget _phoneButton(BuildContext context, WidgetRef ref, _SummarizeFlow flow) {
  // Only whether it's missing: the whole state changes on every download tick.
  final missing = ref.watch(localModelsProvider.select((m) => phoneModelMissing(m, flow.model!.id)));
  final pack = localTextPackFor(flow.model!.id);
  if (missing != null) {
    return HoloPrimaryButton(
      key: const ValueKey('summarize-phone-download'),
      label: 'Download',
      icon: HoloIcons.download,
      expand: true,
      enabled: pack != null,
      onTap: () {
        MorphingTray.of(context).close();
        if (pack != null) downloadLocalModels(context, ref, [pack]);
      },
    );
  }
  return HoloPrimaryButton(
    key: const ValueKey('summarize-phone'),
    label: 'Summarize · ${ApiPricing.freeLabel}',
    expand: true,
    leading: HoloLogoLeading(color: context.holo.onGradient),
    onTap: () async {
      final model = flow.model!;
      // In the cloud the phone's model first asks "Switch to Both?".
      if (!await allowRunWith(context, job: ModelJob.summary, modelId: model.id) || !context.mounted) return;
      ref.read(backgroundSummaryProvider.notifier).startSummary(flow.recordingId, modelId: model.id);
      MorphingTray.of(context).close();
    },
  );
}

TrayStep _styleStep(_SummarizeFlow flow) => TrayStep(
      title: 'How should it read?',
      builder: (ctx) => _StyleStep(flow: flow),
      footer: (ctx) => _TrayFooter(
        left: HoloTonalButton(label: 'Back', expand: true, onTap: () => MorphingTray.of(ctx).back()),
        right: HoloPrimaryButton(
          label: 'Next',
          expand: true,
          onTap: () {
            FocusScope.of(ctx).unfocus();
            MorphingTray.of(ctx).go(_costStep(flow));
          },
        ),
      ),
    );

TrayStep _costStep(_SummarizeFlow flow) => TrayStep(
      title: 'Before it writes',
      builder: (ctx) => _CostStep(flow: flow),
      footer: (ctx) => Consumer(
        builder: (context, ref, _) => _TrayFooter(
          left: HoloTonalButton(label: 'Back', expand: true, onTap: () => MorphingTray.of(context).back()),
          right: HoloPrimaryButton(
            label: 'Summarize · ${flow.estimate()!.label}',
            expand: true,
            leading: HoloLogoLeading(color: context.holo.onGradient),
            onTap: () => _CostStep.start(context, ref, flow),
          ),
        ),
      ),
    );

/// State shared by the three steps (notifies when the model changes, for
/// step 1's pinned Next).
class _SummarizeFlow extends ChangeNotifier {
  _SummarizeFlow({
    required this.recordingId,
    required this.transcriptChars,
    required this.lineCount,
    required this.speakers,
    required this.savedPrompt,
    required this.model,
    required this.preset,
  });

  final String recordingId;
  final int transcriptChars;
  final int lineCount;
  final List<String> speakers;
  final String savedPrompt;
  AIModel? model;

  void pick(AIModel m) {
    model = m;
    notifyListeners();
  }

  SummaryPreset preset;

  /// The tray's edited instructions (stored `{{…}}` form); null = untouched.
  String? override;

  String get promptText => override ?? preset.instructionsFor(savedPrompt);

  CostEstimate? estimate([AIModel? m, SummaryPreset? p]) {
    final model = m ?? this.model;
    if (model == null) return null;
    return ApiPricing.estimateSummaryCost(
      modelId: model.id,
      transcriptChars: transcriptChars,
      outputFactor: (p ?? preset).outputFactor,
      promptChars: promptText.length,
    );
  }
}

// ---------------------------------------------------------------- step 1

class _ModelStep extends StatefulWidget {
  const _ModelStep({required this.flow, required this.models, required this.keys});
  final _SummarizeFlow flow;
  final List<AIModel> models;

  /// The saved keys: a model whose provider has none says "Needs a key".
  final ProviderKeys keys;

  @override
  State<_ModelStep> createState() => _ModelStepState();
}

class _ModelStepState extends State<_ModelStep> {
  AIModel? _hopping;

  /// Taps on each greyed (needs-key) row so far: a change nudges its Add key.
  final Map<String, int> _nudges = {};

  /// The row picked when the step opens: scrolled into view (centred) so a
  /// default far down the list isn't off-screen, as the model menu does.
  /// Keyed once, so a later pick never moves the key (and rebuilds rows).
  final _selectedKey = GlobalKey();
  late final String? _openedWith = widget.flow.model?.id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _selectedKey.currentContext;
      if (mounted && ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final flow = widget.flow;
    final t = context.holo.textStyles;
    // Step 1: the model menu's order and provider headings (the same
    // Claude model under Anthropic and Bedrock reads as two choices), each
    // row the model-menu anatomy with this summary's estimate in the price slot
    // ("≈ $0.04", the same ApiPricing.estimateSummaryCost as step 3, so it
    // follows the transcript length and the style's length). Unknown rates
    // show no estimate. Full rates live in the hold bubble.
    String? trail(AIModel m) => ApiPricing.isFree(m.id)
        ? ApiPricing.freeLabel
        : ApiPricing.chatRates(m.id) == null
            ? null
            : flow.estimate(m)?.label;
    // With large text, rows whose name and estimate don't fit side by side
    // put the estimate under the tagline; decided for the whole list (the
    // widest name + estimate) so they line up, as the model menu does.
    double? stackAbove;
    if (MediaQuery.textScalerOf(context).scale(16) > 16) {
      for (final m in widget.models) {
        final tr = trail(m);
        if (tr == null) continue;
        final w = _textWidth(context, m.displayName, _ModelRow.titleStyle(t)) +
            HoloSpace.s3 +
            _textWidth(context, tr, _ModelRow.trailStyle(context));
        if (stackAbove == null || w > stackAbove) stackAbove = w;
      }
    }
    final grouped = modelSelectItems(widget.models);
    final keyAt = grouped.indexWhere((it) => it.value.id == _openedWith);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepSub('Step 1 of 3 · Choose the model that writes\u00a0it.'),
        for (final (i, it) in grouped.indexed) ...[
          if (it.group != null && (i == 0 || grouped[i - 1].group != it.group))
            // The rows bleed 12 dp into the tray padding; so does the
            // heading, so its text lines up with the creatures as in a menu.
            _Bleed(by: HoloSpace.s3, child: RichSelectGroupHeading(it.group!, first: i == 0)),
          _ModelRow(
            key: i == keyAt ? _selectedKey : null,
            model: it.value,
            selected: flow.model?.id == it.value.id,
            hop: _hopping?.id == it.value.id,
            needsKey: !widget.keys.hasForModel(it.value.id, it.value.apiProvider),
            nudge: _nudges[it.value.id] ?? 0,
            onNudge: () {
              HoloHaptics.light();
              setState(() => _nudges[it.value.id] = (_nudges[it.value.id] ?? 0) + 1);
            },
            trail: trail(it.value),
            stackAbove: stackAbove,
            price: modelPrice(
              it.value,
              estimate: () {
                // The phone's model: "Free: runs on this phone", not "$0.00".
                if (ApiPricing.isFree(it.value.id)) return 'Free: runs on this phone';
                final e = flow.estimate(it.value);
                return e == null ? null : aboutCostSentence(e.costUsd, 'for this recording');
              }(),
            ),
            onTap: () => setState(() {
              flow.pick(it.value);
              _hopping = it.value;
            }),
          ),
        ],
      ],
    );
  }
}

/// One-line width of [text] in [style] at the current text scale.
double _textWidth(BuildContext context, String text, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}

/// "Step n of 3 · …" under the tray title (`.sheet-sub`: 14 px text-2,
/// left-aligned, 12 dp below).
class _StepSub extends StatelessWidget {
  const _StepSub(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: HoloSpace.s3),
        child: Text(text, style: context.holo.textStyles.secondary),
      );
}

/// `.legal` notes under a step: 12/19.2, text-3, regular weight.
TextStyle _legal(BuildContext context) =>
    context.holo.textStyles.caption.copyWith(height: 1.6, fontWeight: FontWeight.w400);

/// Back/Cancel (tonal) + the primary action, side by side.
class _TrayFooter extends StatelessWidget {
  const _TrayFooter({required this.left, required this.right});
  final Widget left;
  final Widget right;

  @override
  // Sits in the tray's pinned footer slot, which sets it s4 below the body.
  // `.tray-actions .btn { flex: 1 1 0 }`: equal halves, but the primary
  // keeps its label on one line when it needs more than half.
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

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    super.key,
    required this.model,
    required this.selected,
    required this.hop,
    required this.needsKey,
    required this.price,
    required this.trail,
    required this.stackAbove,
    required this.onTap,
    this.nudge = 0,
    this.onNudge,
  });
  final AIModel model;
  final bool selected;
  final bool hop;

  /// No key for its provider: greyed (creature, name, line and ✓ at 50 %),
  /// not a button; its only control is the Add key button (44 dp), and a
  /// tap elsewhere on it nudges that button ([onNudge], [nudge]).
  final bool needsKey;
  final int nudge;
  final VoidCallback? onNudge;
  final RichSelectPrice? price;

  /// This summary's estimate ("≈ $0.04", "<$0.01"); null = none shown.
  final String? trail;

  /// The list's widest name + gap + estimate (large text only): when the text
  /// column is narrower, the estimate moves under the tagline. Null: never.
  final double? stackAbove;
  final VoidCallback onTap;

  /// `.model-list .opt-label`: 16/600.
  static TextStyle titleStyle(HoloType t) => t.body.copyWith(fontWeight: FontWeight.w600);

  /// `.opt-trail`: 14, text-3, tabular.
  static TextStyle trailStyle(BuildContext context) =>
      HoloType.tabular(context.holo.textStyles.secondary.copyWith(color: context.holo.textSubtle));

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    // The model menu's one-line tagline ("Best for long meetings"; custom
    // models: "Your Bedrock model"; "Needs a key · …" without a key), as
    // modelSelectItems shows it.
    final help = modelSubLine(model, needsKey: needsKey);
    if (needsKey) return _needsKeyRow(context, help);
    final trail = this.trail;
    // `.opt` in `.opt-list` (pulled 12 dp into the tray padding, so the
    // creature lines up with the text above): 52 dp min, 8/12 padding, 32 dp
    // creature, 12 dp gap; the estimate right of the text, then the ✓ slot.
    return _Bleed(
      by: HoloSpace.s3,
      child: HoldForPrice.builder(
        name: model.displayName,
        price: price,
        builder: (context, held) => HoloPressable(
          onTap: onTap,
          selected: selected,
          semanticLabel: '${model.displayName}, $help',
          focusRadius: HoloRadius.control,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
            decoration: BoxDecoration(
              // Held for its price: the same tint as a menu row (C3).
              color: selected
                  ? (held ? holo.accent.withValues(alpha: 0.20) : holo.accentSoft)
                  : holdForPriceTint(context, held),
              borderRadius: BorderRadius.circular(HoloRadius.control),
            ),
            child: Row(
              children: [
                Creature.model(model, size: 32, motion: hop ? CreatureMotion.hop : CreatureMotion.still),
                const SizedBox(width: HoloSpace.s3),
                Expanded(
                  child: LayoutBuilder(builder: (context, c) {
                    final stack = trail != null && stackAbove != null && stackAbove! > c.maxWidth;
                    final text = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Stacked (large text): the name may wrap, as in the menu.
                        Text(
                          model.displayName,
                          style: titleStyle(t),
                          maxLines: stack ? 3 : 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          help,
                          style: t.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (stack) Text(trail, style: trailStyle(context), maxLines: 1, softWrap: false),
                      ],
                    );
                    if (trail == null || stack) return text;
                    return Row(
                      children: [
                        Expanded(child: text),
                        const SizedBox(width: HoloSpace.s3),
                        Text(trail, style: trailStyle(context), maxLines: 1, softWrap: false),
                      ],
                    );
                  }),
                ),
                SizedBox(
                  width: 28,
                  child: selected ? HoloIcon(HoloIcons.check, size: 20, color: holo.accentInk) : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The greyed row (`.opt.is-needs-key`): everything but the Add key button
  /// at 50 %, the line in text-2. Screen readers get a disabled row with its
  /// words ("Claude Opus 5.5, Needs a key · …") and, inside it, a separate
  /// enabled button "Add an Anthropic key for Claude Opus 5.5".
  Widget _needsKeyRow(BuildContext context, String help) {
    final holo = context.holo;
    final t = holo.textStyles;
    Widget faded(Widget w) => Opacity(opacity: 0.5, child: w);
    return _Bleed(
      by: HoloSpace.s3,
      child: Semantics(
        container: true,
        enabled: false,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        label: '${model.displayName}, $help',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onNudge,
          excludeFromSemantics: true,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
            decoration: BoxDecoration(
              color: selected ? holo.accentSoft : null,
              borderRadius: BorderRadius.circular(HoloRadius.control),
            ),
            child: Row(
              children: [
                faded(ExcludeSemantics(child: Creature.model(model, size: 32, motion: CreatureMotion.still))),
                const SizedBox(width: HoloSpace.s3),
                Expanded(
                  child: faded(
                    ExcludeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(model.displayName, style: titleStyle(t), maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(
                            help,
                            style: t.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3, color: holo.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: HoloSpace.s3),
                Builder(
                  builder: (button) => AddKeyPill(
                    tapHeight: HoloSpace.touchTargetMin,
                    nudge: nudge,
                    semanticLabel: addKeySemanticLabel(model),
                    onTap: () => openAddKey(context, model, origin: button),
                  ),
                ),
                SizedBox(
                  width: 28,
                  child: selected ? ExcludeSemantics(child: faded(HoloIcon(HoloIcons.check, size: 20, color: holo.accentInk))) : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lays its child out [by] wider on each side than the room it is given and
/// pulls it left by [by] (CSS `margin: 0 -12px`), so a row's tint reaches into
/// the tray padding while its content lines up with the text above.
class _Bleed extends SingleChildRenderObjectWidget {
  const _Bleed({required this.by, required super.child});
  final double by;

  @override
  _RenderBleed createRenderObject(BuildContext context) => _RenderBleed(by);

  @override
  void updateRenderObject(BuildContext context, _RenderBleed renderObject) => renderObject.by = by;
}

class _RenderBleed extends RenderShiftedBox {
  _RenderBleed(this._by) : super(null);
  double _by;
  set by(double v) {
    if (v == _by) return;
    _by = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = constraints;
    final w = c.maxWidth + 2 * _by;
    child!.layout(c.copyWith(minWidth: w, maxWidth: w), parentUsesSize: true);
    (child!.parentData! as BoxParentData).offset = Offset(-_by, 0);
    size = c.constrain(Size(c.maxWidth, child!.size.height));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (position.dx < -_by || position.dx >= size.width + _by || position.dy < 0 || position.dy >= size.height) {
      return false;
    }
    if (hitTestChildren(result, position: position) || hitTestSelf(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }
}

// ---------------------------------------------------------------- step 2

class _StyleStep extends StatefulWidget {
  const _StyleStep({required this.flow});
  final _SummarizeFlow flow;

  @override
  State<_StyleStep> createState() => _StyleStepState();
}

class _StyleStepState extends State<_StyleStep> {
  /// Changing the preset replaces the editor text; the key remounts it so
  /// PromptEditor picks the new value up.
  int _editorKey = 0;

  @override
  Widget build(BuildContext context) {
    final flow = widget.flow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepSub('Step 2 of 3 · Pick a style, then change the instructions if you like.'),
        // Style: pill chips, the picked one filled.
        Semantics(
          label: 'Style',
          child: Wrap(
            spacing: HoloSpace.s2,
            runSpacing: HoloSpace.s2,
            children: [
              for (final p in SummaryPreset.values)
                _PresetChip(
                  label: p.label,
                  help: p.help,
                  selected: flow.preset == p,
                  onTap: () => setState(() {
                    flow.preset = p;
                    flow.override = null;
                    _editorKey++;
                  }),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: HoloSpace.s4),
          child: PromptEditor(
            key: ValueKey(_editorKey),
            title: flow.override == null ? 'Instructions' : 'Instructions · edited',
            showTitle: true,
            value: flow.promptText,
            defaultValue: flow.preset.instructionsFor(flow.savedPrompt),
            onSaved: (v) => flow.override = v == flow.preset.instructionsFor(flow.savedPrompt) ? null : v,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: HoloSpace.s2),
          child: Text('holo adds the transcript and each speaker’s name for you.', style: _legal(context)),
        ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({required this.label, required this.help, required this.selected, required this.onTap});
  final String label;
  final String help;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final fg = selected ? holo.onInverse : holo.textMuted;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: HoloPressable(
        onTap: onTap,
        semanticLabel: '$label. $help',
        focusRadius: HoloRadius.pill,
        child: AnimatedContainer(
          duration: HoloMotion.xs,
          constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          decoration: BoxDecoration(
            color: selected ? holo.inverse : holo.surface,
            borderRadius: BorderRadius.circular(HoloRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[HoloIcon(HoloIcons.check, size: 18, color: fg), const SizedBox(width: 6)],
              Text(label, style: holo.textStyles.chip.copyWith(fontWeight: FontWeight.w500, color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- step 3

class _CostStep extends ConsumerWidget {
  const _CostStep({required this.flow});
  final _SummarizeFlow flow;

  static Future<void> start(BuildContext context, WidgetRef ref, _SummarizeFlow flow) async {
    final model = flow.model!;
    final settings = await ref.read(settingsProvider.future);
    final key = settings.apiKeyForModel(model.id, model.apiProvider);
    if (!context.mounted) return;
    if (key.isEmpty) {
      MorphingTray.of(context).close();
      final custom = model.apiProvider.perModelKey;
      showHoloToast(
        context,
        custom ? 'No key for ${model.displayName} yet' : 'No ${model.providerLabel} key yet',
        kind: ToastKind.error,
        sub: custom ? 'Add it in Settings › Custom models' : 'Add one in Settings › API keys',
        action: ToastAction(
          'Add key',
          () => context.push(HoloRoutes.settingsPage(custom ? SettingsPage.custom : SettingsPage.keys)),
        ),
      );
      return;
    }
    // On this phone only a cloud model first asks "Switch to Both?": the
    // manager would quietly not start it.
    if (!await allowRunWith(context, job: ModelJob.summary, modelId: model.id) || !context.mounted) return;
    // A cloud model sends the transcript: the data-use agreement first, asked
    // only here, once a cloud model is about to run (the phone's model never
    // needs it; QA 1.1.8 N2). The manager's check only stops it.
    if (!await ensureDataUseConsent(context) || !context.mounted) return;
    ref.read(backgroundSummaryProvider.notifier).startSummary(
          flow.recordingId,
          modelId: model.id,
          preset: flow.preset,
          instructions: flow.override,
        );
    MorphingTray.of(context).close();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final holo = context.holo;
    final t = holo.textStyles;
    final model = flow.model!;
    final est = flow.estimate()!;
    Widget kv(String k, String v, {bool total = false, bool first = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
          decoration: first ? null : BoxDecoration(border: Border(top: BorderSide(color: holo.line))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text(k, style: total ? t.body.copyWith(color: holo.text) : t.secondary)),
              const SizedBox(width: HoloSpace.s3),
              Text(
                v,
                style: HoloType.tabular((total ? t.body : t.secondary).copyWith(color: holo.text, fontWeight: FontWeight.w600)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StepSub('Step 3 of 3 · What this summary will cost.'),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s2),
          decoration: BoxDecoration(color: holo.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              kv('Model', model.displayName, first: true),
              kv('Style', flow.override == null ? flow.preset.label : '${flow.preset.label} · edited'),
              kv('Reads', '≈ ${_fmtTokens(est.inputTokens)} tokens'),
              kv('Writes', '≈ ${_fmtTokens(est.outputTokens)} tokens'),
              kv('Estimated cost', est.label, total: true),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: HoloSpace.s3),
          child: Text(
            'Charged by ${CustomModelStore.serviceLabel(model)} to your own key. The exact amount shows on this recording when it’s done.',
            style: _legal(context),
          ),
        ),
      ],
    );
  }

  static String _fmtTokens(int n) {
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(n >= 10000 ? 0 : 1)}k';
    return '$n';
  }
}
