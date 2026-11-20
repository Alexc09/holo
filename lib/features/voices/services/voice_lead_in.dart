import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:path/path.dart' as p;

import '../voice_limits.dart';
import 'voice_audio.dart';

/// One person to put in a lead-in: their clips in order.
class LeadInPersonInput {
  final String profileId;
  final String name;
  final List<String> clipPaths;

  const LeadInPersonInput({required this.profileId, required this.name, required this.clipPaths});
}

/// Where one clip sits in the lead-in, in seconds from its start.
class LeadInSpan {
  final String profileId;

  /// Index into that person's clip list.
  final int clipIndex;
  final double start, end;

  const LeadInSpan({required this.profileId, required this.clipIndex, required this.start, required this.end});

  @override
  String toString() => 'LeadInSpan($profileId#$clipIndex $start–$end)';
}

/// The layout of a lead-in: [A1] 1 s [A2] 1 s [A3] 3 s [B1] … 3 s, then the
/// recording. Times come from sample counts, so they are exact.
class LeadInPlan {
  final List<LeadInSpan> spans;

  /// Whole lead-in, trailing gap included: the recording starts here.
  final double seconds;
  final int sampleRate;

  const LeadInPlan({required this.spans, required this.seconds, required this.sampleRate});

  int get totalSamples => (seconds * sampleRate).round();

  /// People in order, clips as sample counts. Empty clips and people with
  /// none are left out (their clip indexes still count). [trailingGap] adds
  /// the 3 s before the recording (off for "Play as the AI hears it").
  static LeadInPlan compute(List<({String profileId, List<int> clipSamples})> people,
      {int sampleRate = 24000, bool trailingGap = true}) {
    int samples(int ms) => ms * sampleRate ~/ 1000;
    final spans = <LeadInSpan>[];
    var pos = 0;
    for (final person in people) {
      var first = true;
      for (var i = 0; i < person.clipSamples.length; i++) {
        final n = person.clipSamples[i];
        if (n <= 0) continue;
        if (first && spans.isNotEmpty) pos += samples(kVoiceGapPeopleMs);
        if (!first) pos += samples(kVoiceGapSameMs);
        spans.add(LeadInSpan(
            profileId: person.profileId, clipIndex: i, start: pos / sampleRate, end: (pos + n) / sampleRate));
        pos += n;
        first = false;
      }
    }
    if (spans.isNotEmpty && trailingGap) pos += samples(kVoiceGapRecordingMs);
    return LeadInPlan(spans: spans, seconds: pos / sampleRate, sampleRate: sampleRate);
  }
}

/// The voice samples played in front of every piece of a recording, so the
/// provider labels each known person's voice (see LeadInMapper).
class VoiceLeadIn {
  final String wavPath;
  final LeadInPlan plan;

  /// profileId → name.
  final Map<String, String> names;

  VoiceLeadIn({required this.wavPath, required this.plan, required this.names});

  /// Decodes every clip to 24 kHz mono PCM and writes one WAV in Dart:
  /// clips at their span's sample, silence as zero samples.
  static Future<VoiceLeadIn> build(List<LeadInPersonInput> people,
      {required String workDir, bool trailingGap = true}) async {
    await Directory(workDir).create(recursive: true);
    const rate = VoiceAudio.sampleRate;
    final pcm = <String, List<Uint8List>>{};
    for (final person in people) {
      pcm[person.profileId] = [
        for (final path in person.clipPaths) await VoiceAudio.decodePcm(path, sampleRate: rate, workDir: workDir),
      ];
    }
    final plan = LeadInPlan.compute([
      for (final person in people) (profileId: person.profileId, clipSamples: [for (final b in pcm[person.profileId]!) b.length ~/ 2]),
    ], sampleRate: rate, trailingGap: trailingGap);
    if (plan.spans.isEmpty) throw const VoiceAudioException('No voice clips to play');
    final wav = p.join(workDir, 'lead_in_${DateTime.now().microsecondsSinceEpoch}.wav');
    await File(wav).writeAsBytes(wavBytes(plan, pcm), flush: true);
    return VoiceLeadIn(wavPath: wav, plan: plan, names: {for (final person in people) person.profileId: person.name});
  }

  /// The WAV file for [plan]: header + zeros, each clip's PCM (16-bit LE
  /// mono, keyed by profileId, indexed by clip) copied in at its span.
  static Uint8List wavBytes(LeadInPlan plan, Map<String, List<Uint8List>> pcm) {
    final dataBytes = plan.totalSamples * 2;
    final out = Uint8List(44 + dataBytes)..setAll(0, VoiceAudio.wavHeader(dataBytes, sampleRate: plan.sampleRate));
    for (final span in plan.spans) {
      final clip = pcm[span.profileId]![span.clipIndex];
      final at = 44 + (span.start * plan.sampleRate).round() * 2;
      final n = ((span.end - span.start) * plan.sampleRate).round() * 2;
      out.setRange(at, at + n, clip);
    }
    return out;
  }

  /// [chunkPath] with this lead-in in front, at [outPath]. `.wav` → 16-bit
  /// PCM; anything else → AAC. Both mono 24 kHz, so the recording starts
  /// exactly at [LeadInPlan.seconds].
  Future<String> prependTo(String chunkPath, {required String outPath}) async {
    await Directory(p.dirname(outPath)).create(recursive: true);
    final codec = p.extension(outPath).toLowerCase() == '.wav'
        ? ['-c:a', 'pcm_s16le']
        : ['-c:a', 'aac', '-b:a', '64k'];
    const fmt = 'aresample=${VoiceAudio.sampleRate},aformat=sample_fmts=s16:channel_layouts=mono';
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-i', wavPath,
      '-i', chunkPath,
      '-filter_complex', '[0:a]$fmt[l];[1:a]$fmt[r];[l][r]concat=n=2:v=0:a=1[out]',
      '-map', '[out]',
      '-vn',
      '-ac', '1',
      '-ar', '${VoiceAudio.sampleRate}',
      ...codec,
      outPath,
    ]);
    if (!ReturnCode.isSuccess(await session.getReturnCode()) || !await File(outPath).exists()) {
      throw VoiceAudioException('Could not add the voice samples to $chunkPath');
    }
    return outPath;
  }

  Future<void> dispose() async {
    final f = File(wavPath);
    if (await f.exists()) await f.delete();
  }
}
