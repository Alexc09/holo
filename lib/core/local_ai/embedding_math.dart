// Vector maths for CAM++ voice embeddings on the phone: one copy for the
// speaker merge (local_pipeline.dart) and the speech engine's speaker
// centroids (local_speech_engine.dart). voice_match.dart (P2a) still has
// private copies of the same three functions; its owner can switch to these.
import 'dart:math' as math;

/// [v] scaled to length 1 (a zero vector stays as it is).
List<double> normalizedVector(List<double> v) {
  final length = math.sqrt(v.fold(0.0, (a, x) => a + x * x));
  return length == 0 ? List<double>.of(v) : [for (final x in v) x / length];
}

/// Cosine similarity of two embeddings of the same model; 0 when either is
/// all zeros. Embeddings of different lengths come from different models,
/// so they throw.
double cosine(List<double> a, List<double> b) {
  if (a.length != b.length) {
    throw ArgumentError('Voice embeddings differ in length: ${a.length} vs ${b.length}');
  }
  var dot = 0.0, normA = 0.0, normB = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }
  if (normA == 0 || normB == 0) return 0;
  return dot / (math.sqrt(normA) * math.sqrt(normB));
}

/// Mean of the L2-normalised [embeddings], normalised again; empty for none.
List<double> centroidOf(List<List<double>> embeddings) {
  if (embeddings.isEmpty) return const [];
  final dimensions = embeddings.first.length;
  final sum = List<double>.filled(dimensions, 0);
  for (final e in embeddings) {
    if (e.length != dimensions) {
      throw ArgumentError('Voice embeddings must all have $dimensions numbers, got ${e.length}');
    }
    final unit = normalizedVector(e);
    for (var i = 0; i < dimensions; i++) {
      sum[i] += unit[i];
    }
  }
  return normalizedVector(sum);
}
