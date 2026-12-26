import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, listEquals, visibleForTesting;

import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/providers/gemini_text.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/prompt_texts.dart';
import 'package:holo/core/services/usage_logger.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/voice_limits.dart';

import 'speaker_linker.dart';

/// One picked person for [GeminiVoiceNamesClient]: profile id, name (kept
/// on the phone: the request uses [GeminiVoiceNamesClient.labelFor]) and
/// clip files.
typedef VoiceNamesPerson = ({String profileId, String name, List<String> clipPaths});

/// One turn of the general model's transcript: who (a person's label,
/// [GeminiVoiceNamesClient.labelFor], or anything else for a voice it didn't
/// know) and what was said. Its times are not used: they were tens of
/// seconds off in the live test.
typedef NamedTurn = ({String speaker, String text});

/// The general model's answer for one piece, with its token counts
/// ([inputTokens] uncached, [cacheReadTokens] Gemini's implicit cache hit).
typedef NamedTurns = ({List<NamedTurn> turns, int inputTokens, int outputTokens, int cacheReadTokens});

/// The general model answered (and is paid for), but its answer can't be
/// read. Carries the token counts, so the cost is logged all the same.
class UnreadableNamesException implements Exception {
  const UnreadableNamesException(this.reply, this.cause);
  final GeminiTextReply reply;
  final Object cause;

  @override
  String toString() => 'The names answer couldn’t be read: $cause';
}

/// [VoiceStrategy.namesFromGeneralModel] (Gemini). Two requests per piece:
/// 1. [inner] (the Gemini speech model) transcribes the plain piece: text,
///    times and speaker labels exactly as without voices.
/// 2. A general model ([AppConstants.geminiFlash]) hears each person's
///    clips, labelled "Person 1", "Person 2"… ([labelFor]; their names never
///    leave the phone), then the same piece, and returns a transcript whose
///    turns carry those labels.
///
/// The two transcripts are aligned word by word ([VoiceNameVote]); each
/// speech-model label takes the person that at least 80% of its aligned
/// words carry there (`vp:<id>`), else stays as it is. A label two or more
/// people have a real share of (one speech-model voice holding two people)
/// is named segment by segment instead; segments without a clear person
/// become a look-alike (`vpx:<ids>`). If the general model fails, the piece
/// comes back unnamed: voices never fail the job.
class GeminiVoiceNamesClient implements TranscriptionClient {
  GeminiVoiceNamesClient(this.inner, this.people, {required this.askNames, this.namesModel = AppConstants.geminiFlash});

  /// Production: the general-model request goes through [gemini] (same key,
  /// same stop) with [people]'s clips sent inline and the piece by the same
  /// Files API upload as the speech request ([GeminiClient.holdUpload]).
  factory GeminiVoiceNamesClient.flash(
    GeminiClient gemini,
    List<VoiceNamesPerson> people, {
    String model = AppConstants.geminiFlash,
  }) {
    final clips = _ClipParts(people);
    return GeminiVoiceNamesClient(
      gemini,
      people,
      namesModel: model,
      askNames: (piece) async => flashRequest(gemini, model, people, await clips.parts, piece),
    );
  }

  final TranscriptionClient inner;
  final List<VoiceNamesPerson> people;

  /// The general-model request for one piece.
  final Future<NamedTurns> Function(String piecePath) askNames;

  /// Model [askNames] calls, for the usage log.
  final String namesModel;

  /// The general model's usage across the pieces it answered.
  int namesInputTokens = 0, namesOutputTokens = 0, namesCacheReadTokens = 0, namesRequests = 0;

  /// Pieces whose general-model request failed (they came back unnamed).
  int namesFailures = 0;

  /// A piece with speech came back without its names check.
  bool voicesMissed = false;

  double get namesCostUsd =>
      UsageLogger.textCost(namesModel, namesInputTokens, namesOutputTokens, cacheReadTokens: namesCacheReadTokens);

  /// The general-model answer per piece, kept until the piece is done so a
  /// retried speech request doesn't send (and bill) it again.
  final _pending = <String, Future<NamedTurns?>>{};

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    // On Gemini both requests use one upload of the piece, deleted once
    // both are done (and this hold, which covers the names request until it
    // has joined the upload).
    final g = inner;
    final release = g is GeminiClient ? g.holdUpload(filePath) : null;
    // Both requests at once; the names one never throws.
    final names = _pending[filePath] ??= _names(filePath);
    final TranscriptionResult raw;
    try {
      raw = await inner.transcribe(filePath, onUploadProgress: onUploadProgress);
    } catch (_) {
      // The names request may still be using the upload (a retry reuses it).
      if (release != null) unawaited(names.then((_) => release()));
      rethrow;
    }
    final answer = await names;
    await release?.call();
    _pending.remove(filePath);
    if (answer == null) {
      if (raw.segments.isEmpty) return raw;
      voicesMissed = true;
      return _withSpeakers(raw, [for (final s in raw.segments) s.speaker], voicesMissed: true);
    }
    final speakers = await VoiceNameVote.speakersInBackground(raw.segments, answer.turns, {
      for (final (i, p) in people.indexed) labelFor(i): p.profileId,
    });
    if (listEquals(speakers, [for (final s in raw.segments) s.speaker])) return raw;
    return _withSpeakers(raw, speakers);
  }

  static TranscriptionResult _withSpeakers(TranscriptionResult raw, List<String> speakers,
          {bool voicesMissed = false}) =>
      TranscriptionResult(
        fullText: raw.fullText,
        segments: [
          for (final (i, s) in raw.segments.indexed)
            TranscriptionSegment(
              speaker: speakers[i],
              start: s.start,
              end: s.end,
              text: s.text,
              label: s.label,
            ),
        ],
        speakerLinks: raw.speakerLinks,
        linkInputTokens: raw.linkInputTokens,
        linkOutputTokens: raw.linkOutputTokens,
        voicesMissed: voicesMissed,
      );

  Future<NamedTurns?> _names(String piece) async {
    try {
      final r = await askNames(piece);
      _count(r.inputTokens, r.outputTokens, r.cacheReadTokens);
      return r;
    } catch (e) {
      if (e is UnreadableNamesException) {
        _count(e.reply.inputTokens, e.reply.outputTokens, e.reply.cacheReadTokens);
      }
      namesFailures++;
      if (kDebugMode) debugPrint('[Transcription] voice names failed, piece left unnamed: $e');
      return null;
    }
  }

  /// One answered (paid) request.
  void _count(int input, int output, int cacheRead) {
    namesInputTokens += input;
    namesOutputTokens += output;
    namesCacheReadTokens += cacheRead;
    namesRequests++;
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => inner.prepareUpload(sourcePath);

  @override
  int get maxChunkSeconds => inner.maxChunkSeconds;

  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;

  @override
  int get maxUploadBytes => inner.maxUploadBytes;

  // ---------------------------------------------------------------------------
  // Cost estimate (the "Any known speakers?" cost line)

  /// Gemini bills audio at 25 tokens a second (the live test's usage).
  static const audioTokensPerSecond = 25;

  /// Answer tokens (JSON turns + thinking) per minute of recording: the live
  /// runs gave ~1100 on 1–3 minute pieces and ~1550 on a 20-minute one; the
  /// higher, so the cost line doesn't under-promise.
  static const outputTokensPerMinute = 1550;

  /// The prompt's own text, per request.
  static const promptTokens = 200;

  /// What the general-model requests add for a recording of [recordingSec]
  /// sent in pieces of up to [chunkSeconds], with [clipSeconds] of clips
  /// in every request; null when [model] has no price.
  static double? estimateCostUsd({
    required int recordingSec,
    required double clipSeconds,
    required int chunkSeconds,
    String model = AppConstants.geminiFlash,
  }) {
    if (ApiPricing.chatRates(model) == null) return null;
    final pieces = VoiceChunking.requestCount(recordingSec, chunkSeconds, 0);
    final input = ((recordingSec + pieces * clipSeconds) * audioTokensPerSecond + pieces * promptTokens).round();
    final output = (recordingSec / 60 * outputTokensPerMinute).round();
    return ApiPricing.calculateChatCost(model, input, output);
  }

  // ---------------------------------------------------------------------------
  // The general-model request

  static const _schema = {
    'type': 'ARRAY',
    'items': {
      'type': 'OBJECT',
      'properties': {
        'speaker': {'type': 'STRING'},
        'start': {'type': 'NUMBER'},
        'end': {'type': 'NUMBER'},
        'text': {'type': 'STRING'},
      },
      'required': ['speaker', 'start', 'end', 'text'],
    },
  };

  /// The neutral label the general model knows the [i]th person by, so no
  /// name leaves the phone (OpenAI's vp1… likewise).
  static String labelFor(int i) => 'Person ${i + 1}';

  /// The prompt parts around the clips ([clipParts], one inline audio part
  /// per clip, in [people] order) and the piece ([piecePart]).
  @visibleForTesting
  static List<Map<String, dynamic>> buildParts(
    List<VoiceNamesPerson> people,
    List<List<Map<String, dynamic>>> clipParts,
    Map<String, dynamic> piecePart,
  ) {
    final labels = [for (var i = 0; i < people.length; i++) labelFor(i)];
    return [
      {'text': Prompts.voiceNamesIntro.text},
      for (var i = 0; i < people.length; i++)
        for (var j = 0; j < clipParts[i].length; j++) ...[
          {'text': Prompts.voiceNamesSample.fill({'number': '${j + 1}', 'person': labels[i]})},
          clipParts[i][j],
        ],
      {'text': Prompts.voiceNamesRecording.text},
      piecePart,
      {'text': Prompts.voiceNamesInstructions.fill({'labels': labels.join(', ')})},
    ];
  }

  /// The JSON turns of the general model's answer. Throws on anything else.
  @visibleForTesting
  static List<NamedTurn> parseTurns(String text) {
    final items = jsonDecode(text) as List;
    return [
      for (final it in items)
        if (it is Map) (speaker: '${it['speaker'] ?? ''}', text: '${it['text'] ?? ''}'),
    ];
  }

  /// One general-model request for [piece]: clips inline, the piece
  /// through the Files API (a 20-minute piece can pass the inline limit).
  static Future<NamedTurns> flashRequest(
    GeminiClient gemini,
    String model,
    List<VoiceNamesPerson> people,
    List<List<Map<String, dynamic>>> clipParts,
    String piece,
  ) => gemini.withUploadedFile(piece, (uri, mimeType) async {
    final r = await gemini.generateFromParts(
      buildParts(people, clipParts, {
        'file_data': {'mime_type': mimeType, 'file_uri': uri},
      }),
      model: model,
      generationConfig: {'temperature': 0, 'responseMimeType': 'application/json', 'responseSchema': _schema},
      receiveTimeout: ApiConfig.geminiTranscribeReceiveTimeout,
      extraFields: GeminiText.noCacheFieldsFor(model, oneOff: true),
    );
    final List<NamedTurn> turns;
    try {
      turns = parseTurns(r.text);
    } catch (e) {
      throw UnreadableNamesException(r, e);
    }
    return (turns: turns, inputTokens: r.inputTokens, outputTokens: r.outputTokens, cacheReadTokens: r.cacheReadTokens);
  });
}

/// The people's clips as inline audio parts, read once per run.
class _ClipParts {
  _ClipParts(this.people);

  final List<VoiceNamesPerson> people;
  Future<List<List<Map<String, dynamic>>>>? _parts;

  Future<List<List<Map<String, dynamic>>>> get parts => _parts ??= _read();

  Future<List<List<Map<String, dynamic>>>> _read() async => [
    for (final person in people)
      [
        for (final path in person.clipPaths)
          {
            'inline_data': {
              'mime_type': GeminiClient.mimeTypeFor(path),
              'data': base64Encode(await File(path).readAsBytes()),
            },
          },
      ],
  ];
}

/// Names for speech-model labels from a named transcript of the same audio,
/// matched by text, never by time.
class VoiceNameVote {
  /// A label is named when this share of its aligned words carry one person.
  static const share = 0.8;

  /// A person with at least this share of a label's words makes it a
  /// look-alike when nobody reaches [share].
  static const lookAlikeShare = 0.2;

  static final _word = RegExp(r"[\p{L}\p{M}\p{N}_']+", unicode: true);
  static final _cjk = RegExp(r'[㐀-鿿豈-﫿]');

  /// Lower-case words without apostrophes; CJK runs split per character.
  static List<String> tokens(String text) => [
    for (final m in _word.allMatches(text.toLowerCase()))
      if (_cjk.hasMatch(m[0]!)) ...m[0]!.split('') else m[0]!.replaceAll("'", ''),
  ];

  /// A look-alike label's segment is named only with at least this many
  /// aligned words (fewer prove nothing).
  static const minSegmentWords = 3;

  /// Label → `vp:<id>` / `vpx:<ids>` for the labels of [segments] that the
  /// [named] turns name. [people] maps a person's label to their profile id
  /// (matched trimmed, case-insensitively); any other speaker in [named] is
  /// nobody. Labels [SpeakerLinker.isSpeakerLabel] rejects never vote.
  static Map<String, String> labelsFor(
    List<TranscriptionSegment> segments,
    List<NamedTurn> named,
    Map<String, String> people,
  ) => _vote(segments, named, people).labels;

  /// Each of [segments]' speaker after the vote: a label [labelsFor] names
  /// gives its person to all its segments. A look-alike label (one
  /// speech-model voice holding two or more people) is split: each of its
  /// segments takes the person holding ≥ [share] of the segment's own
  /// aligned words (at least [minSegmentWords]), else the look-alike. Other
  /// labels are kept.
  static List<String> speakersFor(
    List<TranscriptionSegment> segments,
    List<NamedTurn> named,
    Map<String, String> people,
  ) {
    final v = _vote(segments, named, people);
    return [
      for (final (i, s) in segments.indexed)
        switch (v.labels[s.speaker]) {
          null => s.speaker,
          final l when VoiceLabels.lookAlikeOf(l) == null => l,
          final l => _segmentPerson(v.bySegment[i]) ?? l,
        },
    ];
  }

  /// [speakersFor] on another isolate, so the alignment (about 50 ms for a
  /// 20-minute piece on a Mac, more on a phone) doesn't hold up the UI. Only
  /// plain strings go in and out; the result is the same.
  static Future<List<String>> speakersInBackground(
    List<TranscriptionSegment> segments,
    List<NamedTurn> named,
    Map<String, String> people,
  ) {
    final plain = [for (final s in segments) (speaker: s.speaker, text: s.text)];
    return Isolate.run(
      () => speakersFor(
        [for (final s in plain) TranscriptionSegment(speaker: s.speaker, start: 0, end: 0, text: s.text)],
        named,
        people,
      ),
    );
  }

  /// `vp:<id>` for the person holding ≥ [share] of a segment's [votes]
  /// (at least [minSegmentWords] aligned), else null.
  static String? _segmentPerson(Map<String?, int>? votes) {
    if (votes == null) return null;
    final (top, best, total) = _top(votes);
    return top != null && total >= minSegmentWords && best / total >= share ? VoiceLabels.person(top) : null;
  }

  /// The entry with the most words (the first on a tie, like Python's max()
  /// over a dict), its count, and the total.
  static (String?, int, int) _top(Map<String?, int> votes) {
    String? top;
    var best = 0, total = 0;
    for (final e in votes.entries) {
      total += e.value;
      if (e.value > best) {
        best = e.value;
        top = e.key;
      }
    }
    return (top, best, total);
  }

  /// The aligned words' people per label and per segment (index in
  /// [segments]), and the labels that get a person or a look-alike.
  static ({Map<String, String> labels, Map<int, Map<String?, int>> bySegment}) _vote(
    List<TranscriptionSegment> segments,
    List<NamedTurn> named,
    Map<String, String> people,
  ) {
    final idOf = {for (final e in people.entries) e.key.trim().toLowerCase(): e.value};
    final tw = <String>[], tl = <String>[], ti = <int>[];
    for (final (i, s) in segments.indexed) {
      for (final w in tokens(s.text)) {
        tw.add(w);
        tl.add(s.speaker);
        ti.add(i);
      }
    }
    final fw = <String>[], fn = <String?>[];
    for (final t in named) {
      final id = idOf[t.speaker.trim().toLowerCase()];
      for (final w in tokens(t.text)) {
        fw.add(w);
        fn.add(id);
      }
    }
    // label / segment → person id (null: nobody) → aligned words; insertion
    // order breaks ties like Python's max() over a dict.
    final votes = <String, Map<String?, int>>{};
    final bySegment = <int, Map<String?, int>>{};
    for (final (a, b, n) in matchingBlocks(tw, fw)) {
      for (var k = 0; k < n; k++) {
        final who = fn[b + k];
        final d = votes.putIfAbsent(tl[a + k], () => {});
        d[who] = (d[who] ?? 0) + 1;
        final sd = bySegment.putIfAbsent(ti[a + k], () => {});
        sd[who] = (sd[who] ?? 0) + 1;
      }
    }
    final out = <String, String>{};
    for (final MapEntry(key: label, value: d) in votes.entries) {
      if (!SpeakerLinker.isSpeakerLabel(label) || VoiceLabels.isPinned(label)) continue;
      final (top, best, total) = _top(d);
      if (top != null && best / total >= share) {
        out[label] = VoiceLabels.person(top);
        continue;
      }
      final alike = [
        for (final e in d.entries)
          if (e.key != null && e.value / total >= lookAlikeShare) e.key!,
      ];
      if (alike.length >= 2) out[label] = VoiceLabels.lookAlike(alike);
    }
    return (labels: out, bySegment: bySegment);
  }

  /// Python's `difflib.SequenceMatcher(None, a, b, autojunk=False)
  /// .get_matching_blocks()` without the closing (len, len, 0) entry:
  /// (start in a, start in b, length), in order, adjacent blocks joined.
  static List<(int, int, int)> matchingBlocks(List<String> a, List<String> b) {
    final b2j = <String, List<int>>{};
    for (var j = 0; j < b.length; j++) {
      b2j.putIfAbsent(b[j], () => []).add(j);
    }
    (int, int, int) longest(int alo, int ahi, int blo, int bhi) {
      var besti = alo, bestj = blo, bestsize = 0;
      var j2len = <int, int>{};
      for (var i = alo; i < ahi; i++) {
        final next = <int, int>{};
        for (final j in b2j[a[i]] ?? const <int>[]) {
          if (j < blo) continue;
          if (j >= bhi) break;
          final k = next[j] = (j2len[j - 1] ?? 0) + 1;
          if (k > bestsize) {
            besti = i - k + 1;
            bestj = j - k + 1;
            bestsize = k;
          }
        }
        j2len = next;
      }
      return (besti, bestj, bestsize);
    }

    final queue = [(0, a.length, 0, b.length)];
    final blocks = <(int, int, int)>[];
    while (queue.isNotEmpty) {
      final (alo, ahi, blo, bhi) = queue.removeLast();
      final (i, j, k) = longest(alo, ahi, blo, bhi);
      if (k == 0) continue;
      blocks.add((i, j, k));
      if (alo < i && blo < j) queue.add((alo, i, blo, j));
      if (i + k < ahi && j + k < bhi) queue.add((i + k, ahi, j + k, bhi));
    }
    blocks.sort((x, y) => x.$1 != y.$1 ? x.$1 - y.$1 : x.$2 - y.$2);
    final joined = <(int, int, int)>[];
    for (final blk in blocks) {
      if (joined.isNotEmpty) {
        final (i1, j1, k1) = joined.last;
        if (i1 + k1 == blk.$1 && j1 + k1 == blk.$2) {
          joined[joined.length - 1] = (i1, j1, k1 + blk.$3);
          continue;
        }
      }
      joined.add(blk);
    }
    return joined;
  }
}
