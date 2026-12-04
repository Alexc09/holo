// "Ask across recordings": the parts that need no network.
//
// Two steps (user's choice, 2026-11-13):
// 1. A compact index of the recordings in scope (~110 tokens each: title,
//    date, length, folder, tags, speakers, a one-line gist, keyword hits)
//    goes to the chat model, which answers with up to [LibraryAsk.maxPicks]
//    recording numbers as JSON ([LibraryAsk.parsePicks]; on a bad reply,
//    [LibraryAsk.fallbackPicks]).
// 2. Those recordings' transcripts go out as ONE citable text with
//    continuous [#n] handles and a header per recording ([LibraryContext]),
//    and the answer streams like a recording's chat.
// A scope under [LibraryAsk.readAllUnderTokens] that also fits the budget
// ([LibraryAsk.transcriptBudget]: Ask's own cap or the model's input limit)
// skips step 1 and sends it all. Picks that don't fit the budget together
// are left out ([LibraryAsk.fitPicks]) and the line says which limit.
import 'dart:convert';

import 'package:intl/intl.dart';

import '../../../core/config/app_text.dart';
import '../../../core/config/app_tuning.dart';
import '../../../core/config/prompt_texts.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/gist_style.dart';
import '../../../core/utils/markdown_text.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/script_hint.dart';
import '../../../core/utils/transcript_context.dart';
import '../../transcription/services/summary_service.dart';

/// Where to look: everything, the search screen's Folder / Tag / Speaker
/// filters, or the last 7 / 30 days.
enum LibraryScopeKind { all, filters, days7, days30 }

class LibraryScope {
  const LibraryScope.all()
      : kind = LibraryScopeKind.all,
        folder = null,
        tag = null,
        speaker = null;
  const LibraryScope.days(int days)
      : kind = days <= 7 ? LibraryScopeKind.days7 : LibraryScopeKind.days30,
        folder = null,
        tag = null,
        speaker = null;
  const LibraryScope.filters({this.folder, this.tag, this.speaker}) : kind = LibraryScopeKind.filters;

  final LibraryScopeKind kind;
  final String? folder;
  final String? tag;

  /// A speaker label ("Said by"), as the search filter stores it.
  final String? speaker;

  /// A filters scope with no filter is the same as all.
  bool get isAll => kind == LibraryScopeKind.all || (kind == LibraryScopeKind.filters && !_hasFilter);
  bool get _hasFilter => folder != null || tag != null || speaker != null;

  /// "All recordings" · "Work · budget · Ben" · "Last 7 days" · "Last 30 days".
  String get label {
    if (isAll) return 'All recordings';
    return switch (kind) {
      LibraryScopeKind.days7 => 'Last 7 days',
      LibraryScopeKind.days30 => 'Last 30 days',
      _ => [
          ?folder,
          ?tag,
          if (speaker != null) TranscriptContext.nameFor(speaker!, speaker!),
        ].join(' · '),
    };
  }

  /// Composer hint for a new question in this scope.
  String get askHint {
    if (isAll) return 'Ask across all recordings';
    return switch (kind) {
      LibraryScopeKind.days7 => 'Ask about the last 7 days',
      LibraryScopeKind.days30 => 'Ask about the last 30 days',
      _ => 'Ask across $label',
    };
  }

  /// Search's Ask row: "Across all recordings" · "Across the last 7 days" ·
  /// "Across recordings in Work tagged #budget".
  String get across {
    if (isAll) return 'Across all recordings';
    return switch (kind) {
      LibraryScopeKind.days7 => 'Across the last 7 days',
      LibraryScopeKind.days30 => 'Across the last 30 days',
      _ => 'Across recordings ${_where.join(' ')}',
    };
  }

  /// Its chip: "All" · "Work · budget" · "Last 7 days" · "Last 30 days".
  String get chipLabel => isAll ? 'All' : label;

  /// What the scope adds after "recordings": " in Work tagged #budget" ·
  /// " from the last 7 days" · " with Ben"; "" for all.
  List<String> get _where {
    final f = kind == LibraryScopeKind.filters && !isAll;
    return [
      if (kind == LibraryScopeKind.days7) 'from the last 7 days',
      if (kind == LibraryScopeKind.days30) 'from the last 30 days',
      if (f && folder != null) 'in $folder',
      if (f && tag != null) 'tagged #$tag',
      if (f && speaker != null) 'with ${TranscriptContext.nameFor(speaker!, speaker!)}',
    ];
  }

  /// The line under the Ask screen's chips: what a new question searches,
  /// for [n] recordings Ask would read: "Searches all 48 recordings" ·
  /// "Searches 5 recordings from the last 7 days" · "Searches 4 recordings
  /// in Work tagged #budget". With none, what to do instead: "No recordings
  /// in Work are tagged #travel. Remove a filter." · "No recordings from the
  /// last 7 days."
  String coverage(int n) {
    final parts = _where;
    if (n > 0) {
      if (isAll) return n == 1 ? 'Searches 1 recording' : 'Searches all $n recordings';
      return ['Searches $n ${n == 1 ? 'recording' : 'recordings'}', ...parts].join(' ');
    }
    if (isAll) return 'No transcribed recordings yet.';
    if (kind != LibraryScopeKind.filters) return 'No recordings ${parts.single}.';
    final name = speaker == null ? null : TranscriptContext.nameFor(speaker!, speaker!);
    final what = folder != null && tag != null
        ? ['in $folder are tagged #$tag', if (name != null) 'with $name'].join(' ')
        : parts.join(' ');
    return 'No recordings $what. Remove a filter.';
  }

  /// The line pinned over a conversation: what it read and what follow-ups
  /// use. [read] recordings of the [of] in scope when it was asked;
  /// [picked] false means it read them all. "Read 4 of 12 recordings tagged
  /// #budget · Follow-ups use these 4" · "Read all 4 recordings in Work ·
  /// Follow-ups use these 4". [tooLong]: the picks left out and the limit
  /// they went over, said after what it read: "Read 2 of 12 recordings · 3
  /// more picked were too long for Claude Haiku 5.5 · Follow-ups use these
  /// 2" (or "… didn’t fit in Ask’s 200,000-token limit …").
  String readLine({required int read, required int of, required bool picked, PicksTooLong? tooLong}) {
    final p = readParts(read: read, of: of, picked: picked, tooLong: tooLong);
    return '${p.what} · ${p.followUps}';
  }

  /// [readLine]'s two halves, shown on two lines: what it read ("Read 4 of
  /// 12 recordings tagged #budget", plus any picks that were too long) and
  /// what follow-ups use ("Follow-ups use these 4").
  ({String what, String followUps}) readParts(
      {required int read, required int of, required bool picked, PicksTooLong? tooLong}) {
    if (read == 0) return (what: 'The recordings it read are gone', followUps: 'Ask a new question to search again');
    final where = _where.map((p) => ' $p').join();
    final use = read == 1 ? 'Follow-ups use this one' : 'Follow-ups use these $read';
    final what = !picked || read >= of
        ? (read == 1 ? 'Read 1 recording$where' : 'Read all $read recordings$where')
        : 'Read $read of $of recordings$where';
    return (what: tooLong == null ? what : '$what · ${tooLong.note}', followUps: use);
  }

  /// This scope with its folder / tag / speaker changed (pass null to remove
  /// one), as the Ask screen's Folder ▾ / Tag ▾ chips combine them. A days
  /// scope starts from no filter; with none left it is [LibraryScope.all].
  LibraryScope withFilters({Object? folder = _keep, Object? tag = _keep, Object? speaker = _keep}) {
    final base = kind == LibraryScopeKind.filters ? this : const LibraryScope.filters();
    final next = LibraryScope.filters(
      folder: folder == _keep ? base.folder : folder as String?,
      tag: tag == _keep ? base.tag : tag as String?,
      speaker: speaker == _keep ? base.speaker : speaker as String?,
    );
    return next.isAll ? const LibraryScope.all() : next;
  }

  static const _keep = Object();

  /// The first day a days scope covers, in calendar days (DST-safe): today
  /// and the 6 (or 29) days before it. Null for the other scopes.
  DateTime? since(DateTime now) => switch (kind) {
        LibraryScopeKind.days7 => DateTime(now.year, now.month, now.day - 6),
        LibraryScopeKind.days30 => DateTime(now.year, now.month, now.day - 29),
        _ => null,
      };

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        if (folder != null) 'folder': folder,
        if (tag != null) 'tag': tag,
        if (speaker != null) 'speaker': speaker,
      };

  String encode() => jsonEncode(toJson());

  /// Lenient: anything unreadable is [LibraryScope.all].
  static LibraryScope decode(String? raw) {
    if (raw == null || raw.isEmpty) return const LibraryScope.all();
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const LibraryScope.all();
      String? s(String k) => m[k] is String && (m[k] as String).isNotEmpty ? m[k] as String : null;
      return switch (m['kind']) {
        'days7' => const LibraryScope.days(7),
        'days30' => const LibraryScope.days(30),
        'filters' => LibraryScope.filters(folder: s('folder'), tag: s('tag'), speaker: s('speaker')),
        _ => const LibraryScope.all(),
      };
    } catch (_) {
      return const LibraryScope.all();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LibraryScope &&
      (isAll && other.isAll ||
          other.kind == kind && other.folder == folder && other.tag == tag && other.speaker == speaker);

  @override
  int get hashCode => isAll ? 0 : Object.hash(kind, folder, tag, speaker);
}

/// Picks a question left out ([count], 1 or more) because, with the
/// others, they were too long for [model] (its name), or, when [model] is
/// null, over Ask's own limit of [capTokens].
typedef PicksTooLong = ({int count, String? model, int? capTokens});

extension PicksTooLongNote on PicksTooLong {
  /// "3 more picked were too long for Claude Haiku 5.5" ("1 more picked was
  /// too long for …"), or "3 more picked didn’t fit in Ask’s 200,000-token
  /// limit".
  String get note {
    final name = model;
    if (name != null) return count == 1 ? AppText.askPickTooLong(name) : AppText.askPicksTooLong(count, name);
    final limit = NumberFormat.decimalPattern('en_US').format(capTokens ?? 0);
    return count == 1 ? AppText.askPickOverCap(limit) : AppText.askPicksOverCap(count, limit);
  }
}

/// A transcribed recording in scope.
class ScopedRecording {
  const ScopedRecording(this.recording, this.transcript);
  final Recording recording;
  final Transcript transcript;
}

/// The transcribed recordings [scope] covers, newest first. A recording with
/// no transcript text has nothing to read and is never counted.
Future<List<ScopedRecording>> resolveLibraryScope(AppDatabase db, LibraryScope scope, {DateTime? now}) async {
  final rows = await db.getRecordingsWithTranscript();
  final keep = await _scopeFilter(db, scope, now);
  return [
    for (final r in rows)
      if (r.transcript != null && r.transcript!.fullText.trim().isNotEmpty)
        if (keep(r.recording)) ScopedRecording(r.recording, r.transcript!),
  ];
}

/// [resolveLibraryScope] without the text: each recording's id and its
/// transcript's length in characters (the Ask screen's counts and
/// estimate). Same recordings, same order.
Future<List<({String id, int chars})>> resolveLibraryScopeIds(AppDatabase db, LibraryScope scope, {DateTime? now}) async {
  final rows = await db.getRecordingsWithText();
  final keep = await _scopeFilter(db, scope, now);
  return [
    for (final r in rows)
      if (keep(r.recording)) (id: r.recording.id, chars: r.chars),
  ];
}

/// Whether a transcribed recording is in [scope]: its window, folder, tag
/// and speaker.
Future<bool Function(Recording)> _scopeFilter(AppDatabase db, LibraryScope scope, DateTime? now) async {
  final clock = now ?? DateTime.now();
  final Set<String>? withTag = scope.kind == LibraryScopeKind.filters && scope.tag != null
      ? (await db.getRecordingsByTag(scope.tag!)).toSet()
      : null;
  final Set<String>? withSpeaker = scope.kind == LibraryScopeKind.filters && scope.speaker != null
      ? await db.getRecordingIdsWithSpeaker(scope.speaker!)
      : null;
  final from = scope.since(clock);
  return (r) =>
      (from == null || !r.createdAt.isBefore(from)) &&
      (scope.kind != LibraryScopeKind.filters || scope.folder == null || r.folder == scope.folder) &&
      (withTag == null || withTag.contains(r.id)) &&
      (withSpeaker == null || withSpeaker.contains(r.id));
}

/// Every tag in use → how many recordings of [base] Ask would read carry
/// it (the Ask screen's Tag ▾ list, so its counts match the line under the
/// chips). Tags with none in [base] count 0.
Future<Map<String, int>> libraryTagCounts(AppDatabase db, LibraryScope base, {DateTime? now}) async {
  final inScope = {for (final r in await resolveLibraryScopeIds(db, base, now: now)) r.id};
  final rows = await db.select(db.recordingTags).get();
  final ids = <String, Set<String>>{};
  for (final t in rows) {
    (ids[t.tag] ??= {}).add(t.recordingId);
  }
  final tags = ids.keys.toList()..sort();
  return {for (final t in tags) t: ids[t]!.where(inScope.contains).length};
}

/// One recording's line in the step-1 index.
class LibraryIndexEntry {
  const LibraryIndexEntry({
    required this.number,
    required this.recording,
    required this.transcriptId,
    this.gist,
    this.overview,
    this.tags = const [],
    this.speakers = const [],
    this.keywordHits = 0,
  });

  /// 1-based; what the model answers with (short, unlike a UUID).
  final int number;
  final Recording recording;
  final String transcriptId;

  /// `transcripts.gist`: one short sentence on the whole recording.
  final String? gist;

  /// The summary's overview (its first line): 1–3 sentences on the whole
  /// recording, with more names and topics than the gist. Both go out when
  /// both are there (user, 2026-11-22).
  final String? overview;
  final List<String> tags;
  final List<String> speakers;

  /// Lines that contain a meaningful word of the question.
  final int keywordHits;

  String get line {
    final r = recording;
    final parts = <String>[
      '#$number',
      '"${_cut(r.title.trim().isEmpty ? 'Untitled' : r.title.trim(), 80)}"',
      LibraryAsk.day(r.createdAt),
      LibraryAsk.minutes(r.durationMs),
      'folder ${r.folder}',
      if (tags.isNotEmpty) 'tags: ${tags.take(6).join(', ')}',
      if (speakers.isNotEmpty) 'speakers: ${speakers.take(6).join(', ')}',
      if (gist != null && gist!.trim().isNotEmpty) 'gist: ${_cut(gist!.trim(), 220)}',
      if (overview != null && overview!.trim().isNotEmpty) 'overview: ${_cut(overview!.trim(), 220)}',
      'keyword hits: $keywordHits ${keywordHits == 1 ? 'line' : 'lines'}',
    ];
    return parts.join(' · ');
  }

  static String _cut(String s, int max) {
    final one = s.replaceAll(RegExp(r'\s+'), ' ');
    return one.length <= max ? one : '${one.substring(0, max - 1).trimRight()}…';
  }
}

/// One cited line of a library answer: which recording, which segment.
class LibrarySource {
  const LibrarySource(this.recordingId, this.segmentId);
  final String recordingId;
  final int segmentId;

  Map<String, Object> toJson() => {'r': recordingId, 's': segmentId};

  /// `chat`-style JSON list of `{r, s}`; unreadable entries are dropped.
  static List<LibrarySource> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final e in decoded)
          if (e is Map && e['r'] is String && e['s'] is num) LibrarySource(e['r'] as String, (e['s'] as num).toInt()),
      ];
    } catch (_) {
      return const [];
    }
  }

  static String? encodeList(List<LibrarySource> sources) =>
      sources.isEmpty ? null : jsonEncode([for (final s in sources) s.toJson()]);

  @override
  bool operator ==(Object other) => other is LibrarySource && other.recordingId == recordingId && other.segmentId == segmentId;

  @override
  int get hashCode => Object.hash(recordingId, segmentId);
}

/// The transcripts of the picked recordings as one citable text: a header
/// per recording, then `[#n m:ss] Speaker: text` lines numbered on across
/// recordings.
class LibraryContext {
  LibraryContext._(this.text, this._byHandle);

  final String text;
  final Map<int, LibrarySource> _byHandle;

  bool get isEmpty => _byHandle.isEmpty;
  int get lineCount => _byHandle.length;

  /// The recording and segment behind handle [n], or null when the model made
  /// it up.
  LibrarySource? sourceFor(int handle) => _byHandle[handle];

  static LibraryContext build(List<(Recording, List<TranscriptSegment>)> recordings) {
    final b = StringBuffer();
    final map = <int, LibrarySource>{};
    var handle = 0;
    for (var i = 0; i < recordings.length; i++) {
      final (rec, segments) = recordings[i];
      if (b.isNotEmpty) b.write('\n\n');
      final title = rec.title.trim().isEmpty ? 'Untitled' : rec.title.trim();
      b.write('=== Recording ${i + 1} of ${recordings.length}: "$title" · ${LibraryAsk.day(rec.createdAt)} · '
          '${LibraryAsk.minutes(rec.durationMs)} ===');
      for (final seg in segments) {
        final t = seg.segmentText.trim();
        if (t.isEmpty) continue;
        handle++;
        map[handle] = LibrarySource(rec.id, seg.id);
        b.write('\n[#$handle ${TranscriptContext.timestamp(seg.startMs)}] ${TranscriptContext.displayName(seg)}: $t');
      }
    }
    return LibraryContext._(b.toString(), map);
  }

  /// The sources of [handles] in order, de-duplicated, unknown ones dropped.
  List<LibrarySource> sourcesFor(List<int> handles) {
    final out = <LibrarySource>[];
    for (final h in handles) {
      final s = _byHandle[h];
      if (s != null && !out.contains(s)) out.add(s);
    }
    return out;
  }
}

class LibraryAsk {
  LibraryAsk._();

  /// At most this many recordings are picked for one question (app.json
  /// `askAcrossRecordings`, like the two below).
  static int get maxPicks => appTuning.ask.maxPicks;

  /// Citations per library answer (a recording's chat allows 3).
  static int get maxCitations => appTuning.ask.maxCitations;

  /// A scope whose transcripts are smaller than this is read whole (no
  /// picking call), when it also fits [transcriptBudget].
  static int get readAllUnderTokens => appTuning.ask.readAllUnderTokens;

  /// Tokens the transcripts of one question may take with a model that
  /// takes [maxInputTokens] (models.json; null: app.json's default): the
  /// smaller of Ask's own cap (app.json `maxPickTokens`, user decision
  /// 2026-11-22) and what the model has left after the room kept for the
  /// instructions, question, a follow-up's history and the answer.
  /// [isAsksCap]: the cap is the smaller one, so a pick left out is said
  /// to be over Ask's limit, not the model's.
  static ({int tokens, bool isAsksCap}) transcriptBudget(int? maxInputTokens) {
    final ask = appTuning.ask;
    final model = (maxInputTokens ?? ask.defaultMaxInputTokens) - ask.promptReserveTokens - ask.answerReserveTokens;
    return ask.maxPickTokens < model ? (tokens: ask.maxPickTokens, isAsksCap: true) : (tokens: model, isAsksCap: false);
  }

  /// The picks one question reads (user rule, 2026-11-22: every pick is read
  /// whole, never cut). In pick order, each pick is kept when its
  /// transcript ([tokensById], as [transcriptTokens] counts it) fits in what
  /// [budget] has left, else left out; the top pick is always kept, so a
  /// question reads at least one recording. [dropped]: how many were left
  /// out, for the line that says so.
  static ({List<String> kept, int dropped}) fitPicks(List<String> picks, Map<String, int> tokensById, int budget) {
    final kept = <String>[];
    var left = budget;
    for (final id in picks) {
      final tokens = tokensById[id] ?? 0;
      if (kept.isNotEmpty && tokens > left) continue;
      kept.add(id);
      left -= tokens;
    }
    return (kept: kept, dropped: picks.length - kept.length);
  }

  /// "Fri 7 Nov 2026": unambiguous for the model, whatever the phone's locale.
  static String day(DateTime d) => DateFormat('EEE d MMM yyyy', 'en_US').format(d);

  /// "32 min" · "1 h 5 min" · "under 1 min".
  static String minutes(int ms) {
    final m = (ms / 60000).round();
    if (m < 1) return 'under 1 min';
    if (m < 60) return '$m min';
    return m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min';
  }

  /// Rough tokens of a transcript as the answer step sends it: the text plus
  /// each line's handle, time and speaker name (~8 tokens).
  static int transcriptTokens(String fullText, int lineCount) => ApiPricing.estimateTokens(fullText) + lineCount * 8;

  static const _stopWords = {
    'the', 'and', 'for', 'are', 'was', 'were', 'what', 'when', 'where', 'who', 'whom', 'why', 'how', 'did', 'does',
    'do', 'about', 'with', 'that', 'this', 'these', 'those', 'from', 'have', 'has', 'had', 'you', 'your', 'our',
    'they', 'them', 'their', 'there', 'then', 'than', 'any', 'all', 'can', 'could', 'would', 'should', 'will',
    'which', 'into', 'over', 'said', 'say', 'says', 'tell', 'told', 'me', 'my', 'we', 'us', 'is', 'it', 'its', 'of',
    'on', 'in', 'to', 'a', 'an', 'or', 'be', 'been', 'being', 'not', 'but', 'so', 'if', 'at', 'by', 'as', 'out',
    'up', 'get', 'got', 'some', 'ever', 'last', 'recording', 'recordings', 'talk', 'talked', 'mention',
    'mentioned', 'discuss', 'discussed', 'anything', 'something', 'thing', 'things', 'just', 'like', 'also',
  };

  /// The question's meaningful words for "keyword hits": lower case, letters
  /// and digits only, stop words and 1-2 letter words dropped (a word in a
  /// non-Latin script is kept from 2 characters), at most 8.
  static List<String> keywords(String question) {
    final out = <String>[];
    for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(question.toLowerCase())) {
      final w = m.group(0)!;
      final latin = RegExp(r'^[a-z0-9]+$').hasMatch(w);
      if (w.length < (latin ? 3 : 2) || _stopWords.contains(w) || out.contains(w)) continue;
      out.add(w);
      if (out.length == 8) break;
    }
    return out;
  }

  /// The index for [scoped] (newest first, numbered from 1).
  static Future<List<LibraryIndexEntry>> buildIndex(AppDatabase db, List<ScopedRecording> scoped, String question) async {
    final words = keywords(question);
    final hits = await db.countLinesMatchingAny(words);
    final speakers = await db.getSpeakersByTranscript();
    final tags = await db.getTagsByRecording();
    return [
      for (var i = 0; i < scoped.length; i++)
        LibraryIndexEntry(
          number: i + 1,
          recording: scoped[i].recording,
          transcriptId: scoped[i].transcript.id,
          gist: storedGist(scoped[i].transcript),
          overview: overviewOf(scoped[i].transcript),
          tags: tags[scoped[i].recording.id] ?? const [],
          speakers: {
            for (final (id, label) in speakers[scoped[i].transcript.id] ?? const <(String, String)>[])
              TranscriptContext.nameFor(id, label),
          }.toList(),
          keywordHits: hits[scoped[i].transcript.id] ?? 0,
        ),
    ];
  }

  /// The summary's overview (its first line) when there is a summary, else
  /// null. Not a summary kept from an earlier transcript (Transcribe only):
  /// it may not match this one, as in tagging and chat.
  static String? overviewOf(Transcript t) {
    if (t.isSummaryFromEarlier) return null;
    final s = SummaryParser.fromStored(summaryJson: t.summaryJson, summaryText: t.summary);
    final line = s == null ? '' : stripMarkdown(s.firstLine).trim();
    return line.isEmpty ? null : line;
  }

  /// The stored one-line gist, else null.
  static String? storedGist(Transcript t) {
    final g = t.gist?.trim() ?? '';
    return g.isEmpty ? null : g;
  }

  /// What the index says the recording is about: the overview, else the gist.
  static String? gistOf(Transcript t) => overviewOf(t) ?? storedGist(t);

  /// "Prepare older recordings": transcripts with neither a summary nor a
  /// gist, whose index line has only title, tags and keyword hits.
  static bool needsGist(Transcript t) => t.fullText.trim().isNotEmpty && gistOf(t) == null;

  /// See [kGistMaxChars] (45 asked for; [kGistMaxWidth] is only a safety
  /// cap).
  static const gistMaxChars = kGistMaxChars;

  /// See [kGistStyle]: the same words in the tag call, the summary contract
  /// and [gistPrompt].
  static String get gistStyle => kGistStyle;

  /// The backfill's one call per recording (neutral system prompt).
  /// [language]: Settings › Language for AI notes (`summaryLanguageForPrompt`),
  /// which replaces the transcript's own language and the script hint.
  static String gistPrompt(String transcript, {String? language}) {
    if (language != null) {
      return Prompts.libraryGistInLanguage.fill({'transcript': transcript, 'gist_style': gistStyle, 'language': language});
    }
    final hint = transcriptLanguageHint(transcript, what: 'the gist');
    final prompt =
        Prompts.libraryGist.fill({'transcript': transcript, 'gist_style': gistStyle, 'mixed_language': gistMixedClause});
    return hint == null ? prompt : '$prompt\n$hint';
  }

  /// The backfill's request on a local model that wasn't fine-tuned
  /// (LFM2.5; the fine-tuned one gets the trained tag request instead). A
  /// small model follows the last line and the words it sees: QA4 1.1.9,
  /// [gistPrompt]'s length note "(about 22 Chinese, Japanese or Korean
  /// characters)" got 22-character Chinese gists for English transcripts. So
  /// the last line names the language: [language] (Settings › Language for
  /// AI notes), else the transcript's main language; only with none of them
  /// does it say "the same language as the transcript". The length note in
  /// Chinese, Japanese or Korean characters is there only when the gist may
  /// be in one of them. Cloud models keep [gistPrompt].
  static String localGistPrompt(String transcript, {String? language}) {
    final lang = language ?? mainLanguage(transcript);
    final cjk = lang == null || RegExp('Chinese|Japanese|Korean|Cantonese').hasMatch(lang);
    final style = Prompts.phoneGistLocalStyle.fill({
      'max_chars': '$gistMaxChars',
      'cjk_length': cjk ? ' ${Prompts.phoneGistCjkLength.text}' : '',
    });
    final String line;
    if (lang == null) {
      line = Prompts.phoneGistSameLanguage.text;
    } else if (language == null && lang.contains(' or another ')) {
      // A script family ("Russian or another Cyrillic-script language")
      // can't be written in by name.
      line = Prompts.phoneTranscriptLanguageHint.fill({'language': lang, 'what': 'the gist'});
    } else {
      line = Prompts.phoneLanguage.fill({'what': 'the gist', 'language': lang});
    }
    return Prompts.phoneGist.fill({'transcript': transcript, 'gist_style': style, 'language_line': line});
  }

  /// After "the same language as …;" in every gist instruction (QA-113 r3:
  /// a 50/50 recording's gist flipped language between runs).
  static String get gistMixedClause => Prompts.gistMixedLanguage.text;

  /// A model's gist as one plain line: the whole sentence, up to the
  /// [kGistMaxWidth] safety cap in display width ([gistWidth]); Home
  /// ellipsizes it at one line. Over the cap it is cut at the last sentence
  /// end, else the last clause boundary (comma, semicolon, colon, dash), else
  /// a word boundary (any character in Chinese, Japanese or Korean) with "…".
  /// Null when empty.
  static String? cleanGist(String reply) {
    var g = stripMarkdown(reply).replaceAll(RegExp(r'\s+'), ' ').trim();
    for (final (open, close) in const [('"', '"'), ('“', '”'), ("'", "'"), ('「', '」')]) {
      if (g.length >= 2 && g.startsWith(open) && g.endsWith(close)) g = g.substring(1, g.length - 1).trim();
    }
    if (gistWidth(g) > kGistMaxWidth) g = _cutGist(g, kGistMaxWidth);
    return g.isEmpty ? null : g;
  }

  /// Display width: Chinese, Japanese, Korean and other fullwidth characters
  /// (and emoji) count 2, everything else 1.
  static int gistWidth(String s) => s.runes.fold(0, (w, r) => w + (_wide(r) ? 2 : 1));

  static bool _wide(int r) =>
      (r >= 0x1100 && r <= 0x115F) ||
      (r >= 0x2E80 && r <= 0x303E) ||
      (r >= 0x3041 && r <= 0x33FF) ||
      (r >= 0x3400 && r <= 0x4DBF) ||
      (r >= 0x4E00 && r <= 0x9FFF) ||
      (r >= 0xA960 && r <= 0xA97F) ||
      (r >= 0xAC00 && r <= 0xD7AF) ||
      (r >= 0xF900 && r <= 0xFAFF) ||
      (r >= 0xFE30 && r <= 0xFE4F) ||
      (r >= 0xFF00 && r <= 0xFF60) ||
      (r >= 0xFFE0 && r <= 0xFFE6) ||
      (r >= 0x1F300 && r <= 0x1FAFF) ||
      (r >= 0x20000 && r <= 0x3FFFD);

  static final _trailingPunct = RegExp('[\\s.,;:!?…·\\-–—、。，！？；：（(「『“"\']+\$');

  static const _sentenceEnds = {0x2E, 0x21, 0x3F, 0x3002, 0xFF01, 0xFF1F}; // . ! ? 。！？
  static const _clauseMarks = {0x2C, 0x3B, 0x3A, 0x2014, 0x2013, 0xFF0C, 0xFF1B, 0xFF1A, 0x3001}; // , ; : — – ，；：、

  /// [s] cut to [budget] display width (see [cleanGist]). A boundary must
  /// leave at least a third of the budget, so "Yes, …" isn't cut to "Yes".
  static String _cutGist(String s, int budget) {
    final runes = s.runes.toList();
    int fit(int budget) {
      var w = 0;
      var end = 0;
      while (end < runes.length) {
        final cw = _wide(runes[end]) ? 2 : 1;
        if (w + cw > budget) break;
        w += cw;
        end++;
      }
      return end;
    }

    // A mark counts when a space, the end, or a fullwidth mark follows it
    // (so "3.5" and "12,000" are not boundaries).
    bool boundaryAt(int i) => _wide(runes[i]) || i + 1 >= runes.length || runes[i + 1] == 0x20;
    final end = fit(budget);
    final floor = budget ~/ 3;
    for (final (marks, keep) in [(_sentenceEnds, true), (_clauseMarks, false)]) {
      var w = gistWidth(String.fromCharCodes(runes.sublist(0, end)));
      for (var i = end - 1; i > 0; i--) {
        w -= _wide(runes[i]) ? 2 : 1;
        if (w < floor) break;
        if (marks.contains(runes[i]) && boundaryAt(i)) {
          final head = String.fromCharCodes(runes.sublist(0, keep ? i + 1 : i)).trimRight();
          return keep ? head : head.replaceFirst(_trailingPunct, '');
        }
      }
    }
    // No boundary: a word boundary (CJK: any character), then "…".
    var cut = fit(budget - 1);
    final midWord = cut > 0 && cut < runes.length && runes[cut] != 0x20 && !_wide(runes[cut]) && !_wide(runes[cut - 1]);
    if (midWord) {
      final space = runes.sublist(0, cut).lastIndexOf(0x20);
      if (space > 0) cut = space;
    }
    return '${String.fromCharCodes(runes.sublist(0, cut)).replaceFirst(_trailingPunct, '')}…';
  }

  /// What preparing [transcripts] costs with [model], estimated the way the
  /// rest of holo estimates (characters / 4 in, ~40 tokens out each; a
  /// 45-character gist is ~15 tokens, so this errs high).
  static double gistBackfillCost(String model, Iterable<String> transcripts) => transcripts.fold<double>(
      0, (s, t) => s + ApiPricing.calculateChatCost(model, ApiPricing.estimateTokens(gistPrompt(t)), 40));

  /// Step 1's message (sent with the neutral system prompt).
  static String pickPrompt(String question, List<LibraryIndexEntry> index, {required DateTime today}) {
    return Prompts.libraryPick.fill({
      'today': day(today),
      'question': question.trim(),
      'max_picks': '$maxPicks',
      'index': [for (final e in index) e.line].join('\n'),
    }).trimRight();
  }

  /// Recording numbers from step 1's reply, best first, de-duplicated, only
  /// numbers in 1..[count], at most [maxPicks]. Null when the reply isn't the
  /// JSON asked for (then [fallbackPicks]). Accepts `{"recordings": [...]}`,
  /// other keys holding one list, a bare list, "#3" / "3" strings, and a code
  /// fence or prose around the JSON.
  static List<int>? parsePicks(String reply, int count) {
    final text = reply.trim();
    Object? decoded;
    for (final candidate in [
      text,
      RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false).firstMatch(text)?.group(1),
      RegExp(r'\{[\s\S]*\}').firstMatch(text)?.group(0),
      RegExp(r'\[[\s\S]*?\]').firstMatch(text)?.group(0),
    ]) {
      if (candidate == null) continue;
      try {
        decoded = jsonDecode(candidate.trim());
        break;
      } on FormatException {
        // Not JSON: try the next candidate.
      }
    }
    List<Object?>? list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map) {
      final value = decoded['recordings'] ?? decoded['ids'] ?? decoded.values.whereType<List>().firstOrNull;
      if (value is List) list = value;
    }
    if (list == null) return null;
    final out = <int>[];
    for (final e in list) {
      final n = e is num ? e.toInt() : (e is String ? int.tryParse(e.replaceAll('#', '').trim()) : null);
      if (n == null || n < 1 || n > count || out.contains(n)) continue;
      out.add(n);
      if (out.length == maxPicks) break;
    }
    return out;
  }

  /// When step 1's reply can't be used (or picks nothing): the recordings
  /// with the most keyword hits, then the newest, up to [maxPicks].
  static List<int> fallbackPicks(List<LibraryIndexEntry> index) {
    final byHits = [
      for (final e in index)
        if (e.keywordHits > 0) e,
    ]..sort((a, b) {
        final c = b.keywordHits.compareTo(a.keywordHits);
        return c != 0 ? c : b.recording.createdAt.compareTo(a.recording.createdAt);
      });
    final newest = [...index]..sort((a, b) => b.recording.createdAt.compareTo(a.recording.createdAt));
    final out = <int>[];
    for (final e in [...byHits, ...newest]) {
      if (!out.contains(e.number)) out.add(e.number);
      if (out.length == maxPicks) break;
    }
    return out;
  }

  /// The answer step's system prompt. [lookedIn] / [scopeCount] are given when
  /// holo picked a few recordings out of a bigger scope. The model may add one
  /// sentence about the recordings it didn't read, only on a thread's first
  /// answer and only when the question needs every recording (all, every, a
  /// count, a list, a comparison over time); never on a [followUp].
  static String systemPrompt(
    String context, {
    required DateTime today,
    required String scopeLabel,
    int? lookedIn,
    int? scopeCount,
    bool followUp = false,
    String question = '',
  }) =>
      systemPromptParts(context,
              today: today,
              scopeLabel: scopeLabel,
              lookedIn: lookedIn,
              scopeCount: scopeCount,
              followUp: followUp,
              question: question)
          .text;

  /// [systemPrompt] and its [stable] start (through the transcripts), the
  /// part a prompt cache keeps for follow-up questions. With [cacheable]
  /// ("Save on follow-up questions" on a Claude model) the note about the
  /// picked recordings, which changes after the first answer, comes after
  /// the transcripts instead of before them, so the stable start is the
  /// same for every question of the thread; its words don't change.
  static ({String text, int stable}) systemPromptParts(
    String context, {
    required DateTime today,
    required String scopeLabel,
    int? lookedIn,
    int? scopeCount,
    bool followUp = false,
    String question = '',
    bool cacheable = false,
  }) {
    final b = StringBuffer(Prompts.libraryAnswer.fill({'today': day(today)}));
    String? note;
    if (lookedIn != null && scopeCount != null && lookedIn < scopeCount) {
      note = (followUp ? Prompts.libraryPickedNoteFollowUp : Prompts.libraryPickedNote)
          .fill({'looked_in': '$lookedIn', 'scope_count': '$scopeCount', 'scope': scopeLabel});
    }
    if (note != null && !cacheable) b.write('\n$note');
    b.write('\n\nTranscripts:\n$context');
    final stable = b.length;
    if (note != null && cacheable) b.write('\n\n$note');
    // Last, after the transcripts (QA-113 r3): see ChatService.systemPrompt.
    b.write('\n\n${answerLanguageRule(question)}');
    return (text: b.toString(), stable: stable);
  }

  /// The answer's "Looked in 3 of 48 recordings" line; when everything in
  /// scope was read, "Looked in all 6 recordings".
  static String lookedInLabel({required int lookedIn, required int scopeCount, required bool picked}) {
    if (picked && lookedIn < scopeCount) return 'Looked in $lookedIn of $scopeCount recordings';
    return lookedIn == 1 ? 'Looked in 1 recording' : 'Looked in all $lookedIn recordings';
  }
}
