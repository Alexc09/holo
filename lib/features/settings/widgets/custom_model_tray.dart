// Custom model tray, replacing v1's
// CustomModelDialog: (1) Provider (AWS Bedrock | OpenRouter) + Model ID +
// Display name → (2) Prices → Save model. The copy follows the provider.
// D-S13: the name is optional (falls back to the ID) and a blank price is $0.
// Saving closes the tray; the page shows the toast (no ✓ card).

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/custom_models.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../../core/widgets/segmented_control.dart';
import 'settings_kit.dart';

/// Opens the tray. [existingIds] = every model id already in the pickers
/// (built-in + custom); [builtInIds] tells the two apart for the message.
/// Completes with the model to save, or null when dismissed.
Future<CustomModel?> openCustomModelTray(
  BuildContext context, {
  CustomModel? initial,
  required Set<String> customIds,
  required Set<String> builtInIds,
  BuildContext? origin,
}) {
  final draft = _Draft(
    originalId: initial?.id,
    provider: initial?.provider ?? CustomModel.providerBedrock,
    id: initial?.id ?? '',
    // A stored name equal to the id means it was left blank.
    name: initial == null || initial.displayName == initial.id ? '' : initial.displayName,
    input: initial == null ? '' : formatPrice(initial.inputPricePerMillion),
    output: initial == null ? '' : formatPrice(initial.outputPricePerMillion),
  );
  return MorphingTray.show<CustomModel>(
    context,
    origin: origin,
    step: TrayStep(
      title: initial == null ? 'Add custom model' : 'Edit custom model',
      builder: (_) => _IdStep(draft: draft, customIds: customIds, builtInIds: builtInIds),
    ),
  );
}

/// "3", "0.25", "15.5".
String formatPrice(double v) {
  final s = v.toStringAsFixed(6);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

/// Blank = 0; "$3", "1,250.5" accepted; negative or not a number = null.
double? parsePrice(String raw) {
  final t = raw.trim().replaceAll(',', '').replaceFirst(RegExp(r'^\$'), '').trim();
  if (t.isEmpty) return 0;
  final v = double.tryParse(t);
  if (v == null || v.isNaN || v.isInfinite || v < 0) return null;
  return v;
}

/// Per-provider copy for the tray.
typedef CustomModelCopy = ({String sub, String idHint, String? idNote, String nameHint, String prices});

CustomModelCopy customModelCopy(String provider) => provider == CustomModel.providerOpenRouter
    ? (
        sub: 'Copy the model ID exactly as it appears on openrouter.ai/models.',
        idHint: 'e.g. meta-llama/llama-5-70b',
        idNote: null,
        nameHint: 'e.g. Llama 5 70B',
        prices: 'Find them on the model’s page at openrouter.ai/models.',
      )
    : (
        sub: 'Copy the model ID exactly as it appears in the Bedrock console.',
        idHint: 'e.g. global.anthropic.claude-opus-5-5',
        idNote: 'Use the global inference ID. Bedrock rejects in-region IDs.',
        nameHint: 'e.g. DeepSeek R1',
        prices: 'Find them on the Bedrock pricing page.',
      );

/// "AWS Bedrock" / "OpenRouter".
String customProviderLabel(String provider) =>
    provider == CustomModel.providerOpenRouter ? 'OpenRouter' : 'AWS Bedrock';

/// ID check for step 1; null when fine. Format rules per provider come from
/// [CustomModel.idError]; any whitespace counts as a space.
String? validateModelId(
  String raw, {
  String provider = CustomModel.providerBedrock,
  String? originalId,
  required Set<String> customIds,
  required Set<String> builtInIds,
}) {
  final id = raw.trim();
  final formatError = CustomModel.idError(provider, id.replaceAll(RegExp(r'\s'), ' '));
  if (formatError != null) return formatError;
  if (id == originalId) return null;
  if (builtInIds.contains(id)) return 'holo already has this model. Pick it in any model picker.';
  if (customIds.contains(id)) return 'You’ve already added this model. Edit it in the list instead.';
  return null;
}

class _Draft {
  _Draft({
    required this.originalId,
    required this.provider,
    required this.id,
    required this.name,
    required this.input,
    required this.output,
  });
  final String? originalId;
  String provider;
  String id;
  String name;
  String input;
  String output;
}

class _IdStep extends StatefulWidget {
  const _IdStep({required this.draft, required this.customIds, required this.builtInIds});
  final _Draft draft;
  final Set<String> customIds;
  final Set<String> builtInIds;

  @override
  State<_IdStep> createState() => _IdStepState();
}

class _IdStepState extends State<_IdStep> {
  late final _id = TextEditingController(text: widget.draft.id);
  late final _name = TextEditingController(text: widget.draft.name);
  final _idFocus = FocusNode(debugLabel: 'CustomModelId');
  String? _idError;

  @override
  void initState() {
    super.initState();
    _id.addListener(() {
      widget.draft.id = _id.text;
      if (_idError != null) setState(() => _idError = null);
    });
    _name.addListener(() => widget.draft.name = _name.text);
  }

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    _idFocus.dispose();
    super.dispose();
  }

  String? _check() => validateModelId(
        _id.text,
        provider: widget.draft.provider,
        originalId: widget.draft.originalId,
        customIds: widget.customIds,
        builtInIds: widget.builtInIds,
      );

  // Switching provider keeps the typed text; a shown ID error is re-checked.
  void _setProvider(String p) {
    if (p == widget.draft.provider) return;
    setState(() {
      widget.draft.provider = p;
      if (_idError != null) _idError = _check();
    });
  }

  void _next() {
    final err = _check();
    if (err != null) {
      setState(() => _idError = err);
      _idFocus.requestFocus();
      return;
    }
    widget.draft.id = _id.text.trim();
    widget.draft.name = _name.text.trim();
    MorphingTray.of(context).go(TrayStep(title: 'Prices', builder: (_) => _PriceStep(draft: widget.draft)));
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final copy = customModelCopy(widget.draft.provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const FieldLabel('Provider'),
        SegmentedControl<String>(
          semanticLabel: 'Provider',
          expand: true,
          style: SegmentedStyle.accentRing,
          value: widget.draft.provider,
          onChanged: _setProvider,
          segments: [
            for (final p in CustomModel.providers) Segment(value: p, label: customProviderLabel(p)),
          ],
        ),
        const SizedBox(height: HoloSpace.s3),
        SheetSub(copy.sub),
        const FieldLabel('Model ID'),
        Semantics(
          label: 'Model ID',
          hint: _idError,
          textField: true,
          child: TextField(
            controller: _id,
            focusNode: _idFocus,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            style: h.textStyles.body,
            decoration: holoInputDecoration(
              context,
              hint: copy.idHint,
              invalid: _idError != null,
            ),
          ),
        ),
        if (_idError != null)
          Semantics(liveRegion: true, child: FieldNote(_idError!, error: true))
        else
          if (copy.idNote != null) FieldNote(copy.idNote!),
        const SizedBox(height: HoloSpace.s4),
        const FieldLabel('Display name'),
        Semantics(
          label: 'Display name',
          textField: true,
          child: TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _next(),
            style: h.textStyles.body,
            decoration: holoInputDecoration(context, hint: copy.nameHint),
          ),
        ),
        const SizedBox(height: HoloSpace.s5),
        TrayActions(children: [HoloButton(label: 'Next', onTap: _next)]),
      ],
    );
  }
}

class _PriceStep extends StatefulWidget {
  const _PriceStep({required this.draft});
  final _Draft draft;

  @override
  State<_PriceStep> createState() => _PriceStepState();
}

class _PriceStepState extends State<_PriceStep> {
  late final _in = TextEditingController(text: widget.draft.input);
  late final _out = TextEditingController(text: widget.draft.output);
  final _inFocus = FocusNode(debugLabel: 'CustomModelInput');
  final _outFocus = FocusNode(debugLabel: 'CustomModelOutput');
  bool _inBad = false;
  bool _outBad = false;

  @override
  void initState() {
    super.initState();
    _in.addListener(() {
      widget.draft.input = _in.text;
      if (_inBad) setState(() => _inBad = false);
    });
    _out.addListener(() {
      widget.draft.output = _out.text;
      if (_outBad) setState(() => _outBad = false);
    });
  }

  @override
  void dispose() {
    _in.dispose();
    _out.dispose();
    _inFocus.dispose();
    _outFocus.dispose();
    super.dispose();
  }

  void _save() {
    final input = parsePrice(_in.text);
    final output = parsePrice(_out.text);
    setState(() {
      _inBad = input == null;
      _outBad = output == null;
    });
    if (input == null) return _inFocus.requestFocus();
    if (output == null) return _outFocus.requestFocus();
    final d = widget.draft;
    final name = d.name.trim();
    MorphingTray.of(context).close(
      CustomModel(
        id: d.id.trim(),
        displayName: name.isEmpty ? d.id.trim() : name,
        inputPricePerMillion: input,
        outputPricePerMillion: output,
        provider: d.provider,
      ),
    );
  }

  Widget _field(String label, TextEditingController c, FocusNode f, bool bad, {bool last = false}) {
    final h = context.holo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FieldLabel(label),
        Semantics(
          label: label,
          textField: true,
          child: TextField(
            controller: c,
            focusNode: f,
            autofocus: !last,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$ ]'))],
            textInputAction: last ? TextInputAction.done : TextInputAction.next,
            onSubmitted: last ? (_) => _save() : null,
            style: h.textStyles.body.copyWith(fontFeatures: HoloFonts.tabular),
            decoration: holoInputDecoration(context, hint: '0', invalid: bad),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bad = _inBad || _outBad;
    final inField = _field('Input \$ / 1M tokens', _in, _inFocus, _inBad);
    final outField = _field('Output \$ / 1M tokens', _out, _outFocus, _outBad, last: true);
    final big = MediaQuery.textScalerOf(context).scale(14) > 20;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetSub('holo uses prices to show costs before anything runs. ${customModelCopy(widget.draft.provider).prices}'),
        if (big) ...[
          inField,
          const SizedBox(height: HoloSpace.s4),
          outField,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: inField),
              const SizedBox(width: HoloSpace.s3),
              Expanded(child: outField),
            ],
          ),
        if (bad)
          Semantics(
            liveRegion: true,
            child: const FieldNote('Enter a price in US dollars, like 3 or 0.25.', error: true),
          )
        else
          const FieldNote('Used for cost tracking only. Leave blank to record \$0.'),
        const SizedBox(height: HoloSpace.s5),
        TrayActions(children: [HoloButton(label: 'Save model', onTap: _save)]),
      ],
    );
  }
}
