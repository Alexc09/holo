// Pure logic of transcription on the phone (no Flutter, no FFI), from holo
// v2 (ported from the holo bench, lib/bench/bench_logic.dart on
// v2-local-ai): words from ASR tokens, speakers onto ASR segments, the
// tiered speaker merge, and joining pieces into transcript turns. The
// numbers come from appTuning.phoneAi (assets/config/app.json).
import 'dart:math' as math;

import '../api/transcription_client.dart';
import '../config/app_tuning.dart';
import '../config/phone_ai_tuning.dart';
import 'embedding_math.dart';
import 'voice_match.dart' show PhoneSpeakerVoice;

/// One diarizer turn: [speaker] talks from [start] to [end] (seconds).
class DiarSeg {
  const DiarSeg(this.start, this.end, this.speaker);
  final double start;
  final double end;
  final int speaker;

  double get duration => math.max(0, end - start);

  Map<String, Object?> toJson() => {'start': start, 'end': end, 'speaker': speaker};
  static DiarSeg fromJson(Map<String, Object?> j) =>
      DiarSeg((j['start'] as num).toDouble(), (j['end'] as num).toDouble(), j['speaker'] as int);
}

/// One recognised VAD segment. [timestamps] are token start times relative
/// to [start] (sherpa-onnx gives start times only).
class AsrSeg {
  const AsrSeg({
    required this.start,
    required this.end,
    required this.text,
    this.tokens = const [],
    this.timestamps = const [],
  });
  final double start;
  final double end;
  final String text;
  final List<String> tokens;
  final List<double> timestamps;

  Map<String, Object?> toJson() =>
      {'start': start, 'end': end, 'text': text, 'tokens': tokens, 'timestamps': timestamps};
  static AsrSeg fromJson(Map<String, Object?> j) => AsrSeg(
        start: (j['start'] as num).toDouble(),
        end: (j['end'] as num).toDouble(),
        text: j['text'] as String? ?? '',
        tokens: [for (final t in (j['tokens'] as List? ?? const [])) t as String],
        timestamps: [for (final t in (j['timestamps'] as List? ?? const [])) (t as num).toDouble()],
      );
}

class Word {
  const Word(this.start, this.end, this.text);
  final double start;
  final double end;
  final String text;
}

/// A speaker-labelled stretch of text. [speaker] -1 = unknown.
class Piece {
  const Piece(this.speaker, this.start, this.end, this.text);
  final int speaker;
  final double start;
  final double end;
  final String text;
}

/// How far speaker turns may be joined: the gap between two pieces, the
/// turn's length and its characters. The caller passes TranscriptTurns'
/// limits (features), so phone turns follow the same rules as the cloud's.
typedef TurnLimits = ({double maxGapSeconds, double maxTurnSeconds, int maxTurnChars});

bool _isCjkRune(int r) =>
    (r >= 0x3400 && r <= 0x4DBF) || // CJK Ext A
    (r >= 0x4E00 && r <= 0x9FFF) || // CJK Unified
    (r >= 0xF900 && r <= 0xFAFF) || // Compatibility
    (r >= 0x3040 && r <= 0x30FF) || // Kana
    (r >= 0xAC00 && r <= 0xD7AF) || // Hangul
    (r >= 0x3000 && r <= 0x303F) || // CJK punctuation
    (r >= 0xFF00 && r <= 0xFFEF); // Full-width forms

bool _startsCjk(String s) => s.isNotEmpty && _isCjkRune(s.runes.first);
bool _endsCjk(String s) => s.isNotEmpty && _isCjkRune(s.runes.last);
final _punctuation = RegExp(r'^[,.?!:;%)\]}…，。？！、：；）」』]+$');
bool _isPunct(String s) => _punctuation.hasMatch(s);

/// Joins two text pieces: no space between two CJK pieces or before
/// punctuation; a space everywhere else, including between Chinese and
/// English (X-ASR's own mixed-text convention).
String joinText(String a, String b) {
  if (a.isEmpty) return b;
  if (b.isEmpty) return a;
  if (_isPunct(b) || (_endsCjk(a) && _startsCjk(b))) return '$a$b';
  return '$a $b';
}

/// [joinText] over every piece, left to right, in linear time: each piece
/// is compared with the text so far only at its ends (the last non-empty
/// piece), never copied again.
String joinAll(Iterable<String> parts) {
  final out = StringBuffer();
  var last = '';
  for (final b in parts) {
    if (b.isEmpty) continue;
    if (last.isNotEmpty && !(_isPunct(b) || (_endsCjk(last) && _startsCjk(b)))) out.write(' ');
    out.write(b);
    last = b;
  }
  return out.toString();
}

/// Strips SenseVoice's tags (`<|zh|><|NEUTRAL|><|Speech|>`) from a text.
String cleanAsrText(String text) => text.replaceAll(RegExp(r'<\|[^|]*\|>'), '').trim();

/// Builds words from sub-word tokens. A token starting with "▁"
/// (SentencePiece) begins a new word; every CJK character is its own word.
/// Special tokens like `<|en|>` are dropped. Word end = the start of the
/// token after its last spoken token: punctuation after a word ends it there,
/// so the pause before the next word (often the next speaker's) is not
/// counted as the word's (else a sentence's last word went to the next
/// speaker). Without punctuation: the next word's start (or the segment end).
List<Word> wordsFromTokens(AsrSeg seg) {
  final n = math.min(seg.tokens.length, seg.timestamps.length);
  final words = <Word>[];
  String cur = '';
  double curStart = 0;
  // Where the current word's speech ended: the first punctuation token after
  // its letters; null while its letters go on.
  double? curEnd;
  bool prevCjk = false;
  for (var i = 0; i < n; i++) {
    final raw = seg.tokens[i];
    if (raw.startsWith('<|') && raw.endsWith('|>')) continue;
    final t0 = seg.start + seg.timestamps[i];
    final startsWord = raw.startsWith('▁') || raw.startsWith(' ');
    final piece = raw.replaceAll('▁', ' ').trim();
    if (piece.isEmpty) {
      if (cur.isNotEmpty) {
        words.add(Word(curStart, curEnd ?? t0, cur));
        cur = '';
        curEnd = null;
      }
      continue;
    }
    final cjk = _startsCjk(piece);
    final punct = _isPunct(piece);
    if (cur.isEmpty) {
      cur = piece;
      curStart = t0;
    } else if (punct) {
      cur = '$cur$piece';
      curEnd ??= t0;
    } else if (startsWord || cjk || prevCjk) {
      words.add(Word(curStart, curEnd ?? t0, cur));
      cur = piece;
      curStart = t0;
      curEnd = null;
    } else {
      cur = '$cur$piece';
      curEnd = null;
    }
    prevCjk = cjk;
  }
  if (cur.isNotEmpty) words.add(Word(curStart, math.max(curStart, curEnd ?? seg.end), cur));
  return words;
}

/// Seconds each speaker overlaps [start, end].
Map<int, double> overlapBySpeaker(List<DiarSeg> diar, double start, double end) {
  final out = <int, double>{};
  for (final d in diar) {
    final o = math.min(end, d.end) - math.max(start, d.start);
    if (o > 0) out[d.speaker] = (out[d.speaker] ?? 0) + o;
  }
  return out;
}

/// The speaker who talks most inside [start, end]; if nobody does, the
/// speaker of the closest diarizer turn; -1 when there are no turns.
int speakerFor(List<DiarSeg> diar, double start, double end) {
  final o = overlapBySpeaker(diar, start, end);
  if (o.isNotEmpty) return o.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  if (diar.isEmpty) return -1;
  double best = double.infinity;
  int who = -1;
  for (final d in diar) {
    final gap = d.end < start ? start - d.end : (d.start > end ? d.start - end : 0.0);
    if (gap < best) {
      best = gap;
      who = d.speaker;
    }
  }
  return who;
}

/// The speaker who covers at least [share] of the speech overlapped inside
/// [start, end]; null when nobody does or nobody overlaps it.
int? _dominantSpeaker(List<DiarSeg> diar, double start, double end, double share) {
  final o = overlapBySpeaker(diar, start, end);
  if (o.isEmpty) return null;
  final total = o.values.fold(0.0, (a, b) => a + b);
  final top = o.entries.reduce((a, b) => b.value > a.value ? b : a);
  return top.value >= share * total ? top.key : null;
}

/// A word that ends a sentence (the ASR's own punctuation).
final _sentenceEnd = RegExp(r'[.?!…。？！]$');

/// The words split into sentences at [_sentenceEnd]; the last one may be
/// unfinished.
List<List<Word>> _sentences(List<Word> words) {
  final out = <List<Word>>[];
  var cur = <Word>[];
  for (final w in words) {
    cur.add(w);
    if (_sentenceEnd.hasMatch(w.text)) {
      out.add(cur);
      cur = <Word>[];
    }
  }
  if (cur.isNotEmpty) out.add(cur);
  return out;
}

/// Speaker-labelled pieces of the ASR output, in order. A VAD segment that
/// one speaker covers (≥ [dominance] of its overlapped speech; default
/// `phoneAi.speakers.pieceDominance`) stays whole (keeps its punctuation and
/// numbers). Otherwise it is split into sentences on token times, and a
/// sentence one speaker covers the same way stays whole: the diarizer's
/// turn change is often a few tenths of a second off, which put a
/// sentence's last word into the next speaker's turn. A sentence no speaker
/// covers is split word by word. With no [diar] every piece is speaker -1.
List<Piece> speakerPieces(List<AsrSeg> asr, List<DiarSeg> diar, {double? dominance}) {
  final share = dominance ?? appTuning.phoneAi.speakers.pieceDominance;
  final pieces = <Piece>[];
  for (final seg in asr) {
    final text = cleanAsrText(seg.text);
    if (text.isEmpty) continue;
    final o = overlapBySpeaker(diar, seg.start, seg.end);
    final whole = _dominantSpeaker(diar, seg.start, seg.end, share);
    final words = (o.length > 1 && whole == null) ? wordsFromTokens(seg) : const <Word>[];
    if (words.isEmpty) {
      final top = o.isEmpty ? null : o.entries.reduce((a, b) => b.value > a.value ? b : a);
      pieces.add(Piece(top?.key ?? speakerFor(diar, seg.start, seg.end), seg.start, seg.end, text));
      continue;
    }
    for (final sentence in _sentences(words)) {
      final start = sentence.first.start;
      final end = sentence.last.end;
      final owner = _dominantSpeaker(diar, start, end, share);
      if (owner != null) {
        pieces.add(Piece(owner, start, end, joinAll(sentence.map((w) => w.text))));
        continue;
      }
      for (final w in sentence) {
        pieces.add(Piece(speakerFor(diar, w.start, w.end), w.start, w.end, w.text));
      }
    }
  }
  return pieces;
}

/// Letters after "Z": "S27", "S28"… (one-based, like the cloud's speakers).
const _lettersInAlphabet = 26;
const _letterA = 0x41;

/// "A", "B", … "Z", then "S27"; -1 (unknown) is "A" too: a transcript
/// without speaker detection reads as one speaker.
String speakerLetter(int speaker) {
  if (speaker < 0) return 'A';
  return speaker < _lettersInAlphabet ? String.fromCharCode(_letterA + speaker) : 'S${speaker + 1}';
}

/// Joins consecutive pieces of one speaker into transcript turns within
/// [limits] (TranscriptTurns' gap, length and characters), CJK-aware
/// ([joinText]: no spaces inside Chinese). A speaker in [labels] (a voice
/// match's `vp:` / `vpx:` label) gets that label instead of its letter.
List<TranscriptionSegment> buildTurns(List<Piece> pieces, TurnLimits limits, {Map<int, String> labels = const {}}) {
  final out = <TranscriptionSegment>[];
  for (final p in pieces) {
    final text = p.text.trim();
    if (text.isEmpty) continue;
    final speaker = labels[p.speaker] ?? speakerLetter(p.speaker);
    if (out.isNotEmpty && out.last.speaker == speaker) {
      final turn = out.last;
      final joined = joinText(turn.text, text);
      final fits = p.start - turn.end <= limits.maxGapSeconds &&
          p.end - turn.start <= limits.maxTurnSeconds &&
          joined.length <= limits.maxTurnChars;
      if (fits) {
        out[out.length - 1] = TranscriptionSegment(
          speaker: speaker,
          start: turn.start,
          end: math.max(turn.end, p.end),
          text: joined,
        );
        continue;
      }
    }
    out.add(TranscriptionSegment(speaker: speaker, start: p.start, end: p.end, text: text));
  }
  return out;
}

// ---------------------------------------------------------------- speakers

Map<int, double> speechSecondsBySpeaker(List<DiarSeg> diar) {
  final out = <int, double>{};
  for (final d in diar) {
    out[d.speaker] = (out[d.speaker] ?? 0) + d.duration;
  }
  return out;
}

/// The fold floor of the tiered merge: max(tinySeconds, tinyShare × all
/// speech).
double tinySpeakerFloor(PhoneSpeakerMerge options, double totalSeconds) =>
    math.max(options.tinySeconds, options.tinyShare * totalSeconds);

/// The bench's tiered merge (RESEARCH_DIARIZATION.md §9.7). Old speaker id →
/// merged speaker id (ids are the surviving old ids). [options] default to
/// `phoneAi.speakerMerge`.
/// 1) Speakers under [tinySpeakerFloor], and speakers without a centroid,
///    fold into the most similar remaining speaker (the largest when they
///    have no centroid). If every speaker is tiny, the largest stays.
/// 2) Then, most similar pair first, two speakers merge at `bigCosine`, or
///    `smallCosine` when the smaller has under `smallShare` of all speech.
///    Merged centroids are time-weighted.
Map<int, int> mergeSpeakersTiered({
  required Map<int, double> seconds,
  required Map<int, List<double>> centroids,
  PhoneSpeakerMerge? options,
}) {
  final merge = options ?? appTuning.phoneAi.speakerMerge;
  final ids = seconds.keys.toList()..sort();
  final map = {for (final id in ids) id: id};
  if (ids.length <= 1) return map;
  final total = seconds.values.fold(0.0, (a, b) => a + b);
  final floor = tinySpeakerFloor(merge, total);
  bool hasCentroid(int id) => (centroids[id] ?? const []).isNotEmpty;
  int largestOf(List<int> l) => l.reduce((a, b) => seconds[b]! > seconds[a]! ? b : a);
  var rest = ids.where((id) => seconds[id]! >= floor && hasCentroid(id)).toList();
  if (rest.isEmpty) rest = [largestOf(ids)];
  final largest = largestOf(rest);

  for (final id in ids.where((id) => !rest.contains(id))) {
    int target = largest;
    if (hasCentroid(id)) {
      double best = -2;
      for (final r in rest.where(hasCentroid)) {
        final s = cosine(centroids[id]!, centroids[r]!);
        if (s > best) {
          best = s;
          target = r;
        }
      }
    }
    map[id] = target;
  }
  final secs = {for (final r in rest) r: 0.0};
  for (final id in ids) {
    secs[map[id]!] = secs[map[id]!]! + seconds[id]!;
  }
  final cents = {for (final r in rest.where(hasCentroid)) r: centroids[r]!};

  while (true) {
    final alive = cents.keys.toList()..sort();
    double best = -2;
    int? a, b;
    for (var i = 0; i < alive.length; i++) {
      for (var j = i + 1; j < alive.length; j++) {
        final s = cosine(cents[alive[i]]!, cents[alive[j]]!);
        final smaller = math.min(secs[alive[i]]!, secs[alive[j]]!);
        final ok = s >= merge.bigCosine ||
            (s >= merge.smallCosine && total > 0 && smaller / total < merge.smallShare);
        if (ok && s > best) {
          best = s;
          a = alive[i];
          b = alive[j];
        }
      }
    }
    if (a == null || b == null) break;
    final keep = secs[a]! >= secs[b]! ? a : b;
    final drop = keep == a ? b : a;
    final wk = secs[keep]!, wd = secs[drop]!;
    final ck = cents[keep]!, cd = cents[drop]!;
    cents[keep] = normalizedVector([
      for (var i = 0; i < ck.length && i < cd.length; i++) (ck[i] * wk + cd[i] * wd) / (wk + wd),
    ]);
    secs[keep] = wk + wd;
    secs.remove(drop);
    cents.remove(drop);
    for (final k in map.keys.toList()) {
      if (map[k] == drop) map[k] = keep;
    }
  }
  return map;
}

/// Two turns of one speaker this close (seconds) are one turn.
const _touchingSeconds = 0.01;

/// [diar] by start time; two turns that start together by speaker, so
/// every sort of the same turns numbers speakers the same way (Dart's sort
/// isn't stable).
List<DiarSeg> _byStart(List<DiarSeg> diar) => [...diar]..sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : a.speaker.compareTo(b.speaker);
  });

/// Each raw speaker of [diar] → its number after [mapping], counted 0, 1,
/// 2… in order of first appearance (what [relabel] numbers them).
Map<int, int> firstAppearanceIds(List<DiarSeg> diar, [Map<int, int>? mapping]) {
  final order = <int, int>{};
  return {
    for (final d in _byStart(diar))
      d.speaker: order.putIfAbsent(mapping?[d.speaker] ?? d.speaker, () => order.length),
  };
}

/// Applies [mapping] and renumbers speakers 0, 1, 2… in order of first
/// appearance ([firstAppearanceIds]). Adjacent turns of the same speaker are
/// joined.
List<DiarSeg> relabel(List<DiarSeg> diar, [Map<int, int>? mapping]) {
  final sorted = _byStart(diar);
  final ids = firstAppearanceIds(diar, mapping);
  final out = <DiarSeg>[];
  for (final d in sorted) {
    final id = ids[d.speaker]!;
    if (out.isNotEmpty && out.last.speaker == id && d.start <= out.last.end + _touchingSeconds) {
      final l = out.removeLast();
      out.add(DiarSeg(l.start, math.max(l.end, d.end), id));
    } else {
      out.add(DiarSeg(d.start, d.end, id));
    }
  }
  return out;
}

/// Up to `maxTurns` of a speaker's longest turns (at least `minSeconds`)
/// for embeddings, each clipped to `maxSeconds` around its middle. Returns
/// (start, end) pairs. Runs in the engine's isolate, where appTuning isn't
/// read, so the caller passes [windows].
List<(double, double)> embeddingWindows(List<DiarSeg> diar, int speaker, PhoneEmbeddingWindows windows) {
  final mine = diar.where((d) => d.speaker == speaker && d.duration >= windows.minSeconds).toList()
    ..sort((a, b) => b.duration.compareTo(a.duration));
  final maxSeconds = windows.maxSeconds;
  return [
    for (final d in mine.take(windows.maxTurns))
      if (d.duration <= maxSeconds)
        (d.start, d.end)
      else
        (d.start + (d.duration - maxSeconds) / 2, d.start + (d.duration + maxSeconds) / 2),
  ];
}

/// The speakers of a phone transcript: the diarizer's turns after the
/// merge, numbered by first appearance ([relabel]), and each speaker's voice
/// for matching saved people ([PhoneSpeakerVoice]: all their speech, and
/// the time-weighted centroid of the raw speakers merged into them, as the
/// merge itself weighs them). A speaker none of whose raw speakers has a
/// centroid has no voice.
typedef MergedSpeakers = ({List<DiarSeg> turns, Map<int, PhoneSpeakerVoice> voices});

/// [diar] and [centroids] (raw speaker id → centroid) as [MergedSpeakers],
/// merged when [mergeSpeakers] (the count is Auto). Empty for no turns.
MergedSpeakers mergedSpeakers(List<DiarSeg> diar, {Map<int, List<double>> centroids = const {}, bool mergeSpeakers = true}) {
  if (diar.isEmpty) return (turns: const [], voices: const {});
  final rawSeconds = speechSecondsBySpeaker(diar);
  final mapping = mergeSpeakers ? mergeSpeakersTiered(seconds: rawSeconds, centroids: centroids) : null;
  final turns = relabel(diar, mapping);
  final ids = firstAppearanceIds(diar, mapping);
  final weighted = <int, List<double>>{};
  for (final MapEntry(key: raw, value: seconds) in rawSeconds.entries) {
    final centroid = centroids[raw];
    if (centroid == null || centroid.isEmpty) continue;
    final sum = weighted.putIfAbsent(ids[raw]!, () => List<double>.filled(centroid.length, 0));
    final unit = normalizedVector(centroid);
    for (var i = 0; i < sum.length && i < unit.length; i++) {
      sum[i] += unit[i] * seconds;
    }
  }
  return (
    turns: turns,
    voices: {
      for (final MapEntry(key: speaker, value: seconds) in speechSecondsBySpeaker(turns).entries)
        speaker: PhoneSpeakerVoice(
          vectors: [if (weighted[speaker] case final sum?) normalizedVector(sum)],
          speechSeconds: seconds,
        ),
    },
  );
}

/// The transcript from the ASR text and the final [speakers] turns
/// ([mergedSpeakers]; empty = one speaker), joined into turns within
/// [limits]; speakers in [labels] carry that label ([buildTurns]).
TranscriptionResult transcriptOf(
  List<AsrSeg> asr,
  List<DiarSeg> speakers, {
  required TurnLimits limits,
  Map<int, String> labels = const {},
}) {
  final turns = buildTurns(speakerPieces(asr, speakers), limits, labels: labels);
  return TranscriptionResult(fullText: joinAll(turns.map((t) => t.text)), segments: turns);
}

/// The transcript from the engine's output: speakers merged (when the count
/// is Auto) and put on the ASR text, joined into turns within [limits].
/// [diar] null = speaker detection off or failed: one speaker.
TranscriptionResult localTranscript(
  List<AsrSeg> asr, {
  required TurnLimits limits,
  List<DiarSeg>? diar,
  Map<int, List<double>> centroids = const {},
  bool mergeSpeakers = true,
}) =>
    transcriptOf(
      asr,
      mergedSpeakers(diar ?? const [], centroids: centroids, mergeSpeakers: mergeSpeakers).turns,
      limits: limits,
    );
