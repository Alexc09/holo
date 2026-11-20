// Live end-to-end checks of the real API clients against Meta, Deepgram,
// Gemini (the default text model), OpenAI, OpenRouter, an OpenAI-compatible
// custom model (Groq), AWS Bedrock (Claude Haiku 5.5) and Anthropic direct
// (Claude Haiku 5.5), with the keys in the project's .env (gitignored).
// Opt-in, like `screens`:
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/live_providers_test.dart
// Without HOLO_LIVE, or without .env / a key, the tests skip. A few cents.
//
// Audio: a ~38 s two-voice meeting made with macOS `say` and `ffmpeg` on the
// first run ($TMPDIR/holo-live/), stored as the m4a the app records and as
// the WAV that MetaClient.prepareUpload produces (prepareUpload itself runs
// FFmpegKit, a device plugin, so the same ffmpeg command is run on the
// computer instead). Override with --dart-define=HOLO_LIVE_WAV=/path.wav.
// Deepgram gets the m4a next to the WAV (meeting.m4a), as the app uploads it.
@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/deepgram_client.dart';
import 'package:holo/core/api/meta_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/services/key_verifier.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

const _enabled = String.fromEnvironment('HOLO_LIVE') != '';
const _wavOverride = String.fromEnvironment('HOLO_LIVE_WAV');
final _defaultWav = '${Directory.systemTemp.path}/holo-live/meeting.wav';

/// What the clip says (two voices, Samantha then Daniel alternating). Used
/// only when Meta transcription fails, so the OpenAI tests still run.
const _script = [
  ('A', "Hi Daniel. Let's go over the product launch for the Aurora smart speaker."),
  ('B', 'Sure, Samantha. The launch date is still March fourteenth, and marketing has the press kit ready.'),
  ('A', 'Great. What about pricing? Are we still at one hundred and forty nine dollars?'),
  ('B', "Yes, we agreed on one forty nine. I'll send the final pricing sheet to the retail partners by Friday."),
  ('A', 'Perfect. I will book the launch event venue in Seattle and confirm the guest list.'),
  ('B', 'One risk is the battery supplier. Shipments might slip by a week.'),
  ('A', "Okay, then let's decide to keep a backup supplier on standby. Thanks, Daniel."),
];

/// Reads KEY=VALUE lines from .env. Values never leave this map except in
/// request headers built by the app's own clients.
Map<String, String> _readEnv() {
  final file = File('.env');
  if (!file.existsSync()) return const {};
  final out = <String, String>{};
  for (final raw in file.readAsLinesSync()) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var v = line.substring(eq + 1).trim();
    if (v.length >= 2 && (v.startsWith('"') && v.endsWith('"') || v.startsWith("'") && v.endsWith("'"))) {
      v = v.substring(1, v.length - 1);
    }
    out[line.substring(0, eq).trim().replaceFirst(RegExp(r'^export\s+'), '')] = v;
  }
  return out;
}

final _env = _readEnv();
final _metaKey = _env['META_API_KEY'] ?? '';
// Sent only to api.deepgram.com, by DeepgramClient / KeyVerifier.
final _deepgramKey = _env['DEEPGRAM_API_KEY'] ?? '';
final _openaiKey = _env['OPENAI_API_KEY'] ?? '';
final _bedrockKey = _env['AWS_BEDROCK_API_KEY'] ?? '';
// Sent only to api.anthropic.com, by AnthropicClient / KeyVerifier.
final _anthropicKey = _env['CLAUDE_API_KEY'] ?? '';
final _geminiKey = _env['GEMINI_API_KEY'] ?? '';
final _openrouterKey = _env['OPENROUTER_API_KEY'] ?? '';
// Sent only to api.groq.com, as an OpenAI-compatible custom model's key.
final _groqKey = _env['GROQ_API_KEY'] ?? '';

/// Strips anything key-shaped before text reaches the test output.
String _redact(Object? o) {
  var s = '$o';
  for (final k in [_metaKey, _deepgramKey, _openaiKey, _bedrockKey, _anthropicKey, _geminiKey, _openrouterKey, _groqKey]) {
    if (k.length >= 8) s = s.replaceAll(k, '<redacted>');
  }
  return s
      .replaceAll(RegExp(r'sk-[A-Za-z0-9_\-]{6,}'), 'sk-<redacted>')
      .replaceAll(RegExp(r'Bearer\s+\S+'), 'Bearer <redacted>')
      .replaceAll(RegExp(r'Token\s+\S+'), 'Token <redacted>')
      .replaceAll(RegExp(r'AIza[A-Za-z0-9_\-]{10,}'), 'AIza<redacted>')
      .replaceAll(RegExp(r'[A-Za-z0-9_\-]{40,}'), '<redacted>');
}

void _log(String s) => printOnFailure(_redact(s));

/// Report line, always printed (redacted).
void _say(String s) {
  // ignore: avoid_print
  print('[live] ${_redact(s)}');
}

/// Runs [body]; on an API error prints status + redacted body and rethrows.
Future<T> _api<T>(String what, Future<T> Function() body) async {
  try {
    return await body();
  } on OpenAIException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.message}');
    rethrow;
  } on BedrockException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.message}');
    rethrow;
  } on AnthropicException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.type ?? ''} ${e.message}');
    rethrow;
  } on TranscriptionException catch (e) {
    _say('$what FAILED: HTTP ${e.statusCode} ${e.message}');
    rethrow;
  } catch (e) {
    _say('$what FAILED: $e');
    rethrow;
  }
}

/// Exact dollars, plus what the app's UI shows for that amount.
String _usd(double c) => '\$${c.toStringAsFixed(6)} (app shows ${ApiPricing.formatCost(c)})';

String? _skipFor({
  bool meta = false,
  bool deepgram = false,
  bool openai = false,
  bool bedrock = false,
  bool anthropic = false,
  bool gemini = false,
  bool openrouter = false,
  bool groq = false,
}) {
  if (!_enabled) return 'live API tests are opt-in: --dart-define=HOLO_LIVE=1';
  if (_env.isEmpty) return 'no .env in the project root';
  if (meta && _metaKey.isEmpty) return 'META_API_KEY missing from .env';
  if (deepgram && _deepgramKey.isEmpty) return 'DEEPGRAM_API_KEY missing from .env';
  if (openai && _openaiKey.isEmpty) return 'OPENAI_API_KEY missing from .env';
  if (bedrock && _bedrockKey.isEmpty) return 'AWS_BEDROCK_API_KEY missing from .env';
  if (anthropic && _anthropicKey.isEmpty) return 'CLAUDE_API_KEY missing from .env';
  if (gemini && _geminiKey.isEmpty) return 'GEMINI_API_KEY missing from .env';
  if (openrouter && _openrouterKey.isEmpty) return 'OPENROUTER_API_KEY missing from .env';
  if (groq && _groqKey.isEmpty) return 'GROQ_API_KEY missing from .env';
  return null;
}

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) throw StateError('$exe failed: ${r.stderr}');
}

/// Makes the meeting clip from [_script] when it isn't there yet: one `say`
/// file per turn (Samantha for A, Daniel for B), joined into meeting.m4a
/// (AAC mono 64 kbps, as the app records) and meeting.wav (MetaClient's
/// prepareUpload command: mono 24 kHz 16-bit PCM).
Future<void> _makeClip(String wavPath) async {
  final wav = File(wavPath);
  final m4a = File('${wav.parent.path}/meeting.m4a');
  if (wav.existsSync() && m4a.existsSync()) return;
  final dir = wav.parent..createSync(recursive: true);
  final turns = <String>[];
  for (final (i, (speaker, text)) in _script.indexed) {
    final aiff = '${dir.path}/turn_$i.aiff';
    await _run('say', ['-v', speaker == 'A' ? 'Samantha' : 'Daniel', '-o', aiff, text]);
    turns.add(aiff);
  }
  final filter = '${[for (var i = 0; i < turns.length; i++) '[$i:a]'].join()}concat=n=${turns.length}:v=0:a=1[out]';
  await _run('ffmpeg', [
    '-y', '-loglevel', 'error', for (final t in turns) ...['-i', t], //
    '-filter_complex', filter, '-map', '[out]', '-ac', '1', '-c:a', 'aac', '-b:a', '64k', m4a.path,
  ]);
  await _run('ffmpeg', ['-y', '-loglevel', 'error', '-i', m4a.path, '-ac', '1', '-ar', '24000', '-c:a', 'pcm_s16le', wav.path]);
  for (final t in turns) {
    File(t).deleteSync();
  }
}

/// Same mapping as TranscriptionService._saveToDatabase; ids stand in for
/// database row ids (100, 101, …) so citations can be resolved.
List<TranscriptSegment> _toSegments(List<TranscriptionSegment> segs) => [
      for (final (i, s) in segs.indexed)
        TranscriptSegment(
          id: 100 + i,
          transcriptId: 'live',
          speakerId: s.speaker,
          speakerLabel: s.speaker,
          startMs: (s.start * 1000).round(),
          endMs: (s.end * 1000).round(),
          segmentText: s.text,
          orderIndex: i,
        ),
    ];

void main() {
  const luna = AppConstants.openAiTextModel;
  // The app's default for summaries, chat and tags.
  const flashLite = AppConstants.geminiFlashLite;
  const meta = AppConstants.transcriptionModelMuse;
  final wavPath = _wavOverride.isNotEmpty ? _wavOverride : _defaultWav;
  const timeout = Timeout(Duration(minutes: 4));

  // Filled by (a); (b)–(d) fall back to the script when (a) failed.
  TranscriptionResult? transcription;
  String? summaryPlain;
  var totalCost = 0.0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Real sockets: make sure no test binding's 400-everything HttpClient is
    // installed.
    HttpOverrides.global = null;
    if (_skipFor() == null && _wavOverride.isEmpty) await _makeClip(wavPath);
  });

  tearDownAll(() {
    if (_skipFor() == null) _say('TOTAL app-computed cost: ${_usd(totalCost)}');
  });

  TranscriptionResult transcriptOrScript() {
    final t = transcription;
    if (t != null && t.segments.isNotEmpty) return t;
    _say('NOTE: Meta transcript unavailable, using the scripted text');
    return TranscriptionResult(
      fullText: _script.map((l) => l.$2).join(' '),
      segments: [
        for (final (i, (spk, text)) in _script.indexed)
          TranscriptionSegment(speaker: spk, start: i * 5.0, end: i * 5.0 + 5, text: text),
      ],
    );
  }

  test('model choices are the expected defaults', () {
    expect(AppConstants.defaultSummaryModel, flashLite);
    expect(AppConstants.defaultChatModel, flashLite);
    expect(AppConstants.defaultTagModel, flashLite);
    expect(ApiPricing.getProvider(flashLite), 'gemini');
    expect(ChatService.providerOf(flashLite), ApiProvider.gemini);
    expect(ApiPricing.getProvider(luna), 'openai');
    expect(ApiPricing.getProvider(meta), 'meta');
  }, skip: _skipFor());

  test('(a) Meta Muse transcribes the meeting clip', () async {
    final wav = File(wavPath);
    if (!wav.existsSync()) {
      markTestSkipped('clip not found: $wavPath');
      return;
    }
    final client = MetaClient(apiKey: _metaKey);
    final sw = Stopwatch()..start();
    final result = await _api('Meta transcribe', () => client.transcribe(wav.path));
    sw.stop();
    transcription = result;

    final text = result.fullText.toLowerCase();
    final speakers = result.segments.map((s) => s.speaker).toSet();
    // ~38 s of audio; the app logs cost from the recording's whole seconds.
    final seconds = (wav.lengthSync() - 44) ~/ (24000 * 2);
    final cost = ApiPricing.calculateTranscriptionCost(seconds, model: meta);
    totalCost += cost;

    _say('(a) ${sw.elapsedMilliseconds} ms, ${result.fullText.length} chars, '
        '${result.segments.length} turns, speakers $speakers');
    for (final s in result.segments.take(4)) {
      _say('    [${s.speaker} ${s.start.toStringAsFixed(1)}-${s.end.toStringAsFixed(1)}s] ${s.text}');
    }
    _say('(a) cost: ${seconds}s x \$${ApiPricing.transcriptionPricing[meta]}/min = ${_usd(cost)}');

    expect(result.fullText.trim(), isNotEmpty);
    expect(result.segments, isNotEmpty);
    const expected = ['launch', 'pricing', 'seattle', 'supplier', 'friday', 'march'];
    final hits = expected.where(text.contains).toList();
    _log('expected words found: $hits');
    expect(hits.length, greaterThanOrEqualTo(4), reason: 'found only $hits in: ${result.fullText}');
  }, skip: _skipFor(meta: true), timeout: timeout);

  test('(a2) Deepgram Nova-3 transcribes the meeting clip with speakers', () async {
    final m4a = File('${File(wavPath).parent.path}/meeting.m4a');
    final clip = m4a.existsSync() ? m4a : File(wavPath);
    if (!clip.existsSync()) {
      markTestSkipped('clip not found: ${clip.path}');
      return;
    }
    const model = AppConstants.transcriptionModelDeepgram;
    expect(ApiPricing.getProvider(model), 'deepgram');
    final client = DeepgramClient(apiKey: _deepgramKey);
    final prepared = await client.prepareUpload(clip.path);
    final sw = Stopwatch()..start();
    final result = await _api('Deepgram transcribe', () => client.transcribe(prepared.path));
    sw.stop();

    final text = result.fullText.toLowerCase();
    final speakers = result.segments.map((s) => s.speaker).toSet();
    final seconds = result.segments.isEmpty ? 0 : result.segments.last.end.ceil();
    final cost = ApiPricing.calculateTranscriptionCost(seconds, model: model);
    totalCost += cost;

    _say('(a2) ${clip.path.split('/').last}: ${sw.elapsedMilliseconds} ms, ${result.fullText.length} chars, '
        '${result.segments.length} turns, speakers $speakers');
    for (final s in result.segments) {
      _say('    [${s.speaker} ${s.start.toStringAsFixed(1)}-${s.end.toStringAsFixed(1)}s] ${s.text}');
    }
    _say('(a2) cost: ~${seconds}s x \$${ApiPricing.transcriptionPricing[model]}/min = ${_usd(cost)}');

    expect(result.segments, isNotEmpty);
    expect(speakers.length, greaterThanOrEqualTo(2), reason: 'expected two voices, got $speakers');
    const expected = ['launch', 'pricing', 'seattle', 'supplier', 'friday', 'march'];
    final hits = expected.where(text.contains).toList();
    expect(hits.length, greaterThanOrEqualTo(4), reason: 'found only $hits in: ${result.fullText}');
  }, skip: _skipFor(deepgram: true), timeout: timeout);

  test('(b) the default summary model (Gemini 3.5 Flash Lite) parses into a StructuredSummary', () async {
    final t = transcriptOrScript();
    final segments = _toSegments(t.segments);
    // Exactly what BackgroundSummaryManager sends (Standard preset).
    final input = TranscriptContext.speakerLabeledText(segments) ?? t.fullText;
    final template = SummaryPromptBuilder.template(
      preset: SummaryPreset.standard,
      savedSummaryPrompt: SettingsState.defaultSummaryPrompt,
    );
    final sw = Stopwatch()..start();
    final result = await _api(
      'Summary',
      () => SummaryService().summarize(
        input,
        model: AppConstants.defaultSummaryModel,
        template: template,
        speakers: TranscriptContext.speakers(segments),
        keys: ProviderKeys(gemini: _geminiKey),
      ),
    );
    sw.stop();
    final s = result.summary;
    final cost = ApiPricing.calculateChatCost(flashLite, result.inputTokens, result.outputTokens);
    totalCost += cost;
    summaryPlain = s.toPlainText();

    _say('(b) ${sw.elapsedMilliseconds} ms, structured=${s.isStructured}');
    _say('    Overview: ${s.overview}');
    _say('    Key points (${s.points.length}): ${s.points}');
    _say('    Decisions (${s.decisions.length}): ${s.decisions}');
    _say('    Action items (${s.actions.length}): '
        '${s.actions.map((a) => '${a.owner ?? '-'}: ${a.text}').toList()}');
    _say('(b) usage: ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');

    expect(s.isStructured, isTrue, reason: 'raw reply: ${result.raw}');
    expect(s.overview, isNotEmpty);
    expect(s.points, isNotEmpty);
    expect(s.actions, isNotEmpty, reason: 'the meeting has clear action items');
    expect(result.inputTokens, greaterThan(0));
    expect(result.outputTokens, greaterThan(0));
    // Round-trips through what the database stores.
    expect(SummaryParser.fromStored(summaryJson: s.toJsonString()), s);
  }, skip: _skipFor(gemini: true), timeout: timeout);

  test('(c) chat answers from the transcript with citations', () async {
    final t = transcriptOrScript();
    final segments = _toSegments(t.segments);
    // Exactly what ChatViewModel.sendMessage sends.
    final citable = TranscriptContext.citable(segments);
    final context = citable.isEmpty ? t.fullText : citable.text;
    const question = 'What is the launch date and the agreed price, and who is booking the venue?';
    int? usageIn;
    int? usageOut;
    final sw = Stopwatch()..start();
    final raw = await _api(
      'Chat',
      () => ChatService()
          .sendMessageStream(
            question,
            context,
            const [],
            model: AppConstants.defaultChatModel,
            keys: ProviderKeys(gemini: _geminiKey),
            summary: summaryPlain,
            citations: !citable.isEmpty,
            onUsage: (i, o) {
              usageIn = i;
              usageOut = o;
            },
          )
          .join(),
    );
    sw.stop();
    final parsed = CitationParser.parse(raw);
    final sourceIds = [
      for (final h in parsed.handles) ?citable.segmentIdFor(h),
    ];
    final cost = ApiPricing.calculateChatCost(flashLite, usageIn ?? 0, usageOut ?? 0);
    totalCost += cost;

    _say('(c) ${sw.elapsedMilliseconds} ms. Q: $question');
    _say('    A: ${parsed.text}');
    _say('    citations: handles ${parsed.handles} -> segment ids $sourceIds '
        '(${sourceIds.map((id) => segments.firstWhere((s) => s.id == id).segmentText).toList()})');
    _say('(c) usage: $usageIn in / $usageOut out = ${_usd(cost)}');

    final answer = parsed.text.toLowerCase();
    expect(answer, isNotEmpty);
    expect(answer.contains('149') || answer.contains('forty'), isTrue, reason: parsed.text);
    expect(answer, contains('march'));
    expect(parsed.handles, isNotEmpty, reason: 'no citations in: $raw');
    expect(sourceIds.length, parsed.handles.length, reason: 'a cited handle does not exist');
    expect(usageIn, greaterThan(0), reason: 'stream usage (usageMetadata) not reported');
    expect(usageOut, greaterThan(0));
  }, skip: _skipFor(gemini: true), timeout: timeout);

  test('(d) tags are generated', () async {
    final t = transcriptOrScript();
    // Default settings, as tag_chips.dart runAutoTag calls it.
    const settings = SettingsState();
    final sw = Stopwatch()..start();
    final result = await _api(
      'Tags',
      () => TagService().suggestTags(
        t.fullText,
        model: settings.defaultTagModel,
        keys: ProviderKeys(gemini: _geminiKey),
        allowedTags: settings.configuredTags.isNotEmpty ? settings.configuredTags : null,
        customPrompt: settings.effectiveTagPrompt,
        allowAiSuggestedTags: settings.allowAiSuggestedTags,
      ),
    );
    sw.stop();
    final cost = ApiPricing.calculateChatCost(flashLite, result.inputTokens, result.outputTokens);
    totalCost += cost;
    _say('(d) ${sw.elapsedMilliseconds} ms, tags: ${result.tags}');
    _say('(d) usage: ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');

    expect(settings.defaultTagModel, flashLite);
    expect(result.tags, isNotEmpty);
    expect(result.tags.every((t) => t == t.toLowerCase() && t.isNotEmpty), isTrue);
  }, skip: _skipFor(gemini: true), timeout: timeout);

  group('(e) KeyVerifier', () {
    test('accepts the Deepgram key', () async {
      final r = await KeyVerifier().verify(ApiProvider.deepgram, _deepgramKey);
      _say('(e) Deepgram: ${r.status.name} HTTP ${r.statusCode} "${r.message}"'
          '${r.serverMessage == null ? '' : ' server: ${r.serverMessage}'}');
      expect(r.status, KeyCheckStatus.ok);
    }, skip: _skipFor(deepgram: true), timeout: timeout);

    test('rejects a made-up Deepgram key', () async {
      final r = await KeyVerifier().verify(ApiProvider.deepgram, 'holo-live-not-a-real-deepgram-key-0000');
      _say('(e) Deepgram bad key: ${r.status.name} HTTP ${r.statusCode}');
      expect(r.status, KeyCheckStatus.invalid);
    }, skip: _skipFor(deepgram: true), timeout: timeout);

    test('accepts the Meta key', () async {
      final r = await KeyVerifier().verify(ApiProvider.meta, _metaKey);
      _say('(e) Meta: ${r.status.name} HTTP ${r.statusCode} "${r.message}"'
          '${r.serverMessage == null ? '' : ' server: ${r.serverMessage}'}');
      expect(r.status, KeyCheckStatus.ok);
    }, skip: _skipFor(meta: true), timeout: timeout);

    test('accepts the OpenAI key', () async {
      final r = await KeyVerifier().verify(ApiProvider.openai, _openaiKey);
      _say('(e) OpenAI: ${r.status.name} HTTP ${r.statusCode} "${r.message}"'
          '${r.serverMessage == null ? '' : ' server: ${r.serverMessage}'}');
      expect(r.status, KeyCheckStatus.ok);
    }, skip: _skipFor(openai: true), timeout: timeout);
  });

  // AWS Bedrock with a real key and the cheapest built-in, Claude Haiku
  // 5.5 (also the model KeyVerifier uses). (f1) finds the region: the app's
  // default first, then each region the Settings picker offers, stopping at
  // the first that accepts. (f2)–(f4) run in that region.
  group('(f) Bedrock · Claude Haiku 5.5', () {
    const haiku = 'global.anthropic.claude-haiku-5-5';
    String? region;
    ProviderKeys keys() => ProviderKeys(bedrock: _bedrockKey, bedrockRegion: region);
    String? needRegion() => region == null ? 'no Bedrock region accepted the key in (f1)' : null;

    test('(f1) KeyVerifier accepts the key, and which region works', () async {
      expect(KeyVerifier.bedrockCheckModel, haiku);
      expect(ApiPricing.getProvider(haiku), 'bedrock');
      final order = [
        ApiConfig.defaultBedrockRegion,
        ...ApiConfig.bedrockRegions.where((r) => r != ApiConfig.defaultBedrockRegion),
      ];
      for (final r in order) {
        final res = await KeyVerifier().verify(ApiProvider.bedrock, _bedrockKey, region: r);
        _say('(f1) $r: ${res.status.name} HTTP ${res.statusCode} "${res.message}"'
            '${res.serverMessage == null ? '' : ' | AWS: ${res.serverMessage}'}');
        // Haiku 5.5 bills about 1 token in and 1 out per check.
        totalCost += ApiPricing.calculateChatCost(haiku, 20, 5);
        if (res.status == KeyCheckStatus.ok) {
          region = r;
          break;
        }
        if (res.status == KeyCheckStatus.invalid) break; // a bad key is bad everywhere
      }
      _say('(f1) region used for (f2)-(f4): ${region ?? 'none'}');
      expect(region, isNotNull, reason: 'no region accepted the key');
    }, skip: _skipFor(bedrock: true), timeout: timeout);

    test('(f2) summary parses into a StructuredSummary', () async {
      final skip = needRegion();
      if (skip != null) return markTestSkipped(skip);
      final t = transcriptOrScript();
      final segments = _toSegments(t.segments);
      final input = TranscriptContext.speakerLabeledText(segments) ?? t.fullText;
      final template = SummaryPromptBuilder.template(
        preset: SummaryPreset.standard,
        savedSummaryPrompt: SettingsState.defaultSummaryPrompt,
      );
      final sw = Stopwatch()..start();
      final result = await _api(
        'Bedrock summary',
        () => SummaryService().summarize(
          input,
          model: haiku,
          template: template,
          speakers: TranscriptContext.speakers(segments),
          keys: keys(),
        ),
      );
      sw.stop();
      final s = result.summary;
      final cost = ApiPricing.calculateChatCost(haiku, result.inputTokens, result.outputTokens);
      totalCost += cost;
      _say('(f2) ${sw.elapsedMilliseconds} ms, structured=${s.isStructured}');
      _say('    Overview: ${s.overview}');
      _say('    Key points ${s.points.length}, decisions ${s.decisions.length}, actions: '
          '${s.actions.map((a) => '${a.owner ?? '-'}: ${a.text}').toList()}');
      _say('(f2) usage: ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');

      expect(s.isStructured, isTrue, reason: 'raw reply: ${result.raw}');
      expect(s.overview, isNotEmpty);
      expect(s.points, isNotEmpty);
      expect(s.actions, isNotEmpty);
      expect(result.inputTokens, greaterThan(0));
      expect(result.outputTokens, greaterThan(0));
    }, skip: _skipFor(bedrock: true), timeout: timeout);

    test('(f3) one streamed chat turn (converse-stream) with citations and usage', () async {
      final skip = needRegion();
      if (skip != null) return markTestSkipped(skip);
      final t = transcriptOrScript();
      final segments = _toSegments(t.segments);
      final citable = TranscriptContext.citable(segments);
      final context = citable.isEmpty ? t.fullText : citable.text;
      const question = 'What is the launch date and the agreed price, and who is booking the venue?';
      int? usageIn;
      int? usageOut;
      var chunks = 0;
      final sw = Stopwatch()..start();
      final raw = await _api(
        'Bedrock chat',
        () => ChatService()
            .sendMessageStream(
              question,
              context,
              const [],
              model: haiku,
              keys: keys(),
              citations: !citable.isEmpty,
              onUsage: (i, o) {
                usageIn = i;
                usageOut = o;
              },
            )
            .map((c) {
              chunks++;
              return c;
            })
            .join(),
      );
      sw.stop();
      final parsed = CitationParser.parse(raw);
      final sourceIds = [for (final h in parsed.handles) ?citable.segmentIdFor(h)];
      final cost = ApiPricing.calculateChatCost(haiku, usageIn ?? 0, usageOut ?? 0);
      totalCost += cost;
      _say('(f3) ${sw.elapsedMilliseconds} ms, $chunks stream chunks. A: ${parsed.text}');
      _say('    citations: handles ${parsed.handles} -> segment ids $sourceIds');
      _say('(f3) usage: $usageIn in / $usageOut out = ${_usd(cost)}');

      final answer = parsed.text.toLowerCase();
      expect(answer, isNotEmpty);
      expect(answer.contains('149') || answer.contains('forty'), isTrue, reason: parsed.text);
      expect(answer, contains('march'));
      expect(chunks, greaterThan(1), reason: 'the answer should arrive as several deltas');
      expect(sourceIds.length, parsed.handles.length, reason: 'a cited handle does not exist');
      expect(usageIn, greaterThan(0), reason: 'metadata event usage not reported');
      expect(usageOut, greaterThan(0));
    }, skip: _skipFor(bedrock: true), timeout: timeout);

    test('(f4) auto-tags', () async {
      final skip = needRegion();
      if (skip != null) return markTestSkipped(skip);
      final t = transcriptOrScript();
      const settings = SettingsState();
      final sw = Stopwatch()..start();
      final result = await _api(
        'Bedrock tags',
        () => TagService().suggestTags(
          t.fullText,
          model: haiku,
          keys: keys(),
          allowedTags: settings.configuredTags.isNotEmpty ? settings.configuredTags : null,
          customPrompt: settings.effectiveTagPrompt,
          allowAiSuggestedTags: settings.allowAiSuggestedTags,
        ),
      );
      sw.stop();
      final cost = ApiPricing.calculateChatCost(haiku, result.inputTokens, result.outputTokens);
      totalCost += cost;
      _say('(f4) ${sw.elapsedMilliseconds} ms, tags: ${result.tags}');
      _say('(f4) usage: ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');
      expect(result.tags, isNotEmpty);
      expect(result.tags.every((t) => t == t.toLowerCase() && t.isNotEmpty), isTrue);
    }, skip: _skipFor(bedrock: true), timeout: timeout);
  });

  // Anthropic's own API (not Bedrock) with CLAUDE_API_KEY and the cheapest
  // Claude, Haiku 5.5: the key check, a summary, one streamed chat turn and
  // tags. Haiku 5.5 takes no server-side fallback, so none is sent.
  group('(g) Anthropic · Claude Haiku 5.5', () {
    const haiku = AppConstants.anthropicHaiku;
    ProviderKeys keys() => ProviderKeys(anthropic: _anthropicKey);
    var keyOk = false;
    String? needKey() => keyOk ? null : 'the Anthropic key check in (g1) did not pass';

    test('(g1) KeyVerifier accepts the key (GET /v1/models, free)', () async {
      expect(ApiPricing.getProvider(haiku), 'anthropic');
      expect(ChatService.providerOf(haiku), ApiProvider.anthropic);
      final r = await KeyVerifier().verify(ApiProvider.anthropic, _anthropicKey);
      _say('(g1) Anthropic: ${r.status.name} HTTP ${r.statusCode} "${r.message}"'
          '${r.serverMessage == null ? '' : ' server: ${r.serverMessage}'}');
      expect(r.status, KeyCheckStatus.ok);
      keyOk = true;
    }, skip: _skipFor(anthropic: true), timeout: timeout);

    test('(g2) summary parses into a StructuredSummary', () async {
      final skip = needKey();
      if (skip != null) return markTestSkipped(skip);
      final t = transcriptOrScript();
      final segments = _toSegments(t.segments);
      final input = TranscriptContext.speakerLabeledText(segments) ?? t.fullText;
      final template = SummaryPromptBuilder.template(
        preset: SummaryPreset.standard,
        savedSummaryPrompt: SettingsState.defaultSummaryPrompt,
      );
      final sw = Stopwatch()..start();
      final result = await _api(
        'Anthropic summary',
        () => SummaryService().summarize(
          input,
          model: haiku,
          template: template,
          speakers: TranscriptContext.speakers(segments),
          keys: keys(),
        ),
      );
      sw.stop();
      final s = result.summary;
      final cost = ApiPricing.calculateChatCost(haiku, result.inputTokens, result.outputTokens);
      totalCost += cost;
      _say('(g2) ${sw.elapsedMilliseconds} ms, structured=${s.isStructured}');
      _say('    Overview: ${s.overview}');
      _say('    Key points ${s.points.length}, decisions ${s.decisions.length}, actions: '
          '${s.actions.map((a) => '${a.owner ?? '-'}: ${a.text}').toList()}');
      _say('(g2) usage: ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');

      expect(s.isStructured, isTrue, reason: 'raw reply: ${result.raw}');
      expect(s.overview, isNotEmpty);
      expect(s.points, isNotEmpty);
      expect(s.actions, isNotEmpty);
      expect(result.inputTokens, greaterThan(0));
      expect(result.outputTokens, greaterThan(0));
    }, skip: _skipFor(anthropic: true), timeout: timeout);

    test('(g3) one streamed chat turn (SSE) with citations and usage', () async {
      final skip = needKey();
      if (skip != null) return markTestSkipped(skip);
      final t = transcriptOrScript();
      final segments = _toSegments(t.segments);
      final citable = TranscriptContext.citable(segments);
      final context = citable.isEmpty ? t.fullText : citable.text;
      const question = 'What is the launch date and the agreed price, and who is booking the venue?';
      int? usageIn;
      int? usageOut;
      var chunks = 0;
      final sw = Stopwatch()..start();
      final raw = await _api(
        'Anthropic chat',
        () => ChatService()
            .sendMessageStream(
              question,
              context,
              const [],
              model: haiku,
              keys: keys(),
              citations: !citable.isEmpty,
              onUsage: (i, o) {
                usageIn = i;
                usageOut = o;
              },
            )
            .map((c) {
              chunks++;
              return c;
            })
            .join(),
      );
      sw.stop();
      final parsed = CitationParser.parse(raw);
      final sourceIds = [for (final h in parsed.handles) ?citable.segmentIdFor(h)];
      final cost = ApiPricing.calculateChatCost(haiku, usageIn ?? 0, usageOut ?? 0);
      totalCost += cost;
      _say('(g3) ${sw.elapsedMilliseconds} ms, $chunks stream chunks. A: ${parsed.text}');
      _say('    citations: handles ${parsed.handles} -> segment ids $sourceIds');
      _say('(g3) usage: $usageIn in / $usageOut out = ${_usd(cost)}');

      final answer = parsed.text.toLowerCase();
      expect(answer, isNotEmpty);
      expect(answer.contains('149') || answer.contains('forty'), isTrue, reason: parsed.text);
      expect(answer, contains('march'));
      expect(chunks, greaterThan(1), reason: 'the answer should arrive as several deltas');
      expect(sourceIds.length, parsed.handles.length, reason: 'a cited handle does not exist');
      expect(usageIn, greaterThan(0), reason: 'message_start usage not reported');
      expect(usageOut, greaterThan(0));
    }, skip: _skipFor(anthropic: true), timeout: timeout);

    test('(g4) auto-tags', () async {
      final skip = needKey();
      if (skip != null) return markTestSkipped(skip);
      final t = transcriptOrScript();
      const settings = SettingsState();
      final sw = Stopwatch()..start();
      final result = await _api(
        'Anthropic tags',
        () => TagService().suggestTags(
          t.fullText,
          model: haiku,
          keys: keys(),
          allowedTags: settings.configuredTags.isNotEmpty ? settings.configuredTags : null,
          customPrompt: settings.effectiveTagPrompt,
          allowAiSuggestedTags: settings.allowAiSuggestedTags,
        ),
      );
      sw.stop();
      final cost = ApiPricing.calculateChatCost(haiku, result.inputTokens, result.outputTokens);
      totalCost += cost;
      _say('(g4) ${sw.elapsedMilliseconds} ms, tags: ${result.tags}');
      _say('(g4) usage: ${result.inputTokens} in / ${result.outputTokens} out = ${_usd(cost)}');
      expect(result.tags, isNotEmpty);
      expect(result.tags.every((t) => t == t.toLowerCase() && t.isNotEmpty), isTrue);
    }, skip: _skipFor(anthropic: true), timeout: timeout);
  });

  // The other text providers, each once whole (sendMessage) and once
  // streamed (sendMessageStream) through ChatService → ProviderRegistry:
  // OpenAI (gpt-6-luna), OpenRouter (DeepSeek) and an OpenAI-compatible
  // custom model on Groq, signed with its own key.
  group('(h) text providers through ChatService', () {
    // A model Groq lists at GET /openai/v1/models (2026-11-21). Saved
    // without prices, as a user may: its cost reads "Cost unknown".
    const groq = CustomModel(
      id: 'openai/gpt-oss-20b',
      displayName: 'gpt-oss 20B on Groq',
      inputPricePerMillion: 0,
      outputPricePerMillion: 0,
      provider: CustomModel.providerOpenAiCompatible,
      baseUrl: 'https://api.groq.com/openai/v1',
      priced: false,
    );
    const question = 'What is the launch date and the agreed price?';

    Future<void> both(String label, String model, ProviderKeys keys, {bool streamUsage = true}) async {
      final t = transcriptOrScript();
      final segments = _toSegments(t.segments);
      final citable = TranscriptContext.citable(segments);
      final context = citable.isEmpty ? t.fullText : citable.text;

      final whole = await _api('$label send', () => ChatService().sendMessage(question, context, const [],
          model: model, keys: keys, citations: !citable.isEmpty));
      final wholeCost = ApiPricing.calculateChatCost(whole.billedModel, whole.inputTokens, whole.outputTokens);
      totalCost += wholeCost;
      _say('$label send: ${CitationParser.strip(whole.text)}');
      _say('$label send usage: ${whole.inputTokens} in / ${whole.outputTokens} out = ${_usd(wholeCost)}');

      int? usageIn;
      int? usageOut;
      var chunks = 0;
      final raw = await _api(
        '$label stream',
        () => ChatService()
            .sendMessageStream(question, context, const [],
                model: model,
                keys: keys,
                citations: !citable.isEmpty,
                onUsage: (i, o) {
                  usageIn = i;
                  usageOut = o;
                })
            .map((c) {
              chunks++;
              return c;
            })
            .join(),
      );
      final streamCost = ApiPricing.calculateChatCost(model, usageIn ?? 0, usageOut ?? 0);
      totalCost += streamCost;
      _say('$label stream ($chunks chunks): ${CitationParser.strip(raw)}');
      _say('$label stream usage: $usageIn in / $usageOut out = ${_usd(streamCost)}');

      for (final answer in [whole.text, raw]) {
        final a = answer.toLowerCase();
        expect(a, contains('march'), reason: answer);
        expect(a.contains('149') || a.contains('forty'), isTrue, reason: answer);
      }
      expect(whole.inputTokens, greaterThan(0));
      expect(whole.outputTokens, greaterThan(0));
      expect(whole.billedModel, model);
      if (streamUsage) expect(usageIn, greaterThan(0), reason: 'stream usage not reported');
    }

    test('(h1) OpenAI gpt-6-luna', () => both('(h1) OpenAI', luna, ProviderKeys(openai: _openaiKey)),
        skip: _skipFor(openai: true), timeout: timeout);

    test('(h2) OpenRouter DeepSeek', () async {
      expect(ChatService.providerOf(AppConstants.openRouterDeepSeek), ApiProvider.openrouter);
      await both('(h2) OpenRouter', AppConstants.openRouterDeepSeek, ProviderKeys(openrouter: _openrouterKey));
    }, skip: _skipFor(openrouter: true), timeout: timeout);

    test('(h3) OpenAI-compatible custom model (Groq) with its own key', () async {
      CustomModelStore.setForTest(const [groq]);
      CustomModelKeys.setForTest({groq.baseUrl!: _groqKey});
      addTearDown(() {
        CustomModelStore.setForTest(const []);
        CustomModelKeys.setForTest(const {});
      });
      expect(ChatService.providerOf(groq.id), ApiProvider.openaiCompatible);
      // No provider key at all: the model's own key signs the request.
      await both('(h3) Groq', groq.id, ProviderKeys.none, streamUsage: false);
    }, skip: _skipFor(groq: true), timeout: timeout);
  });
}
