import 'dart:io';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:holo/core/api/meta_client.dart' show metaWavFolder;
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/audio/audio_tools.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/local_ai/local_transcription_client.dart';
import 'package:holo/features/voices/models/voice_matches.dart';

import 'reference_extractor.dart';
import 'speaker_linker.dart';
import 'transcript_turns.dart';
import 'voice_label_finalizer.dart';

void _log(String msg) {
  if (kDebugMode) debugPrint(msg);
}

/// The cache folder a long recording's parts are cut into, one folder per run.
const transcriptionChunksFolder = 'transcription_chunks';

/// App start, before any job runs: deletes the cut and converted audio a
/// transcription left in the cache when the app was killed mid-run. Never
/// throws.
Future<void> sweepCutAudio() async {
  try {
    final cache = (await getTemporaryDirectory()).path;
    for (final name in [transcriptionChunksFolder, metaWavFolder]) {
      final dir = Directory(p.join(cache, name));
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  } catch (e) {
    // No temp folder (tests), or a file that won't delete: the next start tries again.
    _log('[Transcription] cut audio not swept: $e');
  }
}

enum TranscriptionPhase { splitting, uploading, processing, merging }

/// Some chunks of a long recording failed after their retries. [cause] is the
/// first failure, kept typed so the caller can explain it in plain English.
class ChunkedTranscriptionException implements Exception {
  /// 1-based chunk numbers, ascending.
  final List<int> failedChunks;
  final int totalChunks;
  final Object cause;

  ChunkedTranscriptionException(this.failedChunks, this.totalChunks, this.cause);

  @override
  String toString() =>
      'Chunk${failedChunks.length > 1 ? 's' : ''} ${failedChunks.join(', ')} of $totalChunks failed: $cause';
}

/// Called with segments that just became readable in order while a chunked
/// job runs ("COMING IN"). Times are already shifted to the whole recording.
typedef PartialSegmentsCallback = void Function(
  List<TranscriptionSegment> newSegments,
  int chunksInOrder,
  int totalChunks,
  bool provisionalSpeakers,
);

/// Chunks finish out of order (several upload in parallel). This releases a
/// chunk's segments only once every earlier chunk is done, shifted by the
/// chunk's start time and merged into turns exactly as the final merge does,
/// so the partial text reads in order. Speaker labels are passed through as given: global under
/// voice references, provisional under the linker (see [ChunkReady]).
class InOrderChunkCollector {
  final int totalChunks;
  final int chunkSeconds;
  final _waiting = <int, TranscriptionResult>{};
  int _next = 0;

  InOrderChunkCollector({required this.totalChunks, required this.chunkSeconds});

  /// Chunks (from the start) whose segments have been released.
  int get chunksInOrder => _next;

  /// Records chunk [index] and returns the segments that are now readable in
  /// order (empty while an earlier chunk is still running).
  List<TranscriptionSegment> add(int index, TranscriptionResult result) {
    if (index < _next || index >= totalChunks) return const [];
    _waiting[index] = result;
    final released = <TranscriptionSegment>[];
    while (_waiting.containsKey(_next)) {
      final chunk = _waiting.remove(_next)!;
      final offset = _next * chunkSeconds.toDouble();
      for (final seg in TranscriptTurns.merge(chunk.segments)) {
        released.add(TranscriptionSegment(
          speaker: seg.speaker,
          start: seg.start + offset,
          end: seg.end + offset,
          text: seg.text,
        ));
      }
      _next++;
    }
    return released;
  }
}

/// The answers to a chunked job's parts, kept for that same job: when it
/// goes offline part-way and starts again by itself, the parts already
/// answered (paid for, and logged then) are not sent again. [useFor] drops
/// them unless the job's key is the one they were made under (the speech
/// model, the people sent with it and the audio, see keptAnswersKey), so a
/// transcript never joins answers from two models or two versions of the
/// audio. A part is reused only when asked with the same voice references it
/// was sent with, so its labels line up with the first part's.
class KeptChunkAnswers {
  String? _key;
  final _answers = <String, TranscriptionResult>{};

  /// Keeps the answers only when they were made under [key].
  void useFor(String key) {
    if (key == _key) return;
    _key = key;
    _answers.clear();
  }

  int get length => _answers.length;

  TranscriptionResult? answerFor(int index, List<SpeakerReference>? refs) => _answers[_slot(index, refs)];

  void keep(int index, List<SpeakerReference>? refs, TranscriptionResult answer) => _answers[_slot(index, refs)] = answer;

  /// A part and the clips sent with it: each clip's speaker, file name (it
  /// names the part it was cut from) and size, so a clip cut from other
  /// lines is another slot.
  static String _slot(int index, List<SpeakerReference>? refs) {
    if (refs == null || refs.isEmpty) return '$index';
    return '$index|${[for (final r in refs) '${r.name}:${p.basename(r.filePath)}:${_size(r.filePath)}'].join(',')}';
  }

  static int _size(String path) {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return -1;
    }
  }
}

/// Transcribes one chunk (index into the split), with or without voice
/// references. Throws on a permanent failure.
typedef ChunkTranscribe = Future<TranscriptionResult> Function(
    int index, List<SpeakerReference>? references);

/// Cuts voice references for the (already globally labelled) [chunk].
typedef ChunkReferences = Future<Map<String, SpeakerReference>> Function(
    int index, TranscriptionResult chunk);

/// A chunk is back with the labels it will most likely keep.
/// [provisionalSpeakers] is true when a later linking pass may still
/// relabel it.
typedef ChunkReady = void Function(int index, TranscriptionResult chunk, bool provisionalSpeakers);

class ChunkRunOutput {
  /// Every chunk with its final (global) labels, times still chunk-relative.
  final List<TranscriptionResult> chunks;
  final SpeakerLinks links;
  final int linkInputTokens;
  final int linkOutputTokens;

  const ChunkRunOutput(this.chunks, this.links, this.linkInputTokens, this.linkOutputTokens);
}

/// Runs the chunks of a long recording and makes their speaker labels agree:
///
/// - **References** (client supports them): chunk 0 alone → voice clips per
///   speaker → every later chunk is sent with those clips and comes back
///   labelled with chunk 0's letters. If chunk 0 has fewer than two speakers
///   with a usable clip, up to [maxWarmupChunks] more chunks run first and are
///   joined with the [linker]. References are only ever sent for EVERY known
///   speaker (one clip for a two-person chunk collapses all lines onto that
///   name), and are skipped above the provider's limit.
/// - **Otherwise**: all chunks in parallel, then one [SpeakerLinker.link]
///   pass, or [SpeakerLinks.none] without a linker.
class SpeakerAwareChunkRunner {
  final int totalChunks;
  final int chunkSeconds;
  final int maxConcurrent;
  final bool useReferences;
  final int maxReferences;
  final ChunkTranscribe transcribeChunk;
  final ChunkReferences? extractReferences;
  final SpeakerLinker? linker;
  final ChunkReady? onChunkReady;

  static const maxWarmupChunks = 2;

  SpeakerAwareChunkRunner({
    required this.totalChunks,
    required this.chunkSeconds,
    required this.transcribeChunk,
    this.maxConcurrent = 4,
    this.useReferences = false,
    this.maxReferences = 4,
    this.extractReferences,
    this.linker,
    this.onChunkReady,
  });

  late final List<double> _starts = [for (var i = 0; i < totalChunks; i++) i * chunkSeconds.toDouble()];
  int _inTokens = 0;
  int _outTokens = 0;

  /// The [linker]'s tokens in requests that came back so far (the warm-up's
  /// pairs and the final pass), so paid for: a stopped job logs them
  /// ([TranscriptionService.answeredLinkTokens]).
  ({int input, int output}) get answeredLinkTokens => (input: _inTokens, output: _outTokens);

  Future<ChunkRunOutput> run() async {
    final local = List<TranscriptionResult?>.filled(totalChunks, null);
    if (useReferences && extractReferences != null && totalChunks > 1) {
      return _runWithReferences(local);
    }
    return _finishWithoutReferences(local, from: 0);
  }

  /// [transcribeChunk] with non-speaker labels ("@") read as `Unknown`.
  Future<TranscriptionResult> _transcribe(int i, List<SpeakerReference>? refs) async =>
      SpeakerLinker.tidyLabels(await transcribeChunk(i, refs));

  Future<TranscriptionResult> _serial(int i, List<SpeakerReference>? refs) async {
    try {
      return await _transcribe(i, refs);
    } catch (e) {
      throw ChunkedTranscriptionException([i + 1], totalChunks, e);
    }
  }

  /// Rolling-window pool over [indices]; failures are collected and thrown
  /// together once every worker has drained.
  Future<void> _parallel(Iterable<int> indices, Future<void> Function(int i) body) async {
    final todo = indices.toList();
    final errors = <int, Object>{};
    var next = 0;
    Future<void> worker() async {
      while (next < todo.length) {
        final i = todo[next++];
        try {
          await body(i);
        } catch (e) {
          errors[i] = e;
        }
      }
    }

    await Future.wait(List.generate(maxConcurrent.clamp(1, todo.isEmpty ? 1 : todo.length), (_) => worker()));
    if (errors.isNotEmpty) {
      final failed = (errors.keys.toList()..sort());
      throw ChunkedTranscriptionException(
          [for (final i in failed) i + 1], totalChunks, errors[failed.first]!);
    }
  }

  Future<ChunkRunOutput> _runWithReferences(List<TranscriptionResult?> local) async {
    final global = List<TranscriptionResult?>.filled(totalChunks, null);
    final boundaries = <int, BoundaryLink>{};
    final speakers = <String>[];
    final unlinked = <String>[];
    final refs = <String, SpeakerReference>{};

    Future<void> addRefs(int i) async {
      final found = await extractReferences!(i, global[i]!);
      for (final e in found.entries) {
        refs.putIfAbsent(e.key, () => e.value);
      }
    }

    // Wave 1: chunk 0 alone.
    local[0] = global[0] = await _serial(0, null);
    speakers.addAll(SpeakerLinker.localSpeakers(global[0]!));
    onChunkReady?.call(0, global[0]!, false);
    await addRefs(0);

    bool covered() =>
        speakers.length >= 2 && speakers.length <= maxReferences && speakers.every(refs.containsKey);

    // Warm-up: too few voices to reference yet.
    var next = 1;
    var warm = 0;
    while (next < totalChunks && !covered() && speakers.length <= maxReferences && warm < maxWarmupChunks) {
      local[next] = await _serial(next, null);
      final linked = await _linkOne(global[next - 1]!, local[next]!, next, speakers);
      global[next] = linked.chunk;
      boundaries[next] = linked.link;
      speakers.addAll(linked.link.newSpeakers);
      if (linked.link.uncertain) unlinked.addAll(linked.link.newSpeakers);
      // Provisional: if references end up off, the fallback relabels it.
      onChunkReady?.call(next, global[next]!, true);
      await addRefs(next);
      next++;
      warm++;
    }

    if (next < totalChunks && !covered()) {
      // Monologue so far, a voice too short to clip, or more people than the
      // provider takes: no references for this recording.
      return _finishWithoutReferences(local, from: next);
    }

    // Wave 2: everything else in parallel, with a clip for every speaker.
    final refList = [for (final s in speakers) refs[s]!];
    final known = speakers.toSet();
    final needsLink = <int>{};
    await _parallel(List.generate(totalChunks - next, (j) => next + j), (i) async {
      TranscriptionResult r;
      try {
        r = await _transcribe(i, refList);
      } on TranscriptionException catch (e) {
        if (e.statusCode != 400) rethrow;
        // References rejected: plain request, linked afterwards.
        r = await _transcribe(i, null);
        needsLink.add(i);
      }
      local[i] = r;
      if (!needsLink.contains(i) &&
          SpeakerLinker.localSpeakers(r).every(known.contains)) {
        global[i] = r;
        onChunkReady?.call(i, r, false);
      }
    });

    // In order: link chunks that lost their references, name new voices.
    for (var i = next; i < totalChunks; i++) {
      if (global[i] != null) continue;
      if (needsLink.contains(i)) {
        final linked = await _linkOne(global[i - 1]!, local[i]!, i, speakers);
        global[i] = linked.chunk;
        boundaries[i] = linked.link;
        speakers.addAll(linked.link.newSpeakers);
        if (linked.link.uncertain) unlinked.addAll(linked.link.newSpeakers);
      } else {
        // Came back with a label we didn't name: a new person, unless it
        // speaks under 2 s in total (a stray label) → Unknown.
        final rename = <String, String>{};
        final strays = <String, String>{};
        for (final l in SpeakerLinker.localSpeakers(local[i]!)) {
          if (speakers.contains(l)) continue;
          if (SpeakerLinker.isStrayVoice(local[i]!, l)) {
            strays[l] = SpeakerLinker.unknownLabel;
            continue;
          }
          final g = _fresh(speakers);
          rename[l] = g;
          speakers.add(g);
        }
        global[i] = SpeakerLinker.relabel(local[i]!, {...rename, ...strays});
        boundaries[i] = BoundaryLink(
          chunkIndex: i,
          startSec: _starts[i],
          mapping: {
            for (final l in SpeakerLinker.localSpeakers(local[i]!))
              if (!strays.containsKey(l)) l: rename[l] ?? l,
          },
          newSpeakers: rename.values.toList(),
          confidence: 1,
          uncertain: false,
          source: 'refs',
        );
      }
      onChunkReady?.call(i, global[i]!, false);
    }

    return ChunkRunOutput(
      [for (final g in global) g!],
      SpeakerLinks(
        source: 'refs',
        speakers: speakers,
        unlinked: unlinked,
        boundaries: [
          for (var k = 1; k < totalChunks; k++)
            boundaries[k] ??
                BoundaryLink(
                  chunkIndex: k,
                  startSec: _starts[k],
                  mapping: const {},
                  confidence: 1,
                  uncertain: false,
                  source: 'refs',
                ),
        ],
      ),
      _inTokens,
      _outTokens,
    );
  }

  /// Joins [next] (local labels) onto [prev] (global labels). Without a
  /// linker (or if it throws) every voice in [next] becomes a new, flagged
  /// speaker.
  Future<({TranscriptionResult chunk, BoundaryLink link})> _linkOne(
    TranscriptionResult prev,
    TranscriptionResult next,
    int k,
    List<String> speakers,
  ) async {
    final linker = this.linker;
    if (linker != null) {
      try {
        final lp = await linker.linkPair(prev, next, chunkIndex: k, startSec: _starts[k]);
        _inTokens += lp.inputTokens;
        _outTokens += lp.outputTokens;
        // linkPair only avoids letters used in [prev]; keep new people clear
        // of every earlier speaker too.
        final rename = <String, String>{};
        final taken = [...speakers];
        for (final g in lp.link.newSpeakers) {
          if (taken.contains(g)) {
            final f = _fresh(taken);
            rename[g] = f;
            taken.add(f);
          } else {
            taken.add(g);
          }
        }
        if (rename.isEmpty) return (chunk: lp.next, link: lp.link);
        return (
          chunk: SpeakerLinker.relabel(lp.next, rename),
          link: BoundaryLink(
            chunkIndex: k,
            startSec: _starts[k],
            mapping: lp.link.mapping.map((l, g) => MapEntry(l, rename[g] ?? g)),
            newSpeakers: [for (final g in lp.link.newSpeakers) rename[g] ?? g],
            confidence: lp.link.confidence,
            uncertain: lp.link.uncertain,
            evidence: lp.link.evidence,
            source: lp.link.source,
          ),
        );
      } catch (e) {
        if (kDebugMode) debugPrint('[Speakers] link of chunk ${k + 1} failed: $e');
      }
    }
    final taken = [...speakers];
    final mapping = <String, String>{};
    final strays = <String, String>{};
    for (final l in SpeakerLinker.localSpeakers(next)) {
      if (SpeakerLinker.isStrayVoice(next, l)) {
        strays[l] = SpeakerLinker.unknownLabel;
        continue;
      }
      final g = _fresh(taken);
      taken.add(g);
      mapping[l] = g;
    }
    return (
      chunk: SpeakerLinker.relabel(next, {...mapping, ...strays}),
      link: BoundaryLink(
        chunkIndex: k,
        startSec: _starts[k],
        mapping: mapping,
        newSpeakers: mapping.values.toList(),
        confidence: 0,
        uncertain: true,
        source: 'none',
      ),
    );
  }

  Future<ChunkRunOutput> _finishWithoutReferences(List<TranscriptionResult?> local, {required int from}) async {
    final linker = this.linker;
    // Warm-up chunks (1..from-1) were shown with labels the fallback redoes.
    final provisional = linker != null || from > 1;
    await _parallel(List.generate(totalChunks - from, (j) => from + j), (i) async {
      local[i] = await _transcribe(i, null);
      onChunkReady?.call(i, local[i]!, provisional);
    });
    final chunks = [for (final c in local) c!];
    if (linker != null) {
      final r = await linker.link(chunks, chunkStartSec: _starts);
      _inTokens += r.inputTokens;
      _outTokens += r.outputTokens;
      return ChunkRunOutput(r.chunks, r.links, _inTokens, _outTokens);
    }
    final speakers = <String>[];
    for (final c in chunks) {
      for (final s in SpeakerLinker.localSpeakers(c)) {
        if (!speakers.contains(s)) speakers.add(s);
      }
    }
    return ChunkRunOutput(
      chunks,
      totalChunks <= 1
          ? SpeakerLinks.single(speakers)
          : SpeakerLinks.none(speakers: speakers, chunkStartSec: _starts),
      _inTokens,
      _outTokens,
    );
  }

  static String _fresh(List<String> taken) {
    for (var i = 0;; i++) {
      var n = i;
      var out = '';
      do {
        out = String.fromCharCode(65 + n % 26) + out;
        n = n ~/ 26 - 1;
      } while (n >= 0);
      if (!taken.contains(out)) return out;
    }
  }
}

/// The audio couldn't be read or split before anything was uploaded.
class AudioPreparationException implements Exception {
  final String message;

  /// The part that couldn't be cut out of the recording (seconds from its
  /// start), when the split failed there ([TranscriptionService] then sends
  /// nothing: a part left out would shift every later part's times).
  final ({int from, int to})? part;

  AudioPreparationException(this.message, {this.part});

  @override
  String toString() => 'AudioPreparationException: $message';
}

class TranscriptionProgress {
  final TranscriptionPhase phase;
  final double progress; // 0.0 - 1.0
  final int currentChunk;
  final int totalChunks;
  final int completedChunks;

  /// Parts sent but not answered yet (chunked jobs only).
  final int activeChunks;

  /// A part is waiting out Gemini's rate limit (a 429 it will resend).
  final bool rateLimited;

  /// The job runs on this phone (1.1.8): [phase] is processing and
  /// [progress] the whole job's 0..1; nothing is uploaded and no server is
  /// waited for.
  final bool onDevice;

  /// The phone job waits for a stopped one to end (PhoneSpeechRuns).
  final bool isWaitingForStopped;

  static const rateLimitLabel = 'Waiting for Gemini (rate limit)…';
  static const onDeviceLabel = 'Transcribing on this phone...';

  const TranscriptionProgress({
    required this.phase,
    required this.progress,
    this.currentChunk = 0,
    this.totalChunks = 1,
    this.completedChunks = 0,
    this.activeChunks = 0,
    this.rateLimited = false,
    this.onDevice = false,
    this.isWaitingForStopped = false,
  });

  /// This progress with [rateLimited] set to [value].
  TranscriptionProgress withRateLimited(bool value) => value == rateLimited
      ? this
      : TranscriptionProgress(
          phase: phase,
          progress: progress,
          currentChunk: currentChunk,
          totalChunks: totalChunks,
          completedChunks: completedChunks,
          activeChunks: activeChunks,
          rateLimited: value,
          onDevice: onDevice,
          isWaitingForStopped: isWaitingForStopped,
        );

  /// 0..1 across the whole job (for "Transcribing 42%"). [progress] restarts
  /// per phase and, for one file, sits at 0 while the server works, so the
  /// phases get fixed bands: split 0–3 %, upload+server 3–97 %, merge 97–100 %.
  /// A single file's upload fills 3–40 %; the wait for the server is the
  /// remaining band, which the caller can ease through over time.
  double get overallFraction {
    final p = progress.clamp(0.0, 1.0);
    // The phone reports real progress: kept just under 100 % until done.
    if (onDevice) return p >= 1.0 ? 1.0 : 0.99 * p;
    switch (phase) {
      case TranscriptionPhase.splitting:
        return 0.03 * p;
      case TranscriptionPhase.uploading:
        return totalChunks > 1 ? 0.03 + 0.94 * p : 0.03 + 0.37 * p;
      case TranscriptionPhase.processing:
        if (totalChunks > 1) return 0.03 + 0.94 * p;
        return p >= 1.0 ? 0.97 : 0.40;
      case TranscriptionPhase.merging:
        return 0.97 + 0.03 * p;
    }
  }

  /// A single-file upload is done and the server is working (no progress
  /// events arrive until it answers).
  bool get isAwaitingServer =>
      !onDevice && totalChunks <= 1 && phase == TranscriptionPhase.processing && progress < 1.0;

  /// Where [overallFraction] may drift to, by time alone, while the server
  /// works between events; null when nothing is pending. One file: up to
  /// 95 %. Parts: just short of the point where the parts in flight are done,
  /// so a part that takes minutes still moves the bar without overshooting.
  double? get easeCeiling {
    if (isAwaitingServer) return 0.95;
    if (totalChunks <= 1 || phase != TranscriptionPhase.processing) return null;
    if (completedChunks >= totalChunks) return null;
    final inFlight = activeChunks.clamp(1, totalChunks - completedChunks);
    return 0.03 + 0.94 * (completedChunks + 0.95 * inFlight) / totalChunks;
  }

  String get label {
    if (rateLimited) return rateLimitLabel;
    if (isWaitingForStopped) return AppText.finishingStoppedTranscription;
    if (onDevice) return onDeviceLabel;
    switch (phase) {
      case TranscriptionPhase.splitting:
        return 'Splitting audio...';
      case TranscriptionPhase.uploading:
        return totalChunks > 1
            ? 'Uploading chunks ($completedChunks/$totalChunks done)...'
            : 'Uploading...';
      case TranscriptionPhase.processing:
        return totalChunks > 1
            ? 'Transcribing ($completedChunks/$totalChunks done)...'
            : 'Transcribing... (this may take a moment)';
      case TranscriptionPhase.merging:
        return 'Merging results...';
    }
  }
}

class TranscriptionService {
  TranscriptionService({@visibleForTesting this.splitAudioForTest});

  /// Stands in for the ffmpeg split in tests: (path, durationSec, chunkSec)
  /// → chunk file paths.
  final Future<List<String>> Function(String path, int durationSec, int chunkSec)? splitAudioForTest;

  static const _uuid = Uuid();

  /// Seconds of the recording in requests that came back, so were paid for
  /// (a part on its way when the job is stopped is waited for, and billed).
  /// A stopped job logs this ([logStoppedTranscriptionUsage]); a finished
  /// one logs the whole recording.
  double answeredSeconds = 0;

  /// The speaker linker's tokens in requests that came back, so paid for
  /// (warm-up pairs too); logged by a stopped job like [answeredSeconds]. A
  /// finished one logs the result's link tokens.
  ({int input, int output}) answeredLinkTokens = (input: 0, output: 0);

  /// Seconds of the recording in parts taken from [KeptChunkAnswers]: not
  /// sent by this run, already logged by the one that sent them.
  int reusedSeconds = 0;

  /// One of those parts was answered without its names check
  /// ([TranscriptionResult.voicesMissed]).
  bool reusedVoicesMissed = false;

  /// Requests sent and not answered yet. A Stop doesn't cancel them, so they
  /// still answer and are billed (the Stop's toast says so).
  int get partsInFlight => _partsInFlight;
  int _partsInFlight = 0;

  /// The recording's parts in this run (1 when sent whole; 0 until split),
  /// and how many have answered or were reused from [KeptChunkAnswers]. With
  /// [partsInFlight] they tell the Stop's toast whether every part was sent.
  int get partsTotal => _partsTotal;
  int _partsTotal = 0;
  int get partsAnswered => _partsAnswered;
  int _partsAnswered = 0;

  /// Tries in all and the first backoff, doubling (app.json: 4 tries, 5/10/20 s).
  static int get _maxAttempts => appTuning.transcriptionRetryMaxAttempts;
  static Duration get _firstRetryDelay => appTuning.transcriptionRetryFirstDelay;

  /// Calls the API, retrying transient failures (timeouts, dropped
  /// connections, 429, 5xx) with exponential backoff. Anything else rethrows.
  /// [stop] is asked before every attempt (so a stopped job starts no new
  /// part and never resends one) and cuts the backoff short.
  Future<TranscriptionResult> _transcribeWithRetry(
    TranscriptionClient client,
    String filePath, {
    required String label,
    void Function(double progress)? onUploadProgress,
    List<SpeakerReference>? knownSpeakers,
    TranscriptionStop? stop,
  }) async {
    var attempt = 0;
    while (true) {
      attempt++;
      await stop?.throwIfStopped();
      try {
        final c = client;
        _partsInFlight++;
        try {
          if (knownSpeakers != null && knownSpeakers.isNotEmpty && c is SpeakerReferenceTranscriptionClient) {
            return SpeakerLinker.tidyLabels(await c.transcribe(filePath,
                onUploadProgress: onUploadProgress, knownSpeakers: knownSpeakers));
          }
          return SpeakerLinker.tidyLabels(await client.transcribe(
            filePath,
            onUploadProgress: onUploadProgress,
          ));
        } finally {
          _partsInFlight--;
        }
      } on TranscriptionException catch (e) {
        if (!e.isRetryable || attempt >= _maxAttempts) rethrow;
        final delay = e.retryAfter ?? _firstRetryDelay * (1 << (attempt - 1));
        _log('[Transcription] $label attempt $attempt failed ($e), retrying in ${delay.inSeconds}s');
        await sleepUnlessStopped(delay, stop);
      }
    }
  }

  Future<TranscriptionResult> transcribe(
    String audioFilePath,
    TranscriptionClient client, {
    AppDatabase? database,
    String? recordingId,
    int? durationMs,
    int maxConcurrent = 15,
    void Function(TranscriptionProgress)? onProgress,
    PartialSegmentsCallback? onPartialSegments,
    SpeakerLinker? speakerLinker,
    TranscriptionStop? stop,
    Map<String, String>? voiceNames,
    KeptChunkAnswers? keep,
  }) async {
    if (client is LocalTranscriptionClient) {
      return _transcribeOnDevice(audioFilePath, client,
          database: database, recordingId: recordingId, onProgress: onProgress, stop: stop, voiceNames: voiceNames);
    }
    final durationSec = durationMs != null
        ? (durationMs / 1000).round()
        : await _getAudioDuration(audioFilePath);

    final fileSize = await File(audioFilePath).length();
    _log('[Transcription] duration=${durationSec}s, fileSize=${(fileSize / 1024 / 1024).toStringAsFixed(1)}MB, path=$audioFilePath');

    if (durationSec <= client.maxChunkSeconds + appTuning.singleRequestSlackSeconds &&
        (fileSize <= client.maxUploadBytes || durationSec == 0)) {
      _log('[Transcription] Using single-file path');
      return _transcribeSingle(audioFilePath, client,
          durationSec: durationSec,
          database: database,
          recordingId: recordingId,
          onProgress: onProgress,
          stop: stop,
          voiceNames: voiceNames);
    }

    var chunkSec = client.maxChunkSeconds;
    final bytesPerSec = fileSize / durationSec;
    if (bytesPerSec * chunkSec > client.maxUploadBytes) {
      chunkSec = (client.maxUploadBytes / bytesPerSec).floor().clamp(60, client.maxChunkSeconds);
    }

    _log('[Transcription] Using chunked path (${(durationSec / chunkSec).ceil()} chunks of ${chunkSec}s, maxConcurrent=$maxConcurrent)');
    return _transcribeChunked(audioFilePath, client, durationSec, chunkSec,
        database: database,
        recordingId: recordingId,
        maxConcurrent: maxConcurrent,
        onProgress: onProgress,
        onPartialSegments: onPartialSegments,
        speakerLinker: speakerLinker,
        stop: stop,
        voiceNames: voiceNames,
        keep: keep);
  }

  /// With people picked ([voiceNames]: profile id → name), the voice labels
  /// become the saved speakers ([VoiceLabelFinalizer]); else as it is.
  static (TranscriptionResult, VoiceMatches?) _finalize(TranscriptionResult result, Map<String, String>? voiceNames) {
    if (voiceNames == null) return (result, null);
    final (named, matches) = VoiceLabelFinalizer.finalize(result, voiceNames);
    return (named, matches);
  }

  /// The whole recording on the phone in one go (1.1.8): no split, no
  /// upload, no retries. The client builds the turns itself (CJK-aware), so
  /// [TranscriptTurns.apply] is skipped; picked people are named as on the
  /// cloud path ([_finalize]).
  Future<TranscriptionResult> _transcribeOnDevice(
    String audioFilePath,
    LocalTranscriptionClient client, {
    AppDatabase? database,
    String? recordingId,
    void Function(TranscriptionProgress)? onProgress,
    TranscriptionStop? stop,
    Map<String, String>? voiceNames,
  }) async {
    void report(double fraction) => onProgress
        ?.call(TranscriptionProgress(phase: TranscriptionPhase.processing, progress: fraction, onDevice: true));
    final result = await client.transcribeOnDevice(audioFilePath, onProgress: report, stop: stop);
    final (turns, matches) = _finalize(result, voiceNames);
    // Deleted or stopped meanwhile: nothing is saved.
    await stop?.beginSave();
    if (database != null && recordingId != null) {
      await _saveToDatabase(database, recordingId, turns, voiceMatches: matches);
    }
    report(1);
    return turns;
  }

  Future<TranscriptionResult> _transcribeSingle(
    String audioFilePath,
    TranscriptionClient client, {
    required int durationSec,
    AppDatabase? database,
    String? recordingId,
    void Function(TranscriptionProgress)? onProgress,
    TranscriptionStop? stop,
    Map<String, String>? voiceNames,
  }) async {
    bool uploadComplete = false;
    final stopwatch = Stopwatch()..start();
    _partsTotal = 1;

    // "Uploading" only once there is something to send: a provider that
    // converts the file, or a voice lead-in put in front (FFmpeg, seconds
    // on a phone), keeps the card on "Preparing audio" until then.
    final prepared = await client.prepareUpload(audioFilePath);
    _log('[Transcription] Audio ready to send in ${stopwatch.elapsedMilliseconds}ms');
    onProgress?.call(const TranscriptionProgress(
      phase: TranscriptionPhase.uploading,
      progress: 0.0,
    ));

    final TranscriptionResult result;
    try {
      result = await _transcribeWithRetry(
        client,
        prepared.path,
        label: 'single file',
        stop: stop,
        onUploadProgress: (p) {
          if (p >= 1.0 && !uploadComplete) {
            uploadComplete = true;
            _log('[Transcription] Upload complete in ${stopwatch.elapsedMilliseconds}ms, waiting for server...');
            onProgress?.call(const TranscriptionProgress(
              phase: TranscriptionPhase.processing,
              progress: 0.0,
            ));
          } else if (!uploadComplete) {
            onProgress?.call(TranscriptionProgress(
              phase: TranscriptionPhase.uploading,
              progress: p,
            ));
          }
        },
      );
      answeredSeconds += durationSec;
      _partsAnswered++;
    } finally {
      await prepared.dispose();
    }

    _log('[Transcription] Server response received in ${stopwatch.elapsedMilliseconds}ms total');
    final (turns, matches) = _finalize(TranscriptTurns.apply(result), voiceNames);

    // Stopped while the answer was on its way (a Stop tap, recording
    // deleted, data use withdrawn): nothing is saved.
    await stop?.beginSave();
    if (database != null && recordingId != null) {
      await _saveToDatabase(database, recordingId, turns, voiceMatches: matches);
    }

    onProgress?.call(const TranscriptionProgress(
      phase: TranscriptionPhase.processing,
      progress: 1.0,
    ));

    return turns;
  }

  Future<TranscriptionResult> _transcribeChunked(
    String audioFilePath,
    TranscriptionClient client,
    int durationSec,
    int chunkSec, {
    AppDatabase? database,
    String? recordingId,
    int maxConcurrent = 15,
    void Function(TranscriptionProgress)? onProgress,
    PartialSegmentsCallback? onPartialSegments,
    SpeakerLinker? speakerLinker,
    TranscriptionStop? stop,
    Map<String, String>? voiceNames,
    KeptChunkAnswers? keep,
  }) async {
    // Phase 1: Split audio
    onProgress?.call(const TranscriptionProgress(
      phase: TranscriptionPhase.splitting,
      progress: 0.0,
    ));

    final splitStopwatch = Stopwatch()..start();
    final chunks = await (splitAudioForTest ?? _splitAudio)(audioFilePath, durationSec, chunkSec);
    final totalChunks = chunks.length;
    _log('[Transcription] Split into $totalChunks chunks in ${splitStopwatch.elapsedMilliseconds}ms');
    // Every ffmpeg split failed (unreadable / corrupt file). Without this the
    // worker count below would clamp(1, 0) and throw an ArgumentError.
    if (totalChunks == 0) {
      throw AudioPreparationException('Could not split the audio file into parts for upload.');
    }
    // Part i must start at i * chunkSec: its times, its length and its
    // place in the transcript all come from that. A shorter list would put
    // every later part at the wrong time and leave a stretch untranscribed.
    final expectedChunks = (durationSec / chunkSec).ceil();
    if (totalChunks != expectedChunks) {
      throw AudioPreparationException('Split gave $totalChunks parts, expected $expectedChunks.');
    }

    _partsTotal = totalChunks;
    onProgress?.call(TranscriptionProgress(
      phase: TranscriptionPhase.splitting,
      progress: 1.0,
      totalChunks: totalChunks,
    ));

    // Phase 2: Transcribe chunks (rolling window; with voice references the
    // first chunk(s) run alone first, see SpeakerAwareChunkRunner).
    int completedChunks = 0;
    int activeChunks = 0;
    final inOrder = InOrderChunkCollector(totalChunks: totalChunks, chunkSeconds: chunkSec);
    final refsDir = '${File(chunks.first).parent.path}/refs';

    Future<TranscriptionResult> transcribeChunk(int i, List<SpeakerReference>? refs) async {
      // The last part may be shorter.
      final partSeconds = (durationSec - i * chunkSec).clamp(0, chunkSec);
      // Answered before this job went offline: paid for and logged then.
      final kept = keep?.answerFor(i, refs);
      if (kept != null) {
        reusedSeconds += partSeconds;
        reusedVoicesMissed |= kept.voicesMissed;
        _partsAnswered++;
        completedChunks++;
        onProgress?.call(TranscriptionProgress(
          phase: TranscriptionPhase.processing,
          progress: completedChunks / totalChunks,
          currentChunk: completedChunks,
          totalChunks: totalChunks,
          completedChunks: completedChunks,
          activeChunks: activeChunks,
        ));
        return kept;
      }
      // Part work is reported as one phase ("Transcribing x/n"): parts upload
      // and wait in parallel, and with voice references the next part starts
      // only after the first, so an "Uploading" phase per part would flip the
      // label back after "Transcribing".
      bool chunkUploadComplete = false;
      var inFlight = true;
      activeChunks++;
      onProgress?.call(TranscriptionProgress(
        phase: TranscriptionPhase.processing,
        progress: completedChunks / totalChunks,
        currentChunk: i + 1,
        totalChunks: totalChunks,
        completedChunks: completedChunks,
        activeChunks: activeChunks,
      ));
      // Converted one chunk at a time, immediately before its upload: a 1.5h
      // recording would be ~260 MB of WAV if every chunk were prepared up front.
      PreparedAudio? prepared;
      try {
        prepared = await client.prepareUpload(chunks[i]);
        final result = await _transcribeWithRetry(
          client,
          prepared.path,
          label: 'chunk ${i + 1}/$totalChunks${refs == null ? '' : ' (${refs.length} voices)'}',
          knownSpeakers: refs,
          stop: stop,
          onUploadProgress: (p) {
            if (p >= 1.0 && !chunkUploadComplete) {
              chunkUploadComplete = true;
              onProgress?.call(TranscriptionProgress(
                phase: TranscriptionPhase.processing,
                progress: completedChunks / totalChunks,
                currentChunk: i + 1,
                totalChunks: totalChunks,
                completedChunks: completedChunks,
                activeChunks: activeChunks,
              ));
            } else if (!chunkUploadComplete) {
              // A part's upload takes seconds and the server minutes, so the
              // upload is a tenth of the part; the ease covers the rest.
              onProgress?.call(TranscriptionProgress(
                phase: TranscriptionPhase.processing,
                progress: (completedChunks + (p * 0.1)) / totalChunks,
                currentChunk: i + 1,
                totalChunks: totalChunks,
                completedChunks: completedChunks,
                activeChunks: activeChunks,
              ));
            }
          },
        );
        inFlight = false;
        keep?.keep(i, refs, result);
        answeredSeconds += partSeconds;
        _partsAnswered++;
        activeChunks--;
        completedChunks++;
        onProgress?.call(TranscriptionProgress(
          phase: TranscriptionPhase.processing,
          progress: completedChunks / totalChunks,
          currentChunk: completedChunks,
          totalChunks: totalChunks,
          completedChunks: completedChunks,
          activeChunks: activeChunks,
        ));
        return result;
      } catch (e) {
        _log('[Transcription] chunk ${i + 1}/$totalChunks failed: $e');
        rethrow;
      } finally {
        if (inFlight) activeChunks--;
        await prepared?.dispose();
      }
    }

    final referenceClient =
        client is SpeakerReferenceTranscriptionClient ? client : null;
    final runner = SpeakerAwareChunkRunner(
      totalChunks: totalChunks,
      chunkSeconds: chunkSec,
      maxConcurrent: maxConcurrent.clamp(1, client.maxConcurrentRequests),
      useReferences: referenceClient != null,
      maxReferences: referenceClient?.maxSpeakerReferences ?? 0,
      transcribeChunk: transcribeChunk,
      extractReferences: (i, chunk) =>
          ReferenceExtractor.extract(chunks[i], chunk, outDir: refsDir, tag: '$i'),
      linker: speakerLinker,
      onChunkReady: onPartialSegments == null
          ? null
          : (i, chunk, provisional) {
              final released = inOrder.add(i, chunk);
              if (released.isNotEmpty) {
                // Known voices by name, never their `vp:` labels.
                onPartialSegments(voiceNames == null ? released : VoiceLabelFinalizer.showNames(released, voiceNames),
                    inOrder.chunksInOrder, totalChunks, provisional);
              }
            },
    );

    final ChunkRunOutput output;
    try {
      output = await runner.run();
    } finally {
      answeredLinkTokens = runner.answeredLinkTokens;
      for (final chunk in chunks) {
        final file = File(chunk);
        if (await file.exists()) await file.delete();
      }
      final refs = Directory(refsDir);
      if (await refs.exists()) await refs.delete(recursive: true);
      // The run's own folder ([_splitAudio]), once empty.
      if (splitAudioForTest == null) {
        final dir = Directory(File(chunks.first).parent.path);
        if (await dir.exists() && await dir.list().isEmpty) await dir.delete();
      }
    }

    // Phase 3: Merge results
    onProgress?.call(TranscriptionProgress(
      phase: TranscriptionPhase.merging,
      progress: 0.5,
      totalChunks: totalChunks,
    ));

    final chunkOffsets = {for (var i = 0; i < totalChunks; i++) i: i * chunkSec.toDouble()};
    final mergedText = _mergeResults(output.chunks, chunkOffsets);
    final (merged, matches) = _finalize(
        TranscriptionResult(
          fullText: mergedText.fullText,
          segments: mergedText.segments,
          speakerLinks: output.links,
          linkInputTokens: output.linkInputTokens,
          linkOutputTokens: output.linkOutputTokens,
        ),
        voiceNames);

    await stop?.beginSave();
    if (database != null && recordingId != null) {
      await _saveToDatabase(database, recordingId, merged, voiceMatches: matches);
    }

    onProgress?.call(TranscriptionProgress(
      phase: TranscriptionPhase.merging,
      progress: 1.0,
      totalChunks: totalChunks,
    ));

    return merged;
  }

  Future<int> _getAudioDuration(String filePath) async =>
      (await AudioTools.instance.probeSeconds(filePath))?.round() ?? 0;

  Future<List<String>> _splitAudio(String filePath, int durationSec, int chunkSec) async {
    final tempDir = await getTemporaryDirectory();
    // A folder of its own per run: a stopped run whose last part is still
    // on its way deletes its parts when that part answers, which must not
    // take the parts of a run started since (the same recording, or
    // another one alongside).
    final chunksDir = Directory('${tempDir.path}/$transcriptionChunksFolder/${_uuid.v4()}');
    await chunksDir.create(recursive: true);

    final numChunks = (durationSec / chunkSec).ceil();
    final chunks = <String>[];

    try {
      for (int i = 0; i < numChunks; i++) {
        final startSec = i * chunkSec;
        final outputPath = '${chunksDir.path}/chunk_$i.m4a';

        // -ss BEFORE -i seeks via the container index instead of demuxing and
        // discarding everything up to the start point, so splitting stays linear
        // in file length instead of quadratic in the number of chunks.
        // A failed copy re-encodes; a failed seek (a damaged index) last
        // decodes from the start up to the part (-ss after -i): slow, but it
        // doesn't need the index.
        final attempts = [
          ['-y', '-ss', '$startSec', '-i', filePath, '-t', '$chunkSec', '-c', 'copy', outputPath],
          ['-y', '-ss', '$startSec', '-i', filePath, '-t', '$chunkSec', '-c:a', 'aac', '-b:a', '128k', outputPath],
          ['-y', '-i', filePath, '-ss', '$startSec', '-t', '$chunkSec', '-c:a', 'aac', '-b:a', '128k', outputPath],
        ];
        var cut = false;
        for (final args in attempts) {
          cut = await AudioTools.instance.ffmpegArgs(args);
          if (cut) break;
        }
        // Never left out: every later part would get this one's times.
        if (!cut) {
          final endSec = (startSec + chunkSec).clamp(startSec, durationSec);
          throw AudioPreparationException('Could not cut part ${i + 1} of $numChunks (${startSec}s-${endSec}s).',
              part: (from: startSec, to: endSec));
        }
        chunks.add(outputPath);
      }
    } on AudioPreparationException {
      // Nothing is sent, so the parts cut so far go too.
      if (await chunksDir.exists()) await chunksDir.delete(recursive: true);
      rethrow;
    }

    return chunks;
  }

  TranscriptionResult _mergeResults(
    List<TranscriptionResult> results,
    Map<int, double> chunkOffsets,
  ) {
    final allSegments = <TranscriptionSegment>[];
    final fullTextBuffer = StringBuffer();

    for (int i = 0; i < results.length; i++) {
      final result = results[i];
      final offset = chunkOffsets[i] ?? 0.0;

      if (i > 0 && fullTextBuffer.isNotEmpty) fullTextBuffer.write(' ');
      fullTextBuffer.write(result.fullText);

      // Turns per chunk, so none spans a boundary (see TranscriptTurns).
      for (final seg in TranscriptTurns.merge(result.segments)) {
        allSegments.add(TranscriptionSegment(
          speaker: seg.speaker,
          start: seg.start + offset,
          end: seg.end + offset,
          text: seg.text,
        ));
      }
    }

    return TranscriptionResult(
      fullText: fullTextBuffer.toString(),
      segments: allSegments,
    );
  }

  Future<void> _saveToDatabase(
    AppDatabase database,
    String recordingId,
    TranscriptionResult result, {
    VoiceMatches? voiceMatches,
  }) async {
    final transcriptId = _uuid.v4();

    // One transaction with dropping Transcribe again's held transcript: the
    // run ends with the new transcript or, if it dies first, the old one.
    await database.transaction(() async {
      await database.insertTranscript(TranscriptsCompanion(
        id: Value(transcriptId),
        recordingId: Value(recordingId),
        fullText: Value(result.fullText),
        // How chunk labels were joined (null for a single request).
        speakerLinks: Value(result.speakerLinks?.encode()),
        // Speakers named from voice profiles (null when nobody was matched).
        voiceMatches: Value(voiceMatches?.encode()),
      ));

      if (result.segments.isNotEmpty) {
        final segmentEntries = result.segments.asMap().entries.map((entry) {
          final idx = entry.key;
          final seg = entry.value;
          return TranscriptSegmentsCompanion(
            transcriptId: Value(transcriptId),
            speakerId: Value(seg.speaker),
            speakerLabel: Value(seg.label ?? seg.speaker),
            startMs: Value((seg.start * 1000).round()),
            endMs: Value((seg.end * 1000).round()),
            segmentText: Value(seg.text),
            orderIndex: Value(idx),
          );
        }).toList();

        await database.insertSegments(segmentEntries);
      }

      // Only this job's own field: rewriting the whole row from a read made a
      // moment earlier could undo a rename (title and audio path) or a move
      // that landed in between. updateRecording is a no-op for a deleted row.
      await database.updateRecording(RecordingsCompanion(id: Value(recordingId), isTranscribed: const Value(true)));
      await database.dropHeldTranscript(recordingId, newTranscriptId: transcriptId);
    });
  }
}
