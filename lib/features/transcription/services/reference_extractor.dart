import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/audio/audio_tools.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';

import 'speaker_linker.dart';

/// One stretch of a chunk file, in seconds from the chunk's start.
@immutable
class ClipSpan {
  final double start;
  final double end;
  const ClipSpan(this.start, this.end);

  double get duration => end - start;

  @override
  bool operator ==(Object other) => other is ClipSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'ClipSpan($start–$end)';
}

/// The clip(s) chosen for one speaker's voice reference.
@immutable
class ReferencePlan {
  final String speaker;

  /// One span (the longest segment), or several to concatenate.
  final List<ClipSpan> spans;

  const ReferencePlan(this.speaker, this.spans);

  double get totalSeconds => spans.fold(0, (sum, s) => sum + s.duration);
}

/// Cuts 2–9.5 s voice references per speaker out of a finished chunk, for
/// OpenAI's `known_speaker_references[]`.
class ReferenceExtractor {
  static double get minSeconds => speechFactsOf(ApiProvider.openai).minReferenceMs! / 1000;

  /// OpenAI takes 1.2–10.0 s but refuses an AAC m4a cut to exactly 10.0 s
  /// (400 "must be between 1.2 and 10.0 seconds"; live test 2026-11-21), so
  /// references stay a bit under.
  static double get maxSeconds => speechFactsOf(ApiProvider.openai).maxReferenceMs! / 1000;

  /// Which audio to use per local speaker of [result] (pure; tested):
  /// - the longest single-speaker segment ≥ [minSec], clipped to [maxSec];
  /// - else that speaker's segments in time order, concatenated up to
  ///   [maxSec];
  /// - speakers with < [minSec] in total (and `Unknown`) get no plan.
  static Map<String, ReferencePlan> plan(
    TranscriptionResult result, {
    double? minSec,
    double? maxSec,
  }) {
    minSec ??= minSeconds;
    maxSec ??= maxSeconds;
    final bySpeaker = <String, List<TranscriptionSegment>>{};
    for (final s in result.segments) {
      final sp = s.speaker.trim();
      if (!SpeakerLinker.isSpeakerLabel(sp)) continue;
      if (s.end <= s.start) continue;
      bySpeaker.putIfAbsent(sp, () => []).add(s);
    }

    final plans = <String, ReferencePlan>{};
    for (final entry in bySpeaker.entries) {
      final segs = entry.value;
      TranscriptionSegment? longest;
      for (final s in segs) {
        if (longest == null || (s.end - s.start) > (longest.end - longest.start)) longest = s;
      }
      if (longest != null && longest.end - longest.start >= minSec) {
        final end = (longest.end - longest.start) > maxSec ? longest.start + maxSec : longest.end;
        plans[entry.key] = ReferencePlan(entry.key, [ClipSpan(longest.start, end)]);
        continue;
      }
      final spans = <ClipSpan>[];
      var total = 0.0;
      for (final s in [...segs]..sort((a, b) => a.start.compareTo(b.start))) {
        if (total >= maxSec) break;
        final take = (s.end - s.start).clamp(0.0, maxSec - total);
        spans.add(ClipSpan(s.start, s.start + take));
        total += take;
      }
      if (total >= minSec) plans[entry.key] = ReferencePlan(entry.key, spans);
    }
    return plans;
  }

  /// Cuts each plan from [chunkFile] into [outDir] (`-c copy`, so no
  /// re-encode) and returns the references keyed by speaker, named with the
  /// speaker label. A speaker whose cut fails is left out.
  static Future<Map<String, SpeakerReference>> extract(
    String chunkFile,
    TranscriptionResult result, {
    required String outDir,
    required String tag,
  }) async {
    final dir = Directory(outDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final ext = p.extension(chunkFile).isEmpty ? '.m4a' : p.extension(chunkFile);
    final refs = <String, SpeakerReference>{};

    for (final plan in ReferenceExtractor.plan(result).values) {
      final safe = plan.speaker.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
      final out = p.join(outDir, 'ref_${tag}_$safe$ext');
      try {
        final ok = plan.spans.length == 1
            ? await _cut(chunkFile, plan.spans.single, out)
            : await _concat(chunkFile, plan.spans, out, outDir, '${tag}_$safe');
        if (ok) refs[plan.speaker] = SpeakerReference(name: plan.speaker, filePath: out);
      } catch (e) {
        if (kDebugMode) debugPrint('[References] ${plan.speaker} cut failed: $e');
      }
    }
    return refs;
  }

  static Future<bool> _cut(String input, ClipSpan span, String out) async {
    final ok = await AudioTools.instance.ffmpegArgs([
      '-y', '-ss', span.start.toStringAsFixed(3), '-i', input, //
      '-t', span.duration.toStringAsFixed(3), '-c', 'copy', out,
    ]);
    return ok && await File(out).exists();
  }

  static Future<bool> _concat(
      String input, List<ClipSpan> spans, String out, String outDir, String tag) async {
    final parts = <String>[];
    try {
      for (var i = 0; i < spans.length; i++) {
        final part = p.join(outDir, 'part_${tag}_$i${p.extension(out)}');
        if (!await _cut(input, spans[i], part)) return false;
        parts.add(part);
      }
      final list = File(p.join(outDir, 'list_$tag.txt'));
      await list.writeAsString(parts.map((f) => "file '${f.replaceAll("'", r"'\''")}'").join('\n'));
      final ok = await AudioTools.instance.ffmpegArgs(['-y', '-f', 'concat', '-safe', '0', '-i', list.path, '-c', 'copy', out]);
      await list.delete();
      return ok && await File(out).exists();
    } finally {
      for (final f in parts) {
        final file = File(f);
        if (await file.exists()) await file.delete();
      }
    }
  }
}
