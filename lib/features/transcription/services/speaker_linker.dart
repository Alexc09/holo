import 'dart:convert';

import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/features/voices/services/voice_labels.dart';

/// Long recordings are transcribed in chunks, and every provider labels the
/// speakers of each chunk independently (`A` = whoever spoke first in that
/// chunk). This file turns those per-chunk labels into one set of global
/// labels per recording, and records how confident each join is so the UI
/// can flag the doubtful ones.
///
/// Two sources of truth:
/// - **references** (OpenAI `known_speaker_references`): later chunks come
///   back already labelled with chunk 0's letters → every boundary is linked
///   with confidence 1 (see [SpeakerLinks.references]).
/// - **llm** ([SpeakerLinker]): a cheap text model maps the speakers across
///   each chunk boundary from names, addressing and turn-taking. Its
///   confidence is recomputed here from the concrete cues it quotes (see
///   [SpeakerLinker.parseResponse]), never taken on its word: matching
///   words or topics prove nothing about who spoke.
///
/// Labels are capital letters (`A`, `B`, …, then `AA`, `AB`, …). The
/// provider's `Unknown` label is never mapped and never counted.
///
/// Voice-profile labels (`vp:<id>`, `vpx:<ids>`, see [VoiceLabels]) are
/// **pinned**: the lead-in or the provider's own references gave them, so
/// the same label is the same voice in every chunk. They map to themselves,
/// never get a fresh letter, are never "new" or unlinked, and are shown to
/// the model by name.

/// What the model may be asked with.
typedef LinkerModelCall = Future<({String text, int inputTokens, int outputTokens})> Function(
    String prompt);

/// How the speakers of chunk [chunkIndex] were joined to the chunks before it.
class BoundaryLink {
  /// Chunk whose local labels were mapped (1-based position in the split;
  /// chunk 0 defines the first global labels and has no boundary).
  final int chunkIndex;

  /// Absolute start of the chunk, in seconds, for "after 9:00" copy.
  final double startSec;

  /// Local label in this chunk → global label.
  final Map<String, String> mapping;

  /// Global labels first seen in this chunk (people the linker did not match
  /// to an earlier speaker).
  final List<String> newSpeakers;

  /// 0–1. References give 1; for the LLM it is capped by the cues it quoted.
  final double confidence;

  /// True when [confidence] fell below the threshold. [mapping] is still the
  /// best guess and is applied; the UI offers "Looks right / Swap".
  final bool uncertain;
  final String? evidence;

  /// 'refs' | 'llm' | 'none' | 'user'
  final String source;

  const BoundaryLink({
    required this.chunkIndex,
    required this.startSec,
    required this.mapping,
    this.newSpeakers = const [],
    required this.confidence,
    required this.uncertain,
    this.evidence,
    required this.source,
  });

  BoundaryLink copyWith({bool? uncertain, String? source, double? confidence}) => BoundaryLink(
        chunkIndex: chunkIndex,
        startSec: startSec,
        mapping: mapping,
        newSpeakers: newSpeakers,
        confidence: confidence ?? this.confidence,
        uncertain: uncertain ?? this.uncertain,
        evidence: evidence,
        source: source ?? this.source,
      );

  Map<String, dynamic> toJson() => {
        'chunk': chunkIndex,
        'startSec': startSec,
        'mapping': mapping,
        if (newSpeakers.isNotEmpty) 'new': newSpeakers,
        'confidence': confidence,
        'uncertain': uncertain,
        if (evidence != null) 'evidence': evidence,
        'source': source,
      };

  static BoundaryLink fromJson(Map<String, dynamic> j) => BoundaryLink(
        chunkIndex: (j['chunk'] as num?)?.toInt() ?? 0,
        startSec: (j['startSec'] as num?)?.toDouble() ?? 0,
        mapping: Map<String, String>.from((j['mapping'] as Map?) ?? const {}),
        newSpeakers: List<String>.from((j['new'] as List?) ?? const []),
        confidence: (j['confidence'] as num?)?.toDouble() ?? 0,
        uncertain: j['uncertain'] as bool? ?? false,
        evidence: j['evidence'] as String?,
        source: j['source'] as String? ?? 'none',
      );
}

/// Stored in `transcripts.speakerLinks` (JSON). Read by the recording page
/// to show the "speakers may not match" hint and the Match speakers tray;
/// written by the transcription pipeline and updated by user actions.
class SpeakerLinks {
  static const int currentVersion = 1;

  /// 'refs' | 'llm' | 'none' (chunked, nothing could link) | 'single' (one
  /// chunk, nothing to link).
  final String source;
  final List<BoundaryLink> boundaries;

  /// Global labels in order of first appearance (excluding `Unknown`).
  final List<String> speakers;

  /// Global labels that were created without a confident link — the
  /// candidates for "Same person? Merge". Emptied as the user merges or
  /// confirms them.
  final List<String> unlinked;

  /// What the user did, newest last: `{"type":"merge","from":"C","to":"A"}`,
  /// `{"type":"swap","chunk":3,"a":"A","b":"B"}`, `{"type":"confirm","chunk":3}`,
  /// `{"type":"keep","label":"C"}`.
  final List<Map<String, dynamic>> userActions;

  const SpeakerLinks({
    required this.source,
    this.boundaries = const [],
    this.speakers = const [],
    this.unlinked = const [],
    this.userActions = const [],
  });

  /// A recording transcribed in one request: nothing to link.
  const SpeakerLinks.single(List<String> speakers)
      : this(source: 'single', speakers: speakers);

  /// Every chunk came back with global labels thanks to provider references.
  factory SpeakerLinks.references({
    required List<String> speakers,
    required List<double> chunkStartSec,
  }) =>
      SpeakerLinks(
        source: 'refs',
        speakers: speakers,
        boundaries: [
          for (var k = 1; k < chunkStartSec.length; k++)
            BoundaryLink(
              chunkIndex: k,
              startSec: chunkStartSec[k],
              mapping: const {},
              confidence: 1,
              uncertain: false,
              source: 'refs',
            ),
        ],
      );

  /// Chunked, but no linker was available: labels are the raw per-chunk
  /// letters and every boundary is flagged.
  factory SpeakerLinks.none({
    required List<String> speakers,
    required List<double> chunkStartSec,
  }) =>
      SpeakerLinks(
        source: 'none',
        speakers: speakers,
        boundaries: [
          for (var k = 1; k < chunkStartSec.length; k++)
            BoundaryLink(
              chunkIndex: k,
              startSec: chunkStartSec[k],
              mapping: const {},
              confidence: 0,
              uncertain: true,
              source: 'none',
            ),
        ],
      );

  bool get hasUncertain => boundaries.any((b) => b.uncertain) || unlinked.isNotEmpty;
  List<BoundaryLink> get uncertainBoundaries => boundaries.where((b) => b.uncertain).toList();

  SpeakerLinks copyWith({
    List<BoundaryLink>? boundaries,
    List<String>? speakers,
    List<String>? unlinked,
    List<Map<String, dynamic>>? userActions,
  }) =>
      SpeakerLinks(
        source: source,
        boundaries: boundaries ?? this.boundaries,
        speakers: speakers ?? this.speakers,
        unlinked: unlinked ?? this.unlinked,
        userActions: userActions ?? this.userActions,
      );

  /// After the user merged global [from] into [to] (segments relabelled by
  /// the database): drop [from] everywhere, record the action.
  SpeakerLinks afterMerge({required String from, required String to}) => SpeakerLinks(
        source: source,
        boundaries: [
          for (final b in boundaries)
            BoundaryLink(
              chunkIndex: b.chunkIndex,
              startSec: b.startSec,
              mapping: {for (final e in b.mapping.entries) e.key: e.value == from ? to : e.value},
              newSpeakers: b.newSpeakers.where((s) => s != from).toList(),
              confidence: b.confidence,
              uncertain: b.uncertain,
              evidence: b.evidence,
              source: b.source,
            ),
        ],
        speakers: speakers.where((s) => s != from).toList(),
        unlinked: unlinked.where((s) => s != from).toList(),
        userActions: [...userActions, {'type': 'merge', 'from': from, 'to': to}],
      );

  /// After the user confirmed the join at [chunkIndex] ("Looks right") or
  /// swapped it: the boundary is no longer uncertain.
  SpeakerLinks afterConfirm(int chunkIndex, {bool swapped = false, String? a, String? b}) =>
      SpeakerLinks(
        source: source,
        boundaries: [
          for (final bl in boundaries)
            bl.chunkIndex == chunkIndex ? bl.copyWith(uncertain: false, source: 'user') : bl,
        ],
        speakers: speakers,
        unlinked: unlinked,
        userActions: [
          ...userActions,
          swapped
              ? {'type': 'swap', 'chunk': chunkIndex, 'a': a, 'b': b}
              : {'type': 'confirm', 'chunk': chunkIndex},
        ],
      );

  /// After the user said an unlinked speaker really is a separate person.
  SpeakerLinks afterKeep(String label) => copyWith(
        unlinked: unlinked.where((s) => s != label).toList(),
        userActions: [...userActions, {'type': 'keep', 'label': label}],
      );

  /// Every global label renamed through [mapping] (labels not in it are
  /// kept; two that land on one label become one). The finished transcript
  /// uses it when its speakers get their final letters.
  SpeakerLinks relabel(Map<String, String> mapping) {
    if (mapping.isEmpty) return this;
    String r(String l) => mapping[l] ?? l;
    List<String> each(Iterable<String> labels) {
      final seen = <String>{};
      return [for (final l in labels) if (seen.add(r(l))) r(l)];
    }

    return SpeakerLinks(
      source: source,
      boundaries: [
        for (final b in boundaries)
          BoundaryLink(
            chunkIndex: b.chunkIndex,
            startSec: b.startSec,
            mapping: b.mapping.map((local, global) => MapEntry(local, r(global))),
            newSpeakers: each(b.newSpeakers),
            confidence: b.confidence,
            uncertain: b.uncertain,
            evidence: b.evidence,
            source: b.source,
          ),
      ],
      speakers: each(speakers),
      unlinked: each(unlinked),
      userActions: [
        for (final a in userActions)
          {for (final e in a.entries) e.key: e.key == 'type' || e.value is! String ? e.value : r(e.value as String)},
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'v': currentVersion,
        'source': source,
        'speakers': speakers,
        'unlinked': unlinked,
        'boundaries': boundaries.map((b) => b.toJson()).toList(),
        if (userActions.isNotEmpty) 'userActions': userActions,
      };

  String encode() => jsonEncode(toJson());

  static SpeakerLinks? decode(String? json) {
    if (json == null || json.trim().isEmpty) return null;
    try {
      final d = jsonDecode(json);
      if (d is! Map<String, dynamic>) return null;
      return SpeakerLinks(
        source: d['source'] as String? ?? 'none',
        speakers: List<String>.from((d['speakers'] as List?) ?? const []),
        unlinked: List<String>.from((d['unlinked'] as List?) ?? const []),
        boundaries: [
          for (final b in (d['boundaries'] as List?) ?? const [])
            if (b is Map) BoundaryLink.fromJson(Map<String, dynamic>.from(b)),
        ],
        userActions: [
          for (final a in (d['userActions'] as List?) ?? const [])
            if (a is Map) Map<String, dynamic>.from(a),
        ],
      );
    } catch (_) {
      return null;
    }
  }
}

/// The relabelled chunks plus what was decided.
class SpeakerLinkResult {
  final List<TranscriptionResult> chunks;
  final SpeakerLinks links;
  final int inputTokens;
  final int outputTokens;

  const SpeakerLinkResult({
    required this.chunks,
    required this.links,
    this.inputTokens = 0,
    this.outputTokens = 0,
  });
}

/// One boundary as the model answered it (local labels on both sides),
/// before composition into global labels.
class RawBoundary {
  final Map<String, String> mapping; // next-chunk local → prev-chunk local
  final Set<String> newSpeakers; // next-chunk local labels that are new people
  final double confidence;
  final String? evidence;
  const RawBoundary(this.mapping, this.newSpeakers, this.confidence, this.evidence);
}

class SpeakerLinker {
  /// Sends one prompt to the text model (built by the caller with its keys).
  final LinkerModelCall send;

  /// Model id, for the usage log.
  final String model;

  /// Links below this are applied as the best guess but flagged.
  final double threshold;

  /// Turns shown from each side of a boundary.
  final int turnsPerSide;

  /// Boundaries asked in parallel.
  final int maxConcurrent;

  /// Voice-profile id → name, so pinned labels read as names in the prompt.
  final Map<String, String> voiceNames;

  static const String unknownLabel = 'Unknown';

  /// The only evidence that tells who is who across a cut. Matching words
  /// or topics are deliberately absent: anyone can repeat a line.
  static const cueTypes = {'handoff', 'named', 'answer'};

  /// Concrete cues needed before a join may count as confident.
  static const minCues = 3;

  /// Highest confidence for a join with fewer than [minCues] cues, or with
  /// cues for too few of its speakers: always flagged.
  static const thinEvidenceCeiling = 0.55;

  /// A voice that first appears after a cut and speaks for less than this
  /// in total is `Unknown`, not a new person (a stray provider label).
  static const minNewVoiceSeconds = 2.0;

  SpeakerLinker({
    required this.send,
    required this.model,
    this.threshold = 0.8,
    this.turnsPerSide = 15,
    this.maxConcurrent = 4,
    this.voiceNames = const {},
  });

  /// Maps every chunk's local labels to global labels. [chunkStartSec] is
  /// each chunk's absolute start (defaults to `index × chunkSeconds` when
  /// given [chunkSeconds]). Boundaries are asked in parallel on local
  /// labels and composed left to right.
  Future<SpeakerLinkResult> link(
    List<TranscriptionResult> chunks, {
    List<double>? chunkStartSec,
    int? chunkSeconds,
  }) async {
    final starts = chunkStartSec ??
        [for (var i = 0; i < chunks.length; i++) i * (chunkSeconds ?? 0).toDouble()];
    if (chunks.length <= 1) {
      return SpeakerLinkResult(
        chunks: chunks,
        links: SpeakerLinks.single(chunks.isEmpty ? const [] : localSpeakers(chunks.first)),
      );
    }

    final raw = List<RawBoundary?>.filled(chunks.length, null);
    var inputTokens = 0;
    var outputTokens = 0;
    var next = 1;
    Future<void> worker() async {
      while (true) {
        final k = next;
        if (k >= chunks.length) return;
        next++;
        // Pinned voices map to themselves (see [compose]); only the
        // lettered ones are asked about.
        final prevSpeakers = unpinned(localSpeakers(chunks[k - 1]));
        final nextSpeakers = unpinned(localSpeakers(chunks[k]));
        if (prevSpeakers.isEmpty || nextSpeakers.isEmpty) {
          // Nothing to join on one side (silence / music, or only known
          // voices): everyone lettered in this chunk is new relative to the
          // previous one, nothing is uncertain.
          raw[k] = RawBoundary(const {}, nextSpeakers.toSet(), 1, null);
          continue;
        }
        try {
          final prompt = buildPrompt(chunks[k - 1], chunks[k], turnsPerSide: turnsPerSide, names: voiceNames);
          final ex = excerpt(chunks[k - 1], chunks[k], turnsPerSide: turnsPerSide, names: voiceNames);
          final r = await send(prompt);
          inputTokens += r.inputTokens;
          outputTokens += r.outputTokens;
          raw[k] = parseResponse(r.text,
              prevSpeakers: prevSpeakers,
              nextSpeakers: nextSpeakers,
              prevText: ex.tail.join('\n'),
              nextText: ex.head.join('\n'));
        } catch (_) {
          // The model failed: identity guess (same letters), flagged.
          raw[k] = RawBoundary(
            {for (final s in nextSpeakers) if (prevSpeakers.contains(s)) s: s},
            {for (final s in nextSpeakers) if (!prevSpeakers.contains(s)) s},
            0,
            null,
          );
        }
      }
    }

    await Future.wait([for (var i = 0; i < maxConcurrent; i++) worker()]);

    return compose(
      chunks,
      [for (var k = 1; k < chunks.length; k++) raw[k]!],
      chunkStartSec: starts,
      threshold: threshold,
      source: 'llm',
      inputTokens: inputTokens,
      outputTokens: outputTokens,
    );
  }

  /// Links one boundary and returns the next chunk relabelled with the
  /// previous chunk's labels (new people get fresh letters). Used by the
  /// two-wave warm-up when chunk 0 had fewer than two speakers.
  Future<({TranscriptionResult next, BoundaryLink link, int inputTokens, int outputTokens})>
      linkPair(TranscriptionResult prev, TranscriptionResult next,
          {int chunkIndex = 1, double startSec = 0}) async {
    final r = await link([prev, next], chunkStartSec: [0, startSec]);
    final first = r.links.boundaries.first;
    final TranscriptionResult relabelled = r.chunks[1];
    return (
      next: relabelled,
      link: BoundaryLink(
        chunkIndex: chunkIndex,
        startSec: startSec,
        mapping: first.mapping,
        newSpeakers: first.newSpeakers,
        confidence: first.confidence,
        uncertain: first.uncertain,
        evidence: first.evidence,
        source: first.source,
      ),
      inputTokens: r.inputTokens,
      outputTokens: r.outputTokens,
    );
  }

  // ---------------------------------------------------------------------------
  // Pure parts (tested directly)

  /// Distinct labels in order of appearance, without `Unknown` or labels
  /// that aren't speaker names (see [isSpeakerLabel]).
  static List<String> localSpeakers(TranscriptionResult chunk) {
    final seen = <String>{};
    final out = <String>[];
    for (final s in chunk.segments) {
      final sp = s.speaker.trim();
      if (!isSpeakerLabel(sp)) continue;
      if (seen.add(sp)) out.add(sp);
    }
    return out;
  }

  /// False for `Unknown`, empty labels and labels with no letter or digit
  /// (OpenAI once returned "@" for a 0.15 s fragment).
  static bool isSpeakerLabel(String label) {
    final l = label.trim();
    return l.isNotEmpty && l != unknownLabel && RegExp(r'[A-Za-z0-9]').hasMatch(l);
  }

  /// [labels] without the pinned voice-profile ones ([VoiceLabels.isPinned]).
  static List<String> unpinned(List<String> labels) => [
        for (final l in labels)
          if (!VoiceLabels.isPinned(l)) l,
      ];

  /// How [label] is shown to the model: a pinned person by name ("Sarah"),
  /// a look-alike as "Sarah or Mike", anything else as it is. [names] maps
  /// profile ids to names.
  static String displayLabel(String label, Map<String, String> names) {
    final id = VoiceLabels.profileOf(label);
    if (id != null) return names[id] ?? 'Known voice';
    final ids = VoiceLabels.lookAlikeOf(label);
    if (ids != null) return [for (final i in ids) names[i] ?? 'Known voice'].join(' or ');
    return label;
  }

  /// [chunk] with every non-speaker label (see [isSpeakerLabel]) as `Unknown`.
  static TranscriptionResult tidyLabels(TranscriptionResult chunk) {
    if (chunk.segments.every((s) => s.speaker == unknownLabel || isSpeakerLabel(s.speaker))) return chunk;
    return TranscriptionResult(
      fullText: chunk.fullText,
      segments: [
        for (final s in chunk.segments)
          isSpeakerLabel(s.speaker) || s.speaker == unknownLabel
              ? s
              : TranscriptionSegment(speaker: unknownLabel, start: s.start, end: s.end, text: s.text),
      ],
      speakerLinks: chunk.speakerLinks,
      linkInputTokens: chunk.linkInputTokens,
      linkOutputTokens: chunk.linkOutputTokens,
    );
  }

  /// Seconds [label] speaks in [chunk].
  static double secondsSpoken(TranscriptionResult chunk, String label) => chunk.segments
      .where((s) => s.speaker == label)
      .fold(0.0, (sum, s) => sum + (s.end - s.start).clamp(0.0, double.infinity));

  /// True when [label] is too brief in [chunk] to be a new person.
  static bool isStrayVoice(TranscriptionResult chunk, String label) =>
      secondsSpoken(chunk, label) < minNewVoiceSeconds;

  /// Consecutive same-speaker segments joined into turns: `A: text`
  /// (pinned voices by name, see [displayLabel]).
  static List<String> turns(TranscriptionResult chunk, {Map<String, String> names = const {}}) {
    final out = <String>[];
    String? cur;
    final buf = StringBuffer();
    void flush() {
      if (cur != null && buf.isNotEmpty) out.add('${displayLabel(cur, names)}: ${buf.toString().trim()}');
      buf.clear();
    }

    for (final s in chunk.segments) {
      final text = s.text.trim();
      if (text.isEmpty) continue;
      if (s.speaker != cur) {
        flush();
        cur = s.speaker;
      }
      buf.write(' $text');
    }
    flush();
    return out;
  }

  /// The turns shown to the model: the end of [prev] and the start of [next].
  static ({List<String> tail, List<String> head}) excerpt(TranscriptionResult prev, TranscriptionResult next,
      {int turnsPerSide = 15, Map<String, String> names = const {}}) {
    final pt = turns(prev, names: names);
    final nt = turns(next, names: names);
    return (
      tail: pt.length > turnsPerSide ? pt.sublist(pt.length - turnsPerSide) : pt,
      head: nt.length > turnsPerSide ? nt.sublist(0, turnsPerSide) : nt,
    );
  }

  static String buildPrompt(TranscriptionResult prev, TranscriptionResult next,
      {int turnsPerSide = 15, Map<String, String> names = const {}}) {
    final ex = excerpt(prev, next, turnsPerSide: turnsPerSide, names: names);
    final tail = ex.tail;
    final head = ex.head;
    final prevSp = unpinned(localSpeakers(prev)).join(', ');
    final nextSp = unpinned(localSpeakers(next)).join(', ');
    // Known voices (only when there are any, so other prompts stay as they were).
    final known = <String>[];
    for (final l in [...localSpeakers(prev), ...localSpeakers(next)]) {
      if (!VoiceLabels.isPinned(l)) continue;
      final shown = displayLabel(l, names);
      if (!known.contains(shown)) known.add(shown);
    }
    return 'A recording was transcribed in parts. Each part labels its speakers A, B, C… on its own, '
        'so the same letter can be a different person in the two parts, and the same person can have a '
        'different letter. Part 2 starts exactly where part 1 ends (possibly mid-sentence).\n\n'
        'Decide which speaker in part 2 is which speaker in part 1.\n\n'
        '${known.isEmpty ? '' : 'Speakers shown by name (${known.join(', ')}) were recognised by their voice and are '
            'the same person in both parts: never map them and never use them as a label. Only map the '
            'lettered speakers.\n\n'}'
        'Only these count as evidence:\n'
        '- handoff: someone passes the word to a named person ("over to you, Elena") and that person '
        'speaks next.\n'
        '- named: a speaker is called or addressed by name, so you can tell who they are in both parts.\n'
        '- answer: a reply that directly answers a question put to a specific person.\n'
        'Matching words, phrases, topics, opinions or responsibilities prove NOTHING about who is '
        'speaking: people repeat, quote and agree with each other. Never use them.\n\n'
        'List every cue you used, each with a few words copied exactly from the transcript as "quote". '
        'With fewer than three such cues, still give your best guess, but set confidence to 0.5 or less. '
        'If a part-2 speaker is clearly a new person, list them under "new".\n\n'
        'PART 1 (speakers: $prevSp) — last ${tail.length} turns:\n${tail.join('\n')}\n\n'
        'PART 2 (speakers: $nextSp) — first ${head.length} turns:\n${head.join('\n')}\n\n'
        'Reply with one JSON object only, no other text:\n'
        '{"mapping": {"<part-2 label>": "<part-1 label>", ...}, "new": ["<part-2 label>", ...], '
        '"cues": [{"type": "handoff|named|answer", "part2": "<part-2 label>", "part1": "<part-1 label>", '
        '"quote": "<exact words from one turn>"}, ...], '
        '"confidence": <0 to 1>, "evidence": "<one sentence>"}';
  }

  static String _norm(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r"[’']"), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  /// Parses the model's JSON, validates it against the real labels, and
  /// sets the confidence from the cues it quoted, whatever the model claims:
  /// - unknown keys are dropped, unknown values become "new", two part-2
  ///   labels pointing at one part-1 label keep only the first (confidence
  ///   then capped at 0.5), unmentioned part-2 labels are new;
  /// - a cue counts when its type is in [cueTypes], it backs a pair in the
  ///   mapping, and (when [prevText]/[nextText] are given) its quote appears
  ///   in the excerpt on one side only — a line found on both sides is a
  ///   repeated line and proves nothing;
  /// - [minCues] distinct cues covering all but at most one mapped speaker
  ///   allow up to 0.8–0.95; fewer stay under [thinEvidenceCeiling]; a cue
  ///   that contradicts the mapping caps it at 0.4;
  /// - an unreadable reply, or one with no usable cue, keeps the labels as
  ///   they are (same letter → same person) and is flagged. One voice on
  ///   each side needs no cue (the model's word, capped at 0.9).
  static RawBoundary parseResponse(
    String text, {
    required List<String> prevSpeakers,
    required List<String> nextSpeakers,
    String? prevText,
    String? nextText,
  }) {
    RawBoundary keepLabels(double confidence, String evidence) => RawBoundary(
          {for (final s in nextSpeakers) if (prevSpeakers.contains(s)) s: s},
          {for (final s in nextSpeakers) if (!prevSpeakers.contains(s)) s},
          confidence,
          evidence,
        );

    Map<String, dynamic>? d;
    var candidate = text.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(candidate);
    if (fence != null) candidate = fence.group(1)!.trim();
    final start = candidate.indexOf('{');
    final end = candidate.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(candidate.substring(start, end + 1));
        if (decoded is Map<String, dynamic>) d = decoded;
      } on FormatException {
        // Not JSON: handled as an unreadable answer below.
      }
    }
    if (d == null) return keepLabels(0, 'unreadable answer');

    var confidence = ((d['confidence'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
    final mapping = <String, String>{};
    final used = <String>{};
    final newSet = <String>{};
    final rawMap = d['mapping'];
    if (rawMap is Map) {
      for (final e in rawMap.entries) {
        final from = e.key.toString().trim();
        final to = e.value?.toString().trim() ?? '';
        if (!nextSpeakers.contains(from)) continue;
        if (!prevSpeakers.contains(to)) {
          newSet.add(from);
          continue;
        }
        if (used.contains(to)) {
          // Two people cannot be the same person.
          newSet.add(from);
          confidence = confidence > 0.5 ? 0.5 : confidence;
          continue;
        }
        mapping[from] = to;
        used.add(to);
      }
    }
    final rawNew = d['new'];
    if (rawNew is List) {
      for (final n in rawNew) {
        final label = n.toString().trim();
        if (nextSpeakers.contains(label) && !mapping.containsKey(label)) newSet.add(label);
      }
    }
    for (final s in nextSpeakers) {
      if (!mapping.containsKey(s)) newSet.add(s);
    }

    // Cues: what the model can actually point at.
    final prevN = prevText == null ? null : ' ${_norm(prevText)} ';
    final nextN = nextText == null ? null : ' ${_norm(nextText)} ';
    final quotes = <String>{};
    final covered = <String>{};
    final shown = <String>[];
    var contradicting = 0;
    final rawCues = d['cues'];
    if (rawCues is List) {
      for (final c in rawCues) {
        if (c is! Map) continue;
        final type = c['type']?.toString().trim().toLowerCase();
        if (!cueTypes.contains(type)) continue;
        final p2 = c['part2']?.toString().trim() ?? '';
        final p1 = c['part1']?.toString().trim() ?? '';
        final rawQuote = c['quote']?.toString().trim() ?? '';
        // A quote may stitch passages from both parts ("P1: …; P2: …"):
        // every piece is checked on its own.
        final pieces = [
          for (final p in rawQuote.split(RegExp(r'[;\n]|\.\.\.|…')))
            _norm(p.replaceFirst(RegExp(r'^\s*(?:p(?:art)?\s*[12])\s*:', caseSensitive: false), '')),
        ].where((p) => p.split(' ').length >= 2).toList();
        if (pieces.isEmpty) continue;
        if (prevN != null && nextN != null) {
          var ok = true;
          for (final piece in pieces) {
            final inPrev = prevN.contains(' $piece ');
            final inNext = nextN.contains(' $piece ');
            // Not in the transcript, or a line repeated on both sides.
            if (inPrev == inNext) ok = false;
          }
          if (!ok) continue;
        }
        final quote = pieces.join(' | ');
        if (!nextSpeakers.contains(p2) || !prevSpeakers.contains(p1)) continue;
        if (mapping[p2] == p1) {
          if (quotes.add(quote)) {
            covered.add(p2);
            if (shown.length < 3) shown.add('“$rawQuote”');
          }
        } else {
          contradicting++;
        }
      }
    }

    final singleVoice = prevSpeakers.length == 1 && nextSpeakers.length == 1;
    String evidence() => d!['evidence']?.toString() ?? shown.join(', ');
    if (quotes.isEmpty && contradicting == 0) {
      if (singleVoice) return RawBoundary(mapping, newSet, confidence > 0.9 ? 0.9 : confidence, evidence());
      return keepLabels(confidence < 0.2 ? confidence : 0.2, 'no concrete cues');
    }
    final n = quotes.length;
    final uncovered = mapping.keys.where((k) => !covered.contains(k)).length;
    final double ceiling;
    if (contradicting > 0) {
      ceiling = 0.4;
    } else if (n >= minCues && uncovered <= 1) {
      ceiling = (0.8 + 0.05 * (n - minCues)).clamp(0.8, 0.95);
    } else {
      ceiling = (0.2 + 0.1 * n).clamp(0.0, thinEvidenceCeiling);
    }
    final capped = confidence < ceiling ? confidence : ceiling;
    return RawBoundary(mapping, newSet, (capped * 100).round() / 100, evidence());
  }

  /// Composes per-boundary local mappings into global labels and relabels
  /// every chunk. Exposed for tests and for the references path's warm-up.
  static SpeakerLinkResult compose(
    List<TranscriptionResult> chunks,
    List<RawBoundary> boundaries, {
    required List<double> chunkStartSec,
    required double threshold,
    required String source,
    int inputTokens = 0,
    int outputTokens = 0,
  }) {
    assert(boundaries.length == chunks.length - 1);
    final globals = <String>[]; // in order of appearance
    final used = <String>{};
    String fresh() {
      var i = 0;
      while (true) {
        final label = _letter(i++);
        if (used.add(label)) return label;
      }
    }

    // chunk 0: local == global
    final maps = <Map<String, String>>[];
    final first = <String, String>{};
    for (final s in localSpeakers(chunks.first)) {
      used.add(s);
      globals.add(s);
      first[s] = s;
    }
    maps.add(first);

    final links = <BoundaryLink>[];
    final unlinked = <String>[];
    final strays = <int, Map<String, String>>{};
    for (var k = 1; k < chunks.length; k++) {
      final raw = boundaries[k - 1];
      final prevMap = maps[k - 1];
      final map = <String, String>{};
      final created = <String>[];
      for (final local in localSpeakers(chunks[k])) {
        if (VoiceLabels.isPinned(local)) {
          // A known voice is itself in every chunk.
          map[local] = local;
          used.add(local);
          if (!globals.contains(local)) globals.add(local);
          continue;
        }
        final prevLocal = raw.mapping[local];
        final global = prevLocal != null ? prevMap[prevLocal] : null;
        if (global != null) {
          map[local] = global;
        } else if (isStrayVoice(chunks[k], local)) {
          (strays[k] ??= {})[local] = unknownLabel;
        } else {
          final g = fresh();
          map[local] = g;
          globals.add(g);
          created.add(g);
        }
      }
      maps.add(map);
      final uncertain = raw.confidence < threshold;
      if (uncertain) unlinked.addAll(created);
      links.add(BoundaryLink(
        chunkIndex: k,
        startSec: k < chunkStartSec.length ? chunkStartSec[k] : 0,
        mapping: map,
        newSpeakers: created,
        confidence: raw.confidence,
        uncertain: uncertain,
        evidence: raw.evidence,
        source: source,
      ));
    }

    final relabelled = <TranscriptionResult>[];
    for (var k = 0; k < chunks.length; k++) {
      relabelled.add(relabel(chunks[k], {...maps[k], ...?strays[k]}));
    }

    return SpeakerLinkResult(
      chunks: relabelled,
      links: SpeakerLinks(
        source: source,
        boundaries: links,
        speakers: globals,
        unlinked: unlinked,
      ),
      inputTokens: inputTokens,
      outputTokens: outputTokens,
    );
  }

  /// A chunk with its speaker labels replaced through [mapping]; labels not
  /// in the map (e.g. `Unknown`) are kept.
  static TranscriptionResult relabel(TranscriptionResult chunk, Map<String, String> mapping) =>
      TranscriptionResult(
        fullText: chunk.fullText,
        segments: [
          for (final s in chunk.segments)
            TranscriptionSegment(
              speaker: mapping[s.speaker] ?? s.speaker,
              start: s.start,
              end: s.end,
              text: s.text,
            ),
        ],
      );

  /// 0 → A … 25 → Z, 26 → AA …
  static String _letter(int i) {
    var n = i;
    var out = '';
    do {
      out = String.fromCharCode(65 + n % 26) + out;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return out;
  }
}
