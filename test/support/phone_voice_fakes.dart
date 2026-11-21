// Test kit (not a test file): phone voice naming without the phone's
// models. A speech engine with speakers and the picked people's clip
// embeddings, the recorded CAM++ voices of test/fixtures/
// phone_voice_embeddings.json, and small made-up voices.
import 'dart:convert';
import 'dart:io';

import 'package:holo/core/local_ai/local_pipeline.dart';
import 'package:holo/core/local_ai/local_speech_engine.dart';

/// A speech engine with speakers: [diar] turns, their [centroids], and each
/// picked person's clip embeddings from [clipsOf] (profile id → vectors).
class VoiceEngine implements LocalSpeechEngine {
  VoiceEngine({required this.diar, required this.centroids, this.clipsOf = const {}, this.asr});
  final List<DiarSeg> diar;

  /// The text; by default one line per turn, so each speaker has text.
  final List<AsrSeg>? asr;
  final Map<int, List<double>> centroids;
  final Map<String, List<List<double>>> clipsOf;
  LocalSpeechJob? job;

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    this.job = job;
    return LocalSpeechOutput(
      asr: asr ?? [for (final d in diar) AsrSeg(start: d.start, end: d.end, text: 'Line at ${d.start.round()} s.')],
      diar: diar,
      centroids: centroids,
      clipVectors: {
        for (final MapEntry(key: id, value: paths) in job.voiceClips.entries)
          if (clipsOf[id] case final vectors?) id: vectors.take(paths.length).toList(),
      },
    );
  }
}

/// One recorded case of the fixture: people (name → clip vectors) and the
/// recording's speakers (truth, speech seconds, centroid).
typedef RecordedCase = ({
  Map<String, List<List<double>>> people,
  List<({String truth, double seconds, List<double> centroid})> speakers,
});

RecordedCase recorded(String name) {
  final all = jsonDecode(File('test/fixtures/phone_voice_embeddings.json').readAsStringSync()) as Map<String, dynamic>;
  final c = (all['cases'] as Map<String, dynamic>)[name] as Map<String, dynamic>;
  List<double> vector(Object? v) => [for (final x in v as List) (x as num).toDouble()];
  return (
    people: {
      for (final e in (c['people'] as Map<String, dynamic>).entries) e.key: [for (final v in e.value as List) vector(v)],
    },
    speakers: [
      for (final s in (c['speakers'] as List).cast<Map<String, dynamic>>())
        (truth: s['truth'] as String, seconds: (s['seconds'] as num).toDouble(), centroid: vector(s['centroid'])),
    ],
  );
}

/// Turns for [secondsBySpeaker]: each speaker talks in one block, in order.
List<DiarSeg> turnsFor(List<double> secondsBySpeaker) {
  var t = 0.0;
  return [
    for (final (i, s) in secondsBySpeaker.indexed) DiarSeg(t, t += s, i),
  ];
}

/// A unit vector along [axis] of 4.
List<double> axis(int axis) => [for (var i = 0; i < 4; i++) i == axis ? 1.0 : 0.0];
