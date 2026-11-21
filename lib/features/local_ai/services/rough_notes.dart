// "Rough notes · written on this phone": the summary the phone's own model
// (LFM2.5 1.2B, AppConstants.roughNotesModelLocal) writes when no cloud key
// can summarize (1.1.8, from holo v2's local_summary.dart). LFM2.5 reads at
// most 4,096 tokens, so a long transcript goes through it in parts. The
// method won holo v2's summary lab (holo-bench docs/benchmarks/benchmarks.md
// 5.5c, "J24"):
//
//   1. The transcript as "[m:ss] Speaker: text" lines, one per segment, cut
//      between lines into parts of at most `partTokens` tokens by
//      [estimateTokensLfm] (one line repeated from the part before).
//   2. Each part: "at most {max_points} key points" (about one per
//      `secondsPerPoint` of the part; bench 5.5c), and code keeps at most
//      that many. The instruction is Settings › Prompts › Rough notes (the
//      user may edit it); the frame around it and the language hint are
//      holo's.
//   3. The points are kept as written, all of them, exact repeats dropped.
//      (Asking the model to rewrite them into one summary lost most of the
//      detail and broke the JSON about one time in three.)
//   4. One short call writes the overview and the gist, as two plain lines.
//   5. No decisions or action items: the model invented those and gave them
//      to the wrong people.
//
// It scored about 3–4 out of 10 against OpenAI on long recordings, hence the
// "Rough notes" label. The numbers are app.json `phoneAi.roughNotes`; the
// prompts are assets/config/prompts/phone/. This file is pure logic (no
// model, no database): the job that runs it and saves the summary is
// RoughNotesManager (transcription/services/rough_notes_manager.dart), so
// local_ai imports no other feature.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show immutable;

import '../../../core/config/app_tuning.dart';
import '../../../core/config/phone_ai_tuning.dart' show PhoneRoughNotes;
import '../../../core/config/prompt_texts.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/gist_style.dart';
import '../../../core/utils/script_hint.dart';
import '../../../core/utils/transcript_context.dart';

PhoneRoughNotes get _tuning => appTuning.phoneAi.roughNotes;

/// True for a summary written on the phone (saved under
/// [AppConstants.roughNotesModelLocal] in `transcripts.summaryModel`).
bool isRoughNotesModel(String? modelId) => modelId == AppConstants.roughNotesModelLocal;

final _cjk = RegExp('[　-〿㐀-䶿一-鿿豈-﫿＀-￯]');
final _latinWord = RegExp('[A-Za-z]+');
final _digit = RegExp('[0-9]');
final _symbol = RegExp(r'[^\sA-Za-z0-9]');

/// [estimateTokensLfm]'s weights, fitted on LFM2.5's tokenizer.
const _tokensPerDigit = 0.65;
const _tokensPerLine = 0.5;

/// LFM2.5's token count, estimated: CJK characters + Latin words + 0.65 per
/// digit + other symbols + 0.5 per line. Fitted on its tokenizer over a
/// mixed Mandarin/English "[m:ss] S1:" transcript and the bench's meetings:
/// within ±2.5 % per part.
int estimateTokensLfm(String s) {
  final cjk = _cjk.allMatches(s).length;
  final rest = s.replaceAll(_cjk, ' ');
  final tokens = cjk +
      _latinWord.allMatches(rest).length +
      _tokensPerDigit * _digit.allMatches(rest).length +
      _symbol.allMatches(rest).length +
      _tokensPerLine * ('\n'.allMatches(s).length + 1);
  return (tokens + 0.5).floor();
}

/// Minutes rough notes take on a phone CPU for [parts] parts: `secondsPerPart`
/// a part (load, read the part, write the points) and `extraSeconds` for the
/// overview (summary lab, S23 Ultra rates), rounded up, at least 1. Not yet
/// measured on the phone in holo (V2_PORT_PLAN §6).
int roughNotesMinutes(int parts) =>
    math.max(1, ((parts * _tuning.secondsPerPart + _tuning.extraSeconds) / Duration.secondsPerMinute).ceil());

/// How many parts [segments] are read in.
int roughNotesPartCount(List<TranscriptSegment> segments) => roughNotesParts(roughNotesLines(segments)).length;

/// "[m:ss] Speaker: text", one line per segment with text.
List<String> roughNotesLines(List<TranscriptSegment> segments) => [
      for (final s in segments)
        if (s.segmentText.trim().isNotEmpty)
          '[${TranscriptContext.timestamp(s.startMs)}] ${TranscriptContext.displayName(s)}: ${s.segmentText.trim()}',
    ];

/// A line's "[time] speaker: " head: group 1 the "[time] ", group 0 all of it.
final _head = RegExp(r'^(\[[0-9:]+\] )?([^:\n]{1,40}): ');

/// The "m:ss" (or "h:mm:ss") at the start of [line], or null.
String? _timeOf(String line) => _head.firstMatch(line)?.group(1)?.trim().replaceAll(RegExp(r'[\[\]]'), '');

/// One part: lines [from, to) of the transcript ([from] includes the line of
/// overlap).
@immutable
class RoughPart {
  const RoughPart(this.from, this.to, this.lines);
  final int from;
  final int to;
  final List<String> lines;

  String get text => lines.join('\n');

  /// "0:00–10:13" from the first and last line's times, or null.
  String? get span {
    final first = _timeOf(lines.first), last = _timeOf(lines.last);
    return first == null || last == null ? null : '$first–$last';
  }
}

/// [lines] with any line over [maxTokens] cut into pieces that fit, each
/// keeping the line's "[time] speaker: " head.
List<String> _splitLongLines(List<String> lines, int maxTokens) {
  final out = <String>[];
  for (final line in lines) {
    if (estimateTokensLfm(line) <= maxTokens) {
      out.add(line);
      continue;
    }
    final head = _head.firstMatch(line)?.group(0) ?? '';
    void cut(List<int> runes) {
      final body = String.fromCharCodes(runes);
      if (runes.length < 2 || estimateTokensLfm('$head$body') <= maxTokens) {
        out.add('$head${body.trim()}');
        return;
      }
      final mid = runes.length ~/ 2;
      cut(runes.sublist(0, mid));
      cut(runes.sublist(mid));
    }

    cut(line.substring(head.length).runes.toList());
  }
  return out;
}

/// Consecutive parts of at most [maxTokens] tokens (default app.json
/// `partTokens`), cut between lines; every part after the first starts with
/// the last line of the one before. A line longer than half a part is cut
/// first.
List<RoughPart> roughNotesParts(List<String> lines, {int? maxTokens}) {
  final limit = maxTokens ?? _tuning.partTokens;
  final all = _splitLongLines(lines, limit ~/ 2);
  final parts = <RoughPart>[];
  var start = 0;
  while (start < all.length) {
    final from = parts.isEmpty ? start : math.max(parts.last.from + 1, start - 1);
    var tokens = from < start ? estimateTokensLfm(all.sublist(from, start).join('\n')) : 0;
    var end = start;
    while (end < all.length) {
      final lineTokens = estimateTokensLfm(all[end]) + (end > from ? 1 : 0);
      if (end > start && tokens + lineTokens > limit) break;
      tokens += lineTokens;
      end++;
    }
    parts.add(RoughPart(from, end, all.sublist(from, end)));
    start = end;
  }
  return parts;
}

/// The most points a part of [seconds] may have, `{max_points}` in the Rough
/// notes prompt and enforced by [keepRoughPoints]: one per `secondsPerPoint`,
/// from `minPoints` to `maxPoints` (bench 5.5c: a fixed "5 to 10" padded a
/// 10 s clip with made-up points, and the model writes more than asked).
int roughPointsForSeconds(double seconds) =>
    math.min(_tuning.maxPoints, math.max(_tuning.minPoints, (seconds / _tuning.secondsPerPoint).ceil()));

/// The last line of a part is counted as this long (its end isn't known).
const _lastLineSeconds = 15;

/// Speech rate in LFM2.5 tokens a second, for a part without times.
const _tokensPerSecondOfSpeech = 4.1;

/// How long [p] runs: its first to its last line's time, plus 15 s for the
/// last line; with no times, from its tokens.
double roughPartSeconds(RoughPart p) {
  int? secondsAt(String line) =>
      _timeOf(line)?.split(':').fold<int>(0, (total, x) => total * 60 + (int.tryParse(x) ?? 0));

  final first = secondsAt(p.lines.first), last = secondsAt(p.lines.last);
  if (first == null || last == null) return estimateTokensLfm(p.text) / _tokensPerSecondOfSpeech;
  return (last - first + _lastLineSeconds).toDouble();
}

int roughPointsCap(RoughPart p) => roughPointsForSeconds(roughPartSeconds(p));

/// A part's prompt: phone/rough_notes_part_frame.md around the part's lines
/// and [instruction] (Settings › Prompts › Rough notes; blank or null = the
/// default) with `{{max_points}}` filled in, then the language hint. Only the
/// instruction is the user's, so an edit can't drop the lines or the header.
String roughPartPrompt(RoughPart p, int part, int parts, {String? instruction}) {
  final saved = instruction?.trim() ?? '';
  final chosen = saved.isEmpty ? Prompts.phoneRoughNotesPart.text : saved;
  final span = p.span;
  final prompt = Prompts.phoneRoughNotesPartFrame.fill({
    'part': '$part',
    'parts': '$parts',
    'span': span == null ? '' : ' ($span)',
    'lines': p.text,
    // The user's text may lack the token: then it is sent as written.
    'instruction': chosen.replaceAll('{{max_points}}', '${roughPointsCap(p)}'),
  });
  final hint = transcriptLanguageHint(p.text, what: 'the points');
  return hint == null ? prompt : '$prompt\n$hint';
}

final _bullet = RegExp(r'^(?:[-*•·]|\d{1,2}[.)])\s+');

/// The bullets of a reply (markers removed); with no marker at all, every
/// non-empty line.
List<String> parseRoughBullets(String reply) {
  final lines = [for (final l in reply.split('\n')) l.trim()]..removeWhere((l) => l.isEmpty);
  final marked = [
    for (final l in lines)
      if (_bullet.firstMatch(l) case final m?) l.substring(m.end).trim(),
  ]..removeWhere((l) => l.isEmpty);
  return marked.isNotEmpty ? marked : lines;
}

/// One part's kept points, under its label ("Part 2 (10:13–20:08)").
typedef RoughPartPoints = ({String label, List<String> points});

/// Each part's points, exact repeats dropped (the line repeated between
/// parts often comes back as the same point), then at most [caps] (the
/// part's `{max_points}`): its first ones. No minimum: one point stays one.
/// Parts left with none are left out.
List<RoughPartPoints> keepRoughPoints(List<RoughPartPoints> parts, {List<int>? caps}) {
  final seen = <String>{};
  final out = <RoughPartPoints>[];
  for (var i = 0; i < parts.length; i++) {
    final kept = [
      for (final point in parts[i].points)
        if (seen.add(point)) point,
    ];
    if (caps != null && kept.length > caps[i]) kept.removeRange(caps[i], kept.length);
    if (kept.isNotEmpty) out.add((label: parts[i].label, points: kept));
  }
  return out;
}

String _joinPoints(List<RoughPartPoints> parts) =>
    parts.map((p) => '${p.label}:\n${p.points.map((x) => '- $x').join('\n')}').join('\n\n');

/// How many points of each part the overview call gets when all of them
/// are over `overviewInputTokens`.
const _overviewPointsPerPartWhenLong = 2;

/// The last call (phone/rough_notes_overview.md): the overview and the gist,
/// as two plain lines.
String roughOverviewPrompt(List<RoughPartPoints> parts, List<String> speakers) {
  var points = _joinPoints(parts);
  if (estimateTokensLfm(points) > _tuning.overviewInputTokens) {
    points = _joinPoints([
      for (final p in parts) (label: p.label, points: p.points.take(_overviewPointsPerPartWhenLong).toList()),
    ]);
  }
  final prompt = Prompts.phoneRoughNotesOverview.fill({
    'speakers': speakers.isEmpty ? 'unknown' : speakers.join(', '),
    'points': points,
    'gist_style': kGistStyle,
  });
  final hint = transcriptLanguageHint(points, what: 'both lines');
  return hint == null ? prompt : '$prompt\n$hint';
}

/// A "Gist:" or "Overview:" label (any case, maybe bold) that a model put in
/// the middle of a line, after the other part (QA 1.1.8 Bug 8: "… her
/// condition. Gist: Nicole …" showed the label in the overview).
final _inlineRoughLabel = RegExp(r'(?<=[^\s*])[ \t]*(?=\*{0,2}\b(?:overview|gist)\s*:)', caseSensitive: false);

/// "Overview: …" / "Gist: …" from the reply, each label starting its own part
/// even when the model wrote both on one line; with no "Overview:" label the
/// first line is the overview.
({String? overview, String? gist}) parseRoughOverview(String reply) {
  String? overview, gist;
  final lines = reply.trim().replaceAll(_inlineRoughLabel, '\n').split('\n');
  for (final raw in lines) {
    final line = raw.trim().replaceAll(RegExp(r'^\*+|\*+$'), '').trim();
    final lower = line.toLowerCase();
    String value() => line.substring(line.indexOf(':') + 1).replaceAll(RegExp(r'^[\s*]+'), '').trim();
    if (lower.startsWith('overview:')) {
      overview = value();
    } else if (lower.startsWith('gist:')) {
      gist = value();
    }
  }
  if (overview == null && lines.first.trim().isNotEmpty) overview = lines.first.trim();
  return (overview: overview, gist: gist);
}

/// What a run wrote: the overview, every kept point in order, and the gist
/// (null when the reply had none). The job saves it as a StructuredSummary
/// with no decisions or action items.
typedef RoughNotes = ({String overview, List<String> points, String? gist});

/// [parts]' points and the overview call's [overviewReply], as [RoughNotes].
RoughNotes roughNotesOf(List<RoughPartPoints> parts, String overviewReply) {
  final o = parseRoughOverview(overviewReply);
  return (overview: o.overview ?? '', points: [for (final p in parts) ...p.points], gist: o.gist);
}

/// One model call: the prompt and its output cap; returns the reply's text.
typedef RoughCall = Future<String> Function(String prompt, int maxOutputTokens);

/// Where a run is: part [part] of [parts], then the overview ([part] =
/// [parts] + 1).
typedef RoughProgress = void Function(int part, int parts);

/// The run was stopped by the user.
class RoughNotesCancelled implements Exception {
  const RoughNotesCancelled();
}

/// Parts → points → overview → [RoughNotes]. [cancelled] is checked before
/// every call and after it (a stopped run returns nothing). [instruction] is
/// Settings › Prompts › Rough notes (null or blank = the default).
Future<RoughNotes> writeRoughNotes(
  List<TranscriptSegment> segments, {
  required RoughCall call,
  bool Function()? cancelled,
  RoughProgress? progress,
  String? instruction,
}) async {
  void stopIfCancelled() {
    if (cancelled?.call() ?? false) throw const RoughNotesCancelled();
  }

  final parts = roughNotesParts(roughNotesLines(segments));
  if (parts.isEmpty) throw StateError('No transcript lines');
  final all = <RoughPartPoints>[];
  for (var i = 0; i < parts.length; i++) {
    stopIfCancelled();
    progress?.call(i + 1, parts.length);
    final reply = await call(
        roughPartPrompt(parts[i], i + 1, parts.length, instruction: instruction), _tuning.partOutputTokens);
    stopIfCancelled();
    final span = parts[i].span;
    all.add((label: 'Part ${i + 1}${span == null ? '' : ' ($span)'}', points: parseRoughBullets(reply)));
  }
  final kept = keepRoughPoints(all, caps: [for (final p in parts) roughPointsCap(p)]);
  if (kept.isEmpty) throw StateError('The model gave no points');
  progress?.call(parts.length + 1, parts.length);
  final reply = await call(roughOverviewPrompt(kept, TranscriptContext.speakers(segments)), _tuning.overviewOutputTokens);
  stopIfCancelled();
  return roughNotesOf(kept, reply);
}

/// [part] of [parts] is being read ([part] > [parts]: the overview), as 0–1:
/// the parts read, with the overview as one more step.
double roughNotesFraction(int part, int parts) => parts == 0 ? 0.0 : ((part - 1) / (parts + 1)).clamp(0.0, 1.0);
