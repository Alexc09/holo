import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:holo/core/api/anthropic_client.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/gist_style.dart';
import 'package:holo/core/utils/markdown_text.dart';
import 'package:holo/core/utils/script_hint.dart';
import 'package:holo/core/utils/transcript_context.dart';
import 'package:holo/features/chat/services/chat_service.dart';

/// How a summary should read. The tray offers these four; edits to the
/// instructions in the tray apply to that recording only (D-R2).
enum SummaryPreset {
  standard(
    label: 'Standard',
    help: 'Overview, key points, decisions and action items',
    outputFactor: 1,
    // Standard uses the Settings › Prompts summary prompt (see SummaryPromptParts).
    instructions: null,
  ),
  brief(
    label: 'Brief',
    help: 'Three lines and the action items',
    outputFactor: 0.7,
    instructions:
        'Three lines on what this was about, then the action items with their owners.',
  ),
  detailed(
    label: 'Detailed',
    help: 'Longer key points with quotes',
    outputFactor: 1.5,
    instructions:
        'A full overview, then longer key points with short quotes and their times, '
        'the decisions and the action items.',
  ),
  minutes(
    label: 'Meeting minutes',
    help: 'Attendees, decisions, owners and dates',
    outputFactor: 1.25,
    instructions:
        'Meeting minutes: who attended, each topic discussed, the decisions, '
        'and action items with owners and dates.',
  );

  const SummaryPreset({
    required this.label,
    required this.help,
    required this.outputFactor,
    required this.instructions,
  });

  final String label;
  final String help;

  /// Multiplier on the Standard output length, for the cost estimate.
  final double outputFactor;

  /// Preset instructions, or null for Standard (which uses the saved prompt).
  final String? instructions;

  /// Stored id (`transcripts.summaryPreset`).
  String get id => name;

  static SummaryPreset fromId(String? id) =>
      SummaryPreset.values.firstWhere((p) => p.id == id, orElse: () => SummaryPreset.standard);

  /// The instructions the tray shows for this preset: for Standard, the
  /// instruction part of the user's saved summary prompt (the whole prompt
  /// when it can't be split, see [SummaryPromptParts]); the preset text
  /// otherwise.
  String instructionsFor(String savedSummaryPrompt) =>
      instructions ?? SummaryPromptParts.split(savedSummaryPrompt).instructions;
}

/// The saved Settings summary prompt cut into the framing holo keeps
/// (intro, `Speakers: {{speakers}}`, `Transcript: {{transcript}}`) and the
/// instructions the Summarize tray shows and edits. `prefix + instructions +
/// suffix` is always exactly the saved prompt, so nothing the user wrote is
/// lost and an untouched prompt is sent unchanged.
///
/// Split on blank lines: leading paragraphs that hold a `{{…}}` token (or
/// are [defaultIntro]) are the prefix, trailing ones with a token are the
/// suffix. When what's left is empty or still has a token, the prompt can't
/// be split cleanly and [instructions] is the whole prompt.
class SummaryPromptParts {
  final String prefix;
  final String instructions;
  final String suffix;

  const SummaryPromptParts._(this.prefix, this.instructions, this.suffix);

  /// First line of `SettingsState.defaultSummaryPrompt`.
  static const defaultIntro = 'You are summarizing a recorded conversation.';

  static final _token = RegExp(r'\{\{\s*\w+\s*\}\}');
  static final _paragraphBreak = RegExp(r'\n[ \t]*\n');

  /// Whether [text] holds a `{{…}}` placeholder.
  static bool hasPlaceholder(String text) => _token.hasMatch(text);

  /// True when the prompt had framing around the instructions.
  bool get isSplit => prefix.isNotEmpty || suffix.isNotEmpty;

  /// The prompt with [newInstructions] in place of the instructions.
  String withInstructions(String newInstructions) => '$prefix$newInstructions$suffix';

  static SummaryPromptParts split(String saved) {
    final whole = SummaryPromptParts._('', saved, '');
    final breaks = _paragraphBreak.allMatches(saved).toList();
    final starts = [0, ...breaks.map((m) => m.end)];
    final ends = [...breaks.map((m) => m.start), saved.length];
    String para(int i) => saved.substring(starts[i], ends[i]).trim();
    bool isFraming(int i, {required bool leading}) {
      final t = para(i);
      return t.isEmpty || hasPlaceholder(t) || (leading && t == defaultIntro);
    }

    var lo = 0;
    while (lo < starts.length && isFraming(lo, leading: true)) {
      lo++;
    }
    var hi = starts.length;
    while (hi > lo && isFraming(hi - 1, leading: false)) {
      hi--;
    }
    if (lo >= hi) return whole;
    for (var i = lo; i < hi; i++) {
      if (hasPlaceholder(para(i))) return whole;
    }

    var a = starts[lo];
    var b = ends[hi - 1];
    while (a < b && saved[a].trim().isEmpty) {
      a++;
    }
    while (b > a && saved[b - 1].trim().isEmpty) {
      b--;
    }
    if (a >= b) return whole;
    return SummaryPromptParts._(saved.substring(0, a), saved.substring(a, b), saved.substring(b));
  }
}

/// One action item. [owner] is a speaker name as written in the transcript
/// (or null when the model gave none); the UI matches it against the speaker
/// labels to draw an avatar.
class SummaryAction {
  final String? owner;
  final String text;

  const SummaryAction({this.owner, required this.text});

  Map<String, dynamic> toJson() => {'owner': owner, 'text': text};

  static SummaryAction? fromJson(Object? json) {
    if (json is String) {
      final t = json.trim();
      return t.isEmpty ? null : SummaryAction(text: t);
    }
    if (json is! Map) return null;
    final text = _str(json['text']) ?? _str(json['task']) ?? _str(json['item']);
    if (text == null) return null;
    final owner = _str(json['owner']) ?? _str(json['who']) ?? _str(json['assignee']);
    return SummaryAction(owner: owner, text: text);
  }

  @override
  bool operator ==(Object other) =>
      other is SummaryAction && other.owner == owner && other.text == text;

  @override
  int get hashCode => Object.hash(owner, text);
}

/// A summary in sections. Legacy plain-text summaries (written before the
/// redesign, or by a model that ignored the output contract) load with
/// [isStructured] false and the whole text in [overview].
class StructuredSummary {
  final String overview;
  final List<String> points;
  final List<String> decisions;
  final List<SummaryAction> actions;
  final bool isStructured;

  /// The model's one-line gist from a fresh reply (1.1.3), saved to
  /// `transcripts.gist`, never shown in the summary. Not part of [toJson],
  /// [toPlainText] or equality; null when the reply had none.
  final String? gist;

  const StructuredSummary({
    required this.overview,
    this.points = const [],
    this.decisions = const [],
    this.actions = const [],
    this.isStructured = true,
    this.gist,
  });

  /// A plain paragraph shown as the overview only.
  const StructuredSummary.legacy(String text)
      : overview = text,
        points = const [],
        decisions = const [],
        actions = const [],
        isStructured = false,
        gist = null;

  bool get isEmpty =>
      overview.trim().isEmpty && points.isEmpty && decisions.isEmpty && actions.isEmpty;

  /// First line of the overview as plain text, for the Home row: no
  /// markdown symbols, and not a lone "# Overview" heading (Q3 #5).
  String get firstLine => firstPlainLine(overview);

  Map<String, dynamic> toJson() => {
        'v': 1,
        'overview': overview,
        'points': points,
        'decisions': decisions,
        'actions': actions.map((a) => a.toJson()).toList(),
      };

  String toJsonString() => jsonEncode(toJson());

  /// Text for Copy, export and the `transcripts.summary` column.
  String toPlainText() {
    if (!isStructured) return overview;
    final b = StringBuffer();
    if (overview.trim().isNotEmpty) b.writeln(overview.trim());
    void section(String title, Iterable<String> lines) {
      if (lines.isEmpty) return;
      if (b.isNotEmpty) b.writeln();
      b.writeln(title);
      for (final l in lines) {
        b.writeln('• $l');
      }
    }
    section('Key points', points);
    section('Decisions', decisions);
    section('Action items',
        actions.map((a) => a.owner == null || a.owner!.isEmpty ? a.text : '${a.owner}: ${a.text}'));
    return b.toString().trimRight();
  }

  @override
  bool operator ==(Object other) =>
      other is StructuredSummary &&
      other.overview == overview &&
      _listEq(other.points, points) &&
      _listEq(other.decisions, decisions) &&
      _listEq(other.actions, actions) &&
      other.isStructured == isStructured;

  @override
  int get hashCode => Object.hash(overview, points.length, decisions.length, actions.length);

  static bool _listEq<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Turns model output (or stored data) into a [StructuredSummary].
class SummaryParser {
  SummaryParser._();

  /// Parses a model reply. Tries, in order: a JSON object (possibly inside a
  /// code fence or surrounded by prose), markdown-style headings, and finally
  /// the whole text as a legacy overview. Returns null for an empty reply.
  static StructuredSummary? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final fromJson = _parseJson(text);
    if (fromJson != null && !fromJson.isEmpty) return fromJson;

    final fromHeadings = _parseHeadings(text);
    if (fromHeadings != null) return fromHeadings;

    return StructuredSummary.legacy(text);
  }

  /// Loads what the database holds: the JSON column when present, else the
  /// plain-text column as a legacy overview. Null when there is no summary.
  static StructuredSummary? fromStored({String? summaryJson, String? summaryText}) {
    if (summaryJson != null && summaryJson.trim().isNotEmpty) {
      final parsed = _parseJson(summaryJson.trim());
      if (parsed != null) return parsed;
    }
    if (summaryText != null && summaryText.trim().isNotEmpty) {
      return StructuredSummary.legacy(summaryText.trim());
    }
    return null;
  }

  static StructuredSummary? _parseJson(String text) {
    var candidate = text;
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false).firstMatch(text);
    if (fence != null) candidate = fence.group(1)!.trim();

    final start = candidate.indexOf('{');
    final end = candidate.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    candidate = candidate.substring(start, end + 1);

    Object? decoded;
    try {
      decoded = jsonDecode(candidate);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;

    final overview = _str(decoded['overview']) ?? _str(decoded['summary']) ?? '';
    final points = _strList(decoded['points'] ?? decoded['key_points'] ?? decoded['keyPoints']);
    final decisions = _strList(decoded['decisions']);
    final actionsRaw = decoded['actions'] ?? decoded['action_items'] ?? decoded['actionItems'];
    final actions = <SummaryAction>[];
    if (actionsRaw is List) {
      for (final a in actionsRaw) {
        final action = SummaryAction.fromJson(a);
        if (action != null) actions.add(action);
      }
    }
    if (overview.isEmpty && points.isEmpty && decisions.isEmpty && actions.isEmpty) return null;
    return StructuredSummary(
      overview: overview,
      points: points,
      decisions: decisions,
      actions: actions,
      gist: _str(decoded['gist']),
    );
  }

  static final _headingLine = RegExp(
    r'^\s*(?:#{1,4}\s*|\*\*)?\s*(overview|summary|key\s*points|main\s*points|highlights|decisions|action\s*items|actions|next\s*steps|to-?dos?)\s*:?\s*(?:\*\*)?\s*:?\s*$',
    caseSensitive: false,
  );
  static final _bullet = RegExp(r'^\s*(?:[-*•]|\d+[.)])\s+');
  static final _ownerPrefix = RegExp(r'^\s*\*{0,2}([^:*]{1,40}?)\*{0,2}\s*:\s*(.+)$');

  static StructuredSummary? _parseHeadings(String text) {
    final lines = text.split('\n');
    String? section;
    final overview = <String>[];
    final points = <String>[];
    final decisions = <String>[];
    final actions = <SummaryAction>[];
    var headings = 0;

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      final h = _headingLine.firstMatch(line);
      if (h != null) {
        headings++;
        final name = h.group(1)!.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
        section = switch (name) {
          'overview' || 'summary' => 'overview',
          'key points' || 'main points' || 'highlights' => 'points',
          'decisions' => 'decisions',
          _ => 'actions',
        };
        continue;
      }
      final content = line.replaceFirst(_bullet, '').trim();
      if (content.isEmpty) continue;
      switch (section) {
        case 'points':
          points.add(content);
        case 'decisions':
          decisions.add(content);
        case 'actions':
          final m = _ownerPrefix.firstMatch(content);
          actions.add(m != null
              ? SummaryAction(owner: m.group(1)!.trim(), text: m.group(2)!.trim())
              : SummaryAction(text: content));
        default:
          overview.add(content);
      }
    }

    // One heading (e.g. a lone "Summary") is just a title; need real sections.
    if (headings < 2 || (points.isEmpty && decisions.isEmpty && actions.isEmpty)) return null;
    return StructuredSummary(
      overview: overview.join(' ').trim(),
      points: points,
      decisions: decisions,
      actions: actions,
    );
  }

  static List<String> _strList(Object? value) {
    if (value is! List) return const [];
    return value.map(_str).whereType<String>().toList();
  }
}

String? _str(Object? v) {
  if (v == null) return null;
  final s = v is String ? v : v.toString();
  final t = s.trim();
  return t.isEmpty ? null : t;
}

/// Assembles the message sent to the model: the user's (or preset's)
/// instructions with `{{transcript}}` / `{{speakers}}` filled in, then the
/// app's fixed output contract so custom prompts can't break the parser.
class SummaryPromptBuilder {
  SummaryPromptBuilder._();

  static const transcriptPlaceholder = '{{transcript}}';
  static const speakersPlaceholder = '{{speakers}}';

  /// Appended after the user's instructions. Says it overrides earlier
  /// formatting instructions because v1's default prompt asked for "no
  /// headings, no markdown".
  static const outputContract = '$_contractBase\n$_sameLanguageRule';

  /// The contract for a run: [outputContract], or, with a Summary language
  /// picked (`summaryLanguageForPrompt`), the same shape ending in "Write
  /// every value … in [language]." instead of the same-language rule.
  static String contractFor(String? language) =>
      language == null ? outputContract : '$_contractBase\n${pickedLanguageRule(language)}';

  /// The last line of the contract when a Summary language is picked.
  static String pickedLanguageRule(String language) =>
      'Only the key names are fixed: keep them exactly as shown, in English. Write every value (the overview, '
      'the points, the decisions, the action items\' text and the gist) in $language.';

  static const _contractBase =
      'Output format (this overrides any earlier formatting instruction): reply with one JSON object '
      'and nothing else — no markdown, no code fence, no text before or after it. Shape:\n'
      '{"overview": "<1–3 sentences>", "points": ["<key point>", ...], '
      '"decisions": ["<decision>", ...], "actions": [{"owner": "<speaker name or null>", "text": "<what to do>"}, ...], '
      '"gist": "<one sentence>"}\n'
      'Use the speakers\' names exactly as they appear in the transcript. Leave a list empty rather than inventing content.\n'
      'The "gist" is $kGistStyle.';

  static const _sameLanguageRule =
      'Only the key names are fixed: keep them exactly as shown, in English. Write every value (the overview, '
      'the points, the decisions, the action items\' text and the gist) in the same language as the transcript; '
      'if the transcript mixes languages, use the one most of the talking is in. '
      'Use ONE language for every value, including the action items and the gist.';

  /// The template to run with:
  /// - no tray edit: the preset's text, or (Standard) the whole saved
  ///   summary prompt, exactly as stored;
  /// - a tray edit on Standard: the saved prompt's framing around the edited
  ///   instructions ([SummaryPromptParts]); an edit that brings its own
  ///   `{{…}}` placeholder is used as the whole template;
  /// - a tray edit on another preset: the edit.
  static String template({
    required SummaryPreset preset,
    required String savedSummaryPrompt,
    String? override,
  }) {
    final o = override?.trim();
    if (o == null || o.isEmpty) return preset.instructions ?? savedSummaryPrompt;
    if (preset.instructions != null || SummaryPromptParts.hasPlaceholder(o)) return o;
    return SummaryPromptParts.split(savedSummaryPrompt).withInstructions(o);
  }

  /// What `{{speakers}}` becomes: "Hannah, Marcus", or "unknown" with none.
  static String speakerLine(List<String> speakers) => speakers.isEmpty ? 'unknown' : speakers.join(', ');

  /// Fills the template and appends the contract. When the template has no
  /// `{{transcript}}`, the transcript is appended; when it has no
  /// `{{speakers}}`, the speaker list is added (holo "adds the transcript
  /// and each speaker's name for you").
  ///
  /// [unnamedSpeakers] ("Speaker B") get a line before the contract telling
  /// the model not to name them; with none the message is unchanged.
  static String build({
    required String template,
    required String transcript,
    required List<String> speakers,
    List<String> unnamedSpeakers = const [],
    String? language,
  }) {
    final speakerLine = SummaryPromptBuilder.speakerLine(speakers);
    var body = template.replaceAll(speakersPlaceholder, speakerLine);
    final hadSpeakers = template.contains(speakersPlaceholder);
    final hadTranscript = template.contains(transcriptPlaceholder);

    final b = StringBuffer();
    if (hadTranscript) {
      b.write(body.replaceAll(transcriptPlaceholder, transcript));
    } else {
      b.write(body);
      if (!hadSpeakers) b.write('\n\nSpeakers: $speakerLine');
      b.write('\n\nTranscript:\n$transcript');
    }
    final note = TranscriptContext.unnamedSpeakerNote(unnamedSpeakers);
    if (note.isNotEmpty) b.write('\n\n$note');
    b.write('\n\n${contractFor(language)}');
    // Last, so it is the final word on language: the transcript's script,
    // named when a non-Latin one dominates (Flash-Lite answered Chinese in
    // English without it). A picked Summary language replaces it.
    final hint = language == null ? transcriptLanguageHint(transcript) : null;
    if (hint != null) b.write('\n$hint');
    return b.toString();
  }
}

/// QA-113 r3/r4: on a recording about half English and half Chinese, Gemini
/// 3.5 Flash-Lite wrote the overview, points and decisions in one language
/// and the action items and gist in the other, whatever the contract said.
/// So a parsed summary is checked on the phone with the script_hint
/// detectors, and when an action item or the gist is clearly in another
/// language, ONE more call rewrites just those ([SummaryService.summarize]).
class SummaryLanguageRepair {
  SummaryLanguageRepair._();

  /// A value with fewer word-like units (a name, a number, "OK") is never
  /// called mismatched.
  static const minUnits = 4;

  /// Function words a Latin-script value needs before its language counts.
  static const minHits = 3;

  /// What to rewrite in [s], or null when nothing clearly differs: the
  /// target [language] (the picked Summary language, else the language of the
  /// overview, points and decisions; null there means no repair), the
  /// indexes of the mismatched action items, and whether the gist is.
  /// [names] (the speakers) and the action owners are ignored when placing a
  /// value, so "Speaker A與Speaker B協調展會事宜" reads as Chinese.
  static ({String language, List<int> actions, bool gist})? plan(
    StructuredSummary s, {
    String? language,
    List<String> names = const [],
  }) {
    if (!s.isStructured) return null;
    final ignore = {
      ...names,
      for (final a in s.actions)
        if (a.owner != null) a.owner!,
    }.where((n) => n.trim().isNotEmpty);
    String strip(String text) => ignore.fold(text, (t, n) => t.replaceAll(n, ' '));

    final target = language ?? mainLanguage(strip([s.overview, ...s.points, ...s.decisions].join('\n')));
    if (target == null) return null;
    final want = _detectorName(target);
    bool differs(String text) {
      final t = strip(text);
      if (wordUnits(t) < minUnits) return false;
      final lang = mainLanguage(t, minHits: minHits);
      return lang != null && !_same(lang, want);
    }

    final actions = [
      for (var i = 0; i < s.actions.length; i++)
        if (differs(s.actions[i].text)) i,
    ];
    final gist = s.gist != null && differs(s.gist!);
    return actions.isEmpty && !gist ? null : (language: target, actions: actions, gist: gist);
  }

  /// The picked Summary language as the detectors name it.
  static String _detectorName(String language) => switch (language) {
    'Simplified Chinese' => 'Chinese',
    'Russian' => 'Russian or another Cyrillic-script language',
    'Hindi' => 'Hindi or another Devanagari-script language',
    _ => language,
  };

  /// Kanji-only Japanese reads as Chinese, so those two never count as a
  /// clear mismatch.
  static bool _same(String a, String b) => a == b || {a, b}.containsAll(const {'Chinese', 'Japanese'});

  /// The rewrite request: only the mismatched values, as JSON, and the reply
  /// shape. "Same as the recording" also quotes the overview, since a
  /// detector name like "Russian or another Cyrillic-script language" is
  /// not exact.
  static String prompt(StructuredSummary s, ({String language, List<int> actions, bool gist}) plan) {
    final items = {
      if (plan.actions.isNotEmpty) 'actions': [for (final i in plan.actions) s.actions[i].text],
      if (plan.gist) 'gist': s.gist,
    };
    final b = StringBuffer()
      ..writeln(
        'Rewrite these lines from a meeting summary in ${plan.language}. Translate the meaning only; keep '
        'names, numbers and dates as they are.',
      );
    if (plan.language.contains(' or another ')) {
      b.writeln('Use the same language as this overview: ${s.overview}');
    }
    if (plan.gist) b.writeln('The "gist" is $kGistStyle.');
    b
      ..writeln(
        'Reply with one JSON object and nothing else — no markdown, no code fence — with the same keys and '
        'the same number of items in the same order.',
      )
      ..write(jsonEncode(items));
    return b.toString();
  }

  /// [s] with the rewritten values from [reply], or null when the reply
  /// isn't the JSON asked for (wrong keys, a missing or empty item, a
  /// different number of items).
  static StructuredSummary? apply(
    StructuredSummary s,
    ({String language, List<int> actions, bool gist}) plan,
    String reply,
  ) {
    final start = reply.indexOf('{');
    final end = reply.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(reply.substring(start, end + 1));
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;

    final actions = [...s.actions];
    if (plan.actions.isNotEmpty) {
      final texts = decoded['actions'];
      if (texts is! List || texts.length != plan.actions.length) return null;
      for (var k = 0; k < texts.length; k++) {
        final text = _str(texts[k]);
        if (text == null) return null;
        final i = plan.actions[k];
        actions[i] = SummaryAction(owner: actions[i].owner, text: text);
      }
    }
    final gist = plan.gist ? _str(decoded['gist']) : s.gist;
    if (gist == null && plan.gist) return null;
    return StructuredSummary(
      overview: s.overview,
      points: s.points,
      decisions: s.decisions,
      actions: actions,
      gist: gist,
    );
  }
}

/// Plain-English reason for a failed AI call, for the "didn't finish" card
/// and chat error toasts. Keeps the raw text out of the UI.
String describeAiError(Object error) {
  int? status;
  String message;
  bool retryable = false;
  switch (error) {
    case OpenAIException(notCompatible: true):
      return 'Not OpenAI-compatible';
    case OpenAIException(tlsFailure: true):
      return 'Certificate not valid';
    // A 400 about the key (Gemini's OpenAI-compatible endpoint) as well.
    case OpenAIException(keyRefused: true):
      return 'Key rejected';
    case OpenAIException e:
      status = e.statusCode;
      message = e.message;
      retryable = e.isRetryable;
    case BedrockException e:
      status = e.statusCode;
      message = e.message;
      retryable = e.isRetryable;
    case GeminiException e:
      status = e.statusCode;
      message = e.message;
      retryable = e.isRetryable;
    case AnthropicException e:
      status = e.statusCode;
      message = e.message;
      retryable = e.isRetryable;
    case MissingKeyException _:
      return 'No API key';
    case ModelNotAvailableException _:
      return 'Model not found';
    case DioException e:
      status = e.response?.statusCode;
      message = e.message ?? e.toString();
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        return 'Model timed out';
      }
      if (e.type == DioExceptionType.connectionError) return 'No connection';
    case SocketException _:
      return 'No connection';
    case TimeoutException _:
      return 'Model timed out';
    default:
      message = error.toString();
      // A plain error carrying MissingKeyException's sentence. Only here:
      // a provider's 401/403 text can mention both words too (Bedrock's
      // hint did, so every rejected Bedrock key read "No API key").
      final text = message.toLowerCase();
      if (text.contains('api key') && text.contains('settings')) return 'No API key';
  }

  final lower = message.toLowerCase();
  if (status == 401 || lower.contains('invalid api key') || lower.contains('unauthorized')) {
    return 'Key rejected';
  }
  if (status == 403) {
    return lower.contains('not available') || lower.contains('region')
        ? 'Model not available in this region'
        : 'Key rejected';
  }
  if (status == 429 || lower.contains('rate limit') || lower.contains('throttl')) {
    return 'Rate limited';
  }
  // OpenRouter: "x is not a valid model ID"; Bedrock: "The provided model
  // identifier is invalid." (a made-up custom model id).
  if (status == 404 ||
      lower.contains('model not found') ||
      lower.contains('invalid model') ||
      lower.contains('not a valid model') ||
      lower.contains('model identifier is invalid')) {
    return 'Model not found';
  }
  if (lower.contains('timed out') || lower.contains('timeout')) return 'Model timed out';
  if (lower.contains('socket') || lower.contains('connection') || lower.contains('network')) {
    return 'No connection';
  }
  if (lower.contains('refusal')) return 'Model declined to answer';
  if (status != null && status >= 500) return 'Provider error';
  if (retryable) return 'Provider error';
  // Short, already-human messages (e.g. "No transcript found") pass through.
  final cleaned = message
      .replaceFirst(RegExp(r'^(?:\w+Exception(?:\(\d*\))?|Bad state|Exception|Invalid argument(?:\(s\))?):\s*'), '')
      .trim();
  if (cleaned.isNotEmpty && cleaned.length <= 60 && !cleaned.contains('{')) return cleaned;
  return 'Something went wrong';
}

/// [describeAiError]'s reason as the summary card says it. A retired or
/// unknown model (a 404) reads plainly; Retry opens the tray where another
/// model can be picked.
String summaryFailureText(String reason) => switch (reason) {
      'Model not found' => 'This model isn’t available any more',
      'Not OpenAI-compatible' => 'The address didn’t answer like an OpenAI-compatible API',
      'Certificate not valid' => 'The address’s security certificate isn’t valid',
      _ => reason,
    };

class SummaryResult {
  final StructuredSummary summary;
  final String raw;
  final int inputTokens;
  final int outputTokens;

  /// The model to price and log this summary under (see [ChatReply]).
  final String billedModel;

  const SummaryResult({
    required this.summary,
    required this.raw,
    required this.inputTokens,
    required this.outputTokens,
    required this.billedModel,
  });
}

class SummaryService {
  final ChatService _chatService;

  SummaryService({ChatService? chatService})
      : _chatService = chatService ?? ChatService();

  /// Summarizes [transcriptText] (speaker-labelled where possible).
  /// [template] is the instructions to run with (see
  /// [SummaryPromptBuilder.template]); [speakers] fills `{{speakers}}`.
  Future<SummaryResult> summarize(
    String transcriptText, {
    required String model,
    required String template,
    List<String> speakers = const [],
    List<String> unnamedSpeakers = const [],
    ProviderKeys? keys,
    String? openaiKey,
    String? bedrockApiKey,
    String? bedrockRegion,
    String? language,
  }) async {
    final message = SummaryPromptBuilder.build(
      template: template,
      transcript: transcriptText,
      speakers: speakers,
      unnamedSpeakers: unnamedSpeakers,
      language: language,
    );
    final result = await _chatService.sendMessage(
      message,
      '',
      [],
      model: model,
      keys: keys,
      openaiKey: openaiKey,
      bedrockApiKey: bedrockApiKey,
      bedrockRegion: bedrockRegion,
    );
    final parsed = SummaryParser.parse(result.text);
    if (parsed == null) {
      throw StateError('The model returned an empty summary');
    }

    // Action items or gist in another language than the rest: one rewrite
    // call (QA-113 r4). Its tokens go on this summary's usage line; any
    // failure keeps the summary as it came.
    var summary = parsed;
    var inputTokens = result.inputTokens;
    var outputTokens = result.outputTokens;
    final plan = SummaryLanguageRepair.plan(parsed, language: language, names: speakers);
    if (plan != null) {
      try {
        final fix = await _chatService.sendMessage(
          SummaryLanguageRepair.prompt(parsed, plan),
          '',
          [],
          model: model,
          keys: keys,
          openaiKey: openaiKey,
          bedrockApiKey: bedrockApiKey,
          bedrockRegion: bedrockRegion,
        );
        if (inputTokens > 0) inputTokens += fix.inputTokens;
        if (outputTokens > 0) outputTokens += fix.outputTokens;
        summary = SummaryLanguageRepair.apply(parsed, plan, fix.text) ?? parsed;
      } catch (_) {
        // Best effort: never fail a summary over its language repair.
      }
    }
    return SummaryResult(
      summary: summary,
      raw: result.text,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      billedModel: result.billedModel,
    );
  }
}
