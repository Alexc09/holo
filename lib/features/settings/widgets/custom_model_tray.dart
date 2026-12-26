// Custom model tray, replacing v1's
// CustomModelDialog: (1) Provider (AWS Bedrock | OpenRouter |
// OpenAI-compatible) + Model ID + Display name → (2) Prices → Save model.
// The copy follows the provider.
// D-S13: the name is optional (falls back to the ID) and a blank price is $0
// (OpenAI-compatible: both prices blank = cost unknown).
// Saving closes the tray; the page shows the toast (no ✓ card).
// Save first sends one tiny test request ([ModelCheck]) when the model is new
// or its ID/provider changed; an OpenRouter model's prices are filled from
// OpenRouter's public list ([PriceLookup]) into empty fields.
// An OpenAI-compatible model also takes a Base URL (https only) and an API
// key (kept in secure storage per base URL, [SaveKey]), and has "Test
// connection" ([ConnectionTest]), which the save check reuses.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/bedrock_client.dart';
import '../../../core/api/openai_client.dart';
import '../../../core/api/openai_compatible_client.dart';
import '../../../core/config/app_text.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/widgets/holo_icon.dart';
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

/// One tiny chat request to [modelId] at [baseUrl] (an OpenAI-compatible
/// address) with [apiKey]; completes when it answered in the OpenAI shape,
/// throws the client's exception otherwise.
typedef ConnectionTest = Future<void> Function(String baseUrl, String apiKey, String modelId);

/// Saves the API key for an OpenAI-compatible [baseUrl] (secure storage).
typedef SaveKey = Future<void> Function(String baseUrl, String apiKey);

/// The key already saved for [baseUrl], or null.
typedef SavedKey = String? Function(String baseUrl);

/// Opens the tray. [customIds] and [builtInIds] are the ids already in the
/// pickers; [customModels] (the saved custom models) tells whether an
/// OpenAI-compatible model ID is already saved at the same address.
/// [check] runs on Save (skipped when null, or when editing a model whose ID
/// and provider are unchanged); [lookupPrices] fills an OpenRouter model's
/// empty price fields (skipped when null). For OpenAI-compatible models,
/// [testConnection] backs "Test connection" and the save check, [saveKey]
/// stores a typed key just before the tray closes with the model, and
/// [savedKey] finds the key already saved for an address (default:
/// [CustomModelKeys.keyFor]).
/// Completes with the model to save, or null when dismissed.
Future<CustomModel?> openCustomModelTray(
  BuildContext context, {
  CustomModel? initial,
  required Set<String> customIds,
  required Set<String> builtInIds,
  List<CustomModel> customModels = const [],
  BuildContext? origin,
  ModelCheck? check,
  Duration checkTimeout = const Duration(seconds: 20),
  PriceLookup? lookupPrices,
  Duration lookupTimeout = const Duration(seconds: 10),
  ConnectionTest? testConnection,
  SaveKey? saveKey,
  SavedKey? savedKey,
}) {
  final unpriced = initial != null && !initial.priced;
  final draft = _Draft(
    originalId: initial?.id,
    originalModelId: initial?.modelId,
    originalProvider: initial?.provider,
    originalBaseUrl: initial?.baseUrl,
    // Retired, speech and phone ids count as taken too (never a picker's,
    // but priced and routed by holo).
    taken: {...builtInIds, ...AppConstants.builtInModelIds, ...customIds}..remove(initial?.id),
    provider: initial?.provider ?? CustomModel.providerBedrock,
    id: initial?.modelId ?? '',
    // A stored name equal to the model ID means it was left blank.
    name: initial == null || initial.displayName == initial.modelId ? '' : initial.displayName,
    baseUrl: initial?.baseUrl ?? '',
    input: initial == null || unpriced ? '' : formatPrice(initial.inputPricePerMillion),
    output: initial == null || unpriced ? '' : formatPrice(initial.outputPricePerMillion),
    check: check,
    checkTimeout: checkTimeout,
    lookupPrices: lookupPrices,
    lookupTimeout: lookupTimeout,
    testConnection: testConnection,
    saveKey: saveKey,
    savedKey: savedKey ?? CustomModelKeys.keyFor,
  );
  return MorphingTray.show<CustomModel>(
    context,
    origin: origin,
    step: TrayStep(
      title: initial == null ? 'Add custom model' : 'Edit custom model',
      builder: (_) => _IdStep(draft: draft, customIds: customIds, builtInIds: builtInIds, customModels: customModels),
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

CustomModelCopy customModelCopy(String provider) => provider == CustomModel.providerOpenAiCompatible
    ? (
        sub: 'Any service with an OpenAI-style chat API, like Groq, Together, Fireworks, Mistral, DeepSeek or your '
            'own server. Copy the model ID exactly from its model list.',
        idHint: 'e.g. llama-3.3-70b-versatile',
        idNote: null,
        nameHint: 'e.g. Llama 3.3 on Groq',
        prices: 'Optional. Find them on your provider’s pricing page.',
        priceHint: null,
      )
    : provider == CustomModel.providerOpenRouter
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

/// "AWS Bedrock" / "OpenRouter" / "OpenAI-compatible".
String customProviderLabel(String provider) => switch (provider) {
      CustomModel.providerOpenRouter => 'OpenRouter',
      CustomModel.providerOpenAiCompatible => 'OpenAI-compatible',
      _ => 'AWS Bedrock',
    };

/// "Connected · Llama 3.3 replied": what a good connection test says.
String connectedText(String name) => 'Connected · $name replied';

/// ID check for step 1; null when fine. Format rules per provider come from
/// [CustomModel.idError]; any whitespace counts as a space. An
/// OpenAI-compatible model may use a built-in or another custom model's ID
/// (it is saved under [CustomModel.compatibleId]); only the same ID at the
/// same [baseUrl] is refused.
String? validateModelId(
  String raw, {
  String provider = CustomModel.providerBedrock,
  String? originalId,
  required Set<String> customIds,
  required Set<String> builtInIds,
  String? baseUrl,
  Iterable<CustomModel> customModels = const [],
}) {
  final id = raw.trim();
  final formatError = CustomModel.idError(provider, id.replaceAll(RegExp(r'\s'), ' '));
  if (formatError != null) return formatError;
  if (provider == CustomModel.providerOpenAiCompatible) {
    final saved = baseUrl != null &&
        customModels.any((m) => m.isOpenAiCompatible && m.id != originalId && m.modelId == id && m.baseUrl == baseUrl);
    return saved ? 'You’ve already added this model. Edit it in the list instead.' : null;
  }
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
    required this.originalModelId,
    required this.originalProvider,
    required this.originalBaseUrl,
    required this.taken,
    required this.provider,
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.input,
    required this.output,
    required this.check,
    required this.checkTimeout,
    required this.lookupPrices,
    required this.lookupTimeout,
    required this.testConnection,
    required this.saveKey,
    required this.savedKey,
  });
  final String? originalId;
  final String? originalModelId;
  final String? originalProvider;
  final String? originalBaseUrl;

  /// Every id in the pickers but this model's own.
  final Set<String> taken;
  String provider;
  String id;
  String name;

  /// OpenAI-compatible: the Base URL field as typed, and the key field
  /// ('' = keep / use the key saved for that address).
  String baseUrl;
  String apiKey = '';
  String input;
  String output;
  final ModelCheck? check;
  final Duration checkTimeout;
  final PriceLookup? lookupPrices;
  final Duration lookupTimeout;
  final ConnectionTest? testConnection;
  final SaveKey? saveKey;
  final SavedKey savedKey;

  /// (base URL, key, model id) of the last test that connected, so Save
  /// doesn't send the same test again.
  (String, String, String)? testedOk;

  bool get compatible => provider == CustomModel.providerOpenAiCompatible;

  /// The normalized base URL, or null when the field isn't a valid address.
  String? get url => CustomModel.parseBaseUrl(baseUrl).url;

  /// The key requests will use: the typed one, else the one saved for
  /// [url].
  String? get effectiveKey {
    final typed = apiKey.trim();
    if (typed.isNotEmpty) return typed;
    final u = url;
    return u == null ? null : savedKey(u);
  }
}

class _IdStep extends StatefulWidget {
  const _IdStep({required this.draft, required this.customIds, required this.builtInIds, required this.customModels});
  final _Draft draft;
  final Set<String> customIds;
  final Set<String> builtInIds;
  final List<CustomModel> customModels;

  @override
  State<_IdStep> createState() => _IdStepState();
}

class _IdStepState extends State<_IdStep> {
  late final _id = TextEditingController(text: widget.draft.id);
  late final _name = TextEditingController(text: widget.draft.name);
  late final _url = TextEditingController(text: widget.draft.baseUrl);
  late final _key = TextEditingController(text: widget.draft.apiKey);
  final _idFocus = FocusNode(debugLabel: 'CustomModelId');
  final _urlFocus = FocusNode(debugLabel: 'CustomModelBaseUrl');
  final _keyFocus = FocusNode(debugLabel: 'CustomModelKey');
  String? _idError;
  String? _urlError;
  String? _keyError;
  bool _keyShown = false;

  /// "Test connection" is running.
  bool _testing = false;

  /// The last test's sentence, and whether it connected.
  String? _testNote;
  bool _testOk = false;

  @override
  void initState() {
    super.initState();
    // Only a text change clears a shown error: focusing a field (which the
    // error itself does) also notifies, with just a new selection.
    _id.addListener(() {
      if (_id.text == widget.draft.id) return;
      widget.draft.id = _id.text;
      if (_idError != null || _testNote != null) {
        setState(() {
          _idError = null;
          _testNote = null;
        });
      }
    });
    _name.addListener(() => widget.draft.name = _name.text);
    // Leaving the Base URL field shows what will be saved.
    _urlFocus.addListener(() {
      if (!_urlFocus.hasFocus) _normalizeUrl();
    });
    _url.addListener(() {
      if (_url.text == widget.draft.baseUrl) return;
      widget.draft.baseUrl = _url.text;
      if (_urlError != null || _testNote != null) {
        setState(() {
          _urlError = null;
          _testNote = null;
        });
      }
    });
    _key.addListener(() {
      if (_key.text == widget.draft.apiKey) return;
      widget.draft.apiKey = _key.text;
      if (_keyError != null || _testNote != null) {
        setState(() {
          _keyError = null;
          _testNote = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    _url.dispose();
    _key.dispose();
    _idFocus.dispose();
    _urlFocus.dispose();
    _keyFocus.dispose();
    super.dispose();
  }

  /// Puts the normalized address in the Base URL field (no /chat/completions,
  /// no trailing slash, lower-case host); a bad address is left as typed.
  void _normalizeUrl() {
    if (!mounted) return;
    final r = CustomModel.parseBaseUrl(_url.text);
    if (r.url != null && r.url != _url.text) _url.text = r.url!;
  }

  /// OpenAI-compatible: the base URL and key checks; marks the first bad
  /// field and returns false.
  bool _addressOk() {
    final d = widget.draft;
    final urlError = CustomModel.parseBaseUrl(_url.text).error;
    final keyError = urlError == null && d.effectiveKey == null ? 'Paste the API key for this address.' : null;
    setState(() {
      _urlError = urlError;
      _keyError = keyError;
    });
    if (urlError != null) {
      _urlFocus.requestFocus();
      return false;
    }
    if (keyError != null) {
      _keyFocus.requestFocus();
      return false;
    }
    return true;
  }

  Future<void> _test() async {
    final d = widget.draft;
    final test = d.testConnection;
    if (_testing || test == null) return;
    final idErr = _check();
    final addressOk = _addressOk();
    if (idErr != null) setState(() => _idError = idErr);
    if (!addressOk) return;
    if (idErr != null) {
      _idFocus.requestFocus();
      return;
    }
    final url = d.url!, key = d.effectiveKey!, id = _id.text.trim();
    final name = _name.text.trim().isEmpty ? id : _name.text.trim();
    setState(() {
      _testing = true;
      _testNote = null;
    });
    String note;
    var ok = false;
    try {
      await test(url, key, id).timeout(d.checkTimeout);
      ok = true;
      note = connectedText(name);
      d.testedOk = (url, key, id);
    } catch (e) {
      note = OpenAICompatibleClient.describeTestFailure(e, timeout: d.checkTimeout);
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testNote = note;
      _testOk = ok;
    });
  }

  String? _check() => validateModelId(
        _id.text,
        provider: widget.draft.provider,
        originalId: widget.draft.originalId,
        customIds: widget.customIds,
        builtInIds: widget.builtInIds,
        baseUrl: widget.draft.url,
        customModels: widget.customModels,
      );

  // Switching provider keeps the typed text; a shown ID error is re-checked.
  void _setProvider(String p) {
    if (p == widget.draft.provider) return;
    setState(() {
      widget.draft.provider = p;
      if (_idError != null) _idError = _check();
      _testNote = null;
    });
  }

  void _next() {
    final err = _check();
    if (widget.draft.compatible && !_addressOk()) {
      if (err != null) setState(() => _idError = err);
      return;
    }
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
          wrapLabels: true,
          style: SegmentedStyle.accentRing,
          value: widget.draft.provider,
          onChanged: _setProvider,
          segments: [
            for (final p in CustomModel.providers) Segment(value: p, label: customProviderLabel(p)),
          ],
        ),
        const SizedBox(height: HoloSpace.s3),
        SheetSub(copy.sub),
        if (widget.draft.compatible) ..._addressFields(context),
        const FieldLabel('Model ID'),
        Semantics(
          label: 'Model ID',
          hint: _idError,
          textField: true,
          child: TextField(
            controller: _id,
            focusNode: _idFocus,
            autofocus: !widget.draft.compatible,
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
        if (widget.draft.compatible && widget.draft.testConnection != null) ...[
          const SizedBox(height: HoloSpace.s4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HoloButton(
              label: _testing ? 'Testing…' : 'Test connection',
              kind: HoloButtonKind.outline,
              onTap: _testing ? null : _test,
            ),
          ),
          if (_testNote != null) Semantics(liveRegion: true, child: FieldNote(_testNote!, error: !_testOk)),
        ],
        const SizedBox(height: HoloSpace.s5),
        TrayActions(children: [HoloButton(label: 'Next', onTap: _next)]),
      ],
    );
  }

  /// Base URL and API key, for an OpenAI-compatible model.
  List<Widget> _addressFields(BuildContext context) {
    final h = context.holo;
    final d = widget.draft;
    final url = d.url;
    final saved = url == null ? null : d.savedKey(url);
    final tail = saved == null ? null : (saved.length <= 4 ? saved : saved.substring(saved.length - 4));
    final keyNote = saved == null
        ? 'Sent only to this address. Stored encrypted on this phone, never in backups.'
        : url == d.originalBaseUrl
            ? 'Leave it empty to keep the saved key (ending in $tail).'
            : 'Leave it empty to use the key saved for ${Uri.parse(url!).host} (ending in $tail).';
    return [
      const FieldLabel('Base URL'),
      Semantics(
        label: 'Base URL',
        hint: _urlError,
        textField: true,
        child: TextField(
          controller: _url,
          focusNode: _urlFocus,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          style: h.textStyles.body,
          decoration: holoInputDecoration(context, hint: 'e.g. https://api.groq.com/openai/v1', invalid: _urlError != null),
          onEditingComplete: () {
            _normalizeUrl();
            _keyFocus.requestFocus();
          },
        ),
      ),
      if (_urlError != null)
        Semantics(liveRegion: true, child: FieldNote(_urlError!, error: true))
      else
        const FieldNote('The part before /chat/completions.'),
      const SizedBox(height: HoloSpace.s4),
      const FieldLabel('API key'),
      Semantics(
        label: 'API key',
        hint: _keyError,
        textField: true,
        obscured: !_keyShown,
        child: TextField(
          controller: _key,
          focusNode: _keyFocus,
          obscureText: !_keyShown,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.next,
          style: h.textStyles.body,
          decoration: holoInputDecoration(
            context,
            hint: saved == null ? 'Paste key' : '••••$tail',
            invalid: _keyError != null,
            suffix: HoloIconButton(
              icon: _keyShown ? HoloIcons.eyeOff : HoloIcons.eye,
              semanticLabel: _keyShown ? 'Hide key' : 'Show key',
              onTap: () => setState(() => _keyShown = !_keyShown),
            ),
          ),
        ),
      ),
      if (_keyError != null)
        Semantics(liveRegion: true, child: FieldNote(_keyError!, error: true))
      else
        FieldNote(keyNote),
      const SizedBox(height: HoloSpace.s4),
    ];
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

  /// Only one of the two prices was filled in (both blank = cost unknown).
  bool _onePriceMissing = false;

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
      if (_inBad && _in.text.trim().isNotEmpty) setState(() => _inBad = false);
    });
    _out.addListener(() {
      widget.draft.output = _out.text;
      if (_outBad && _out.text.trim().isNotEmpty) setState(() => _outBad = false);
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
      _onePriceMissing = false;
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
    // OpenAI-compatible: both prices blank = no price, so costs show as
    // unknown rather than $0.
    final (noIn, noOut) = (_in.text.trim().isEmpty, _out.text.trim().isEmpty);
    final priced = !d.compatible || !noIn || !noOut;
    // One of the two: the other isn't quietly $0.
    if (d.compatible && noIn != noOut) {
      setState(() {
        _inBad = noIn;
        _outBad = noOut;
        _onePriceMissing = true;
      });
      (noIn ? _inFocus : _outFocus).requestFocus();
      return null;
    }
    final modelId = d.id.trim();
    final url = d.compatible ? d.url : null;
    // Same ID at the same address as before: keep its id (defaults, usage).
    final id = url == null
        ? modelId
        : d.originalId != null && modelId == d.originalModelId && url == d.originalBaseUrl
            ? d.originalId!
            : CustomModel.compatibleId(url, modelId, d.taken);
    return CustomModel(
      id: id,
      modelId: modelId,
      displayName: name.isEmpty ? modelId : name,
      inputPricePerMillion: input,
      outputPricePerMillion: output,
      provider: d.provider,
      baseUrl: url,
      priced: priced,
    );
  }

  /// Saves a typed key for the model's address, then closes with [model].
  Future<void> _close(CustomModel model) async {
    final d = widget.draft;
    final typed = d.apiKey.trim();
    if (d.compatible && typed.isNotEmpty && model.baseUrl != null) await d.saveKey?.call(model.baseUrl!, typed);
    if (mounted) MorphingTray.of(context).close(model);
  }

  /// Save: test the model first when it's new or its ID/provider changed.
  Future<void> _save() async {
    if (_checking) return; // the keyboard's Done while a check runs
    final model = _model();
    if (model == null) return;
    final d = widget.draft;
    if (d.compatible) return _saveCompatible(model);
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

  /// OpenAI-compatible Save: the connection test first, unless nothing that
  /// it depends on changed (an edit of the name or prices) or the same
  /// address, key and ID already connected in step 1.
  Future<void> _saveCompatible(CustomModel model) async {
    final d = widget.draft;
    final test = d.testConnection;
    final key = d.effectiveKey;
    final unchanged = d.originalId == model.id &&
        d.originalProvider == model.provider &&
        d.originalBaseUrl == model.baseUrl &&
        d.apiKey.trim().isEmpty;
    final tested = key != null && d.testedOk == (model.baseUrl!, key, model.modelId);
    if (test == null || key == null || unchanged || tested) return _close(model);
    setState(() {
      _checking = true;
      _checkError = null;
    });
    try {
      await test(model.baseUrl!, key, model.modelId).timeout(d.checkTimeout);
    } catch (e) {
      if (mounted) {
        setState(() {
          _checking = false;
          _checkError = OpenAICompatibleClient.describeTestFailure(e, timeout: d.checkTimeout);
        });
      }
      return;
    }
    d.testedOk = (model.baseUrl!, key, model.modelId);
    await _close(model);
  }

  /// "Save anyway" / "Save without testing".
  void _saveUntested() {
    final model = _model();
    if (model != null) unawaited(_close(model));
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
            // OpenAI-compatible: blank = cost unknown, so "0" would read as free.
            decoration: holoInputDecoration(context, hint: widget.draft.compatible ? 'e.g. 0.05' : '0', invalid: bad),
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
            child: FieldNote(
              _onePriceMissing ? AppText.enterBothPrices : 'Enter a price in US dollars, like 3 or 0.25.',
              error: true,
            ),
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
        else if (widget.draft.compatible)
          const FieldNote('Used for cost tracking only. Leave both blank if you don’t know them: holo then shows '
              'the cost as unknown.')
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
