// Custom model tray, replacing v1's
// CustomModelDialog: (1) Provider (AWS Bedrock | OpenRouter) + Model ID +
// Display name → (2) Prices → Save model. The copy follows the provider.
// D-S13: the name is optional (falls back to the ID) and a blank price is $0.
// Saving closes the tray; the page shows the toast (no ✓ card).
// Save first sends one tiny test request ([ModelCheck]) when the model is new
// or its ID/provider changed; an OpenRouter model's prices are filled from
// OpenRouter's public list ([PriceLookup]) into empty fields.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/bedrock_client.dart';
import '../../../core/api/openai_client.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../../core/widgets/segmented_control.dart';
import 'settings_kit.dart';

/// Sends one test chat request to [model]; completes when it answered.
/// Throws [MissingKeyException] when the provider's key isn't saved, and the
/// client's exception when the request failed.
typedef ModelCheck = Future<void> Function(CustomModel model);

/// OpenRouter's (input, output) US$ per 1M tokens for [id], or null when
/// OpenRouter doesn't list it. May throw (offline).
typedef PriceLookup = Future<(double, double)?> Function(String id);

/// Opens the tray. [existingIds] = every model id already in the pickers
/// (built-in + custom); [builtInIds] tells the two apart for the message.
/// [check] runs on Save (skipped when null, or when editing a model whose ID
/// and provider are unchanged); [lookupPrices] fills an OpenRouter model's
/// empty price fields (skipped when null).
/// Completes with the model to save, or null when dismissed.
Future<CustomModel?> openCustomModelTray(
  BuildContext context, {
  CustomModel? initial,
  required Set<String> customIds,
  required Set<String> builtInIds,
  BuildContext? origin,
  ModelCheck? check,
  Duration checkTimeout = const Duration(seconds: 20),
  PriceLookup? lookupPrices,
  Duration lookupTimeout = const Duration(seconds: 10),
}) {
  final draft = _Draft(
    originalId: initial?.id,
    originalProvider: initial?.provider,
    provider: initial?.provider ?? CustomModel.providerBedrock,
    id: initial?.id ?? '',
    // A stored name equal to the id means it was left blank.
    name: initial == null || initial.displayName == initial.id ? '' : initial.displayName,
    input: initial == null ? '' : formatPrice(initial.inputPricePerMillion),
    output: initial == null ? '' : formatPrice(initial.outputPricePerMillion),
    check: check,
    checkTimeout: checkTimeout,
    lookupPrices: lookupPrices,
    lookupTimeout: lookupTimeout,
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
/// [prices] goes in the Prices step's intro; [priceHint] under the fields.
typedef CustomModelCopy = ({
  String sub,
  String idHint,
  String? idNote,
  String nameHint,
  String? prices,
  String? priceHint,
});

CustomModelCopy customModelCopy(String provider) => provider == CustomModel.providerOpenRouter
    ? (
        sub: 'Copy the model ID exactly as it appears on openrouter.ai/models.',
        idHint: 'e.g. meta-llama/llama-5-70b',
        idNote: null,
        nameHint: 'e.g. Llama 5 70B',
        prices: 'Find them on the model’s page at openrouter.ai/models.',
        priceHint: null, // they fill themselves in from OpenRouter
      )
    : (
        sub: 'Copy the model ID exactly as it appears in the Bedrock console.',
        idHint: 'e.g. global.amazon.nova-2-lite-v1:0',
        idNote: 'Use the inference profile ID (it starts with global. or a region like apac.) if the model has one. '
            'Otherwise use its model ID.',
        nameHint: 'e.g. Nova 2 Lite',
        prices: null, // said under the fields instead ([priceHint])
        priceHint: 'Find prices at aws.amazon.com/bedrock/pricing',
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

/// The provider's own words for a failed check (Bedrock's / OpenRouter's
/// error text, as the clients extract it).
String checkFailureText(Object error, Duration timeout) => switch (error) {
      TimeoutException() => 'No reply within ${timeout.inSeconds} seconds.',
      BedrockException(:final message, :final hint) => hint == null ? message : '$message $hint',
      OpenAIException(:final message) => message,
      _ => '$error',
    };

class _Draft {
  _Draft({
    required this.originalId,
    required this.originalProvider,
    required this.provider,
    required this.id,
    required this.name,
    required this.input,
    required this.output,
    required this.check,
    required this.checkTimeout,
    required this.lookupPrices,
    required this.lookupTimeout,
  });
  final String? originalId;
  final String? originalProvider;
  String provider;
  String id;
  String name;
  String input;
  String output;
  final ModelCheck? check;
  final Duration checkTimeout;
  final PriceLookup? lookupPrices;
  final Duration lookupTimeout;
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
        const SheetSub('holo can use it for summaries, chat and tags, not for transcription.'),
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

  /// The test request on Save is running.
  bool _checking = false;

  /// Why the test request failed (provider's words), or null.
  String? _checkError;

  /// The test couldn't run: no key saved for the provider.
  bool _missingKey = false;

  /// "Prices filled from OpenRouter." / "OpenRouter doesn't list this model."
  String? _priceNote;

  /// OpenRouter's prices when they differ from prices the user already typed
  /// (offered, never written over the user's numbers).
  (double, double)? _offered;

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
    // The ID is final by now (step 1 validated it), so one lookup per visit
    // needs no debounce.
    if (widget.draft.provider == CustomModel.providerOpenRouter && widget.draft.lookupPrices != null) {
      unawaited(_lookupPrices());
    }
  }

  Future<void> _lookupPrices() async {
    final d = widget.draft;
    final (double, double)? rates;
    try {
      rates = await d.lookupPrices!(d.id.trim()).timeout(d.lookupTimeout);
    } catch (_) {
      return; // Offline or slow: the user types prices as before.
    }
    if (!mounted) return;
    if (rates == null) {
      setState(() => _priceNote = 'OpenRouter doesn’t list this model.');
      return;
    }
    final (input, output) = rates;
    final inEmpty = _in.text.trim().isEmpty;
    final outEmpty = _out.text.trim().isEmpty;
    if (!inEmpty && !outEmpty) {
      String shown(String t) => switch (parsePrice(t)) { null => t, final v => formatPrice(v) };
      if (shown(_in.text) != formatPrice(input) || shown(_out.text) != formatPrice(output)) {
        setState(() => _offered = rates);
      }
      return;
    }
    if (inEmpty) _in.text = formatPrice(input);
    if (outEmpty) _out.text = formatPrice(output);
    setState(() => _priceNote = 'Prices filled from OpenRouter.');
  }

  void _useOffered() {
    final (input, output) = _offered!;
    _in.text = formatPrice(input);
    _out.text = formatPrice(output);
    setState(() {
      _offered = null;
      _priceNote = 'Prices filled from OpenRouter.';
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

  /// The model as entered, or null (with the bad field marked) when a price
  /// isn't a number.
  CustomModel? _model() {
    final input = parsePrice(_in.text);
    final output = parsePrice(_out.text);
    setState(() {
      _inBad = input == null;
      _outBad = output == null;
    });
    if (input == null) {
      _inFocus.requestFocus();
      return null;
    }
    if (output == null) {
      _outFocus.requestFocus();
      return null;
    }
    final d = widget.draft;
    final name = d.name.trim();
    return CustomModel(
      id: d.id.trim(),
      displayName: name.isEmpty ? d.id.trim() : name,
      inputPricePerMillion: input,
      outputPricePerMillion: output,
      provider: d.provider,
    );
  }

  /// Save: test the model first when it's new or its ID/provider changed.
  Future<void> _save() async {
    if (_checking) return; // the keyboard's Done while a check runs
    final model = _model();
    if (model == null) return;
    final d = widget.draft;
    final check = d.check;
    final unchanged = d.originalId == model.id && d.originalProvider == model.provider;
    if (check == null || unchanged) return MorphingTray.of(context).close(model);
    setState(() {
      _checking = true;
      _checkError = null;
      _missingKey = false;
    });
    try {
      await check(model).timeout(d.checkTimeout);
    } on MissingKeyException {
      if (mounted) {
        setState(() {
          _checking = false;
          _missingKey = true;
        });
      }
      return;
    } catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _checkError = checkFailureText(e, d.checkTimeout);
        });
      }
      return;
    }
    if (mounted) MorphingTray.of(context).close(model);
  }

  /// "Save anyway" / "Save without testing".
  void _saveUntested() {
    final model = _model();
    if (model != null) MorphingTray.of(context).close(model);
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
    final copy = customModelCopy(widget.draft.provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetSub(['holo uses prices to show costs before anything runs.', ?copy.prices].join(' ')),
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
        if (copy.priceHint != null) FieldNote(copy.priceHint!),
        if (_priceNote != null) Semantics(liveRegion: true, child: FieldNote(_priceNote!)),
        if (_offered != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HoloButton(label: 'Use OpenRouter prices', kind: HoloButtonKind.text, onTap: _useOffered),
          ),
        if (bad)
          Semantics(
            liveRegion: true,
            child: const FieldNote('Enter a price in US dollars, like 3 or 0.25.', error: true),
          )
        else if (_checkError != null)
          Semantics(
            liveRegion: true,
            child: FieldNote('This model didn’t answer a chat request: $_checkError', error: true),
          )
        else if (_missingKey)
          Semantics(
            liveRegion: true,
            child: FieldNote(
              'Add your ${customProviderLabel(widget.draft.provider)} key in Settings › API keys to test this model.',
            ),
          )
        else
          const FieldNote('Used for cost tracking only. Leave blank to record \$0.'),
        const SizedBox(height: HoloSpace.s5),
        TrayActions(
          children: [
            if (_checkError != null) ...[
              HoloButton(label: 'Edit', kind: HoloButtonKind.outline, onTap: () => MorphingTray.of(context).back()),
              HoloButton(label: 'Save anyway', onTap: _saveUntested),
            ] else if (_missingKey)
              HoloButton(label: 'Save without testing', onTap: _saveUntested)
            else
              HoloButton(label: _checking ? 'Checking the model…' : 'Save model', onTap: _checking ? null : _save),
          ],
        ),
      ],
    );
  }
}
