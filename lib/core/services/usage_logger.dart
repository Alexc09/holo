import 'package:drift/drift.dart' show Value;

import '../database/app_database.dart';
import '../utils/pricing.dart';

/// What a text-model usage row was for. [id] is what `usage_logs` stores and
/// the Usage page groups by: never rename one, old rows keep it.
enum UsageOp {
  summary('summary'),
  chat('chat'),

  /// Tags, and the gists made with them or by "Prepare older".
  tagging('tagging'),

  /// Speaker matching: the linker across chunks and Gemini's voice names.
  speakerLink('speaker_link');

  const UsageOp(this.id);
  final String id;
}

/// The one place that decides how a cost row looks (the Usage page totals
/// add these up). A row is never written by hand elsewhere.
///
/// Text rows are priced at the model that answered (`TextReply.billedModel`),
/// and its provider is derived from that id. Prompt caching (E10) adds its
/// cache-write and cache-read tokens to [textCost] and [text], so every row
/// and every cost shown next to an answer price them the same way.
abstract final class UsageLogger {
  /// What a text call costs, in USD. Callers that show a cost before the
  /// row is written (a chat answer) use this so the two always agree.
  static double textCost(String billedModel, int inputTokens, int outputTokens) =>
      ApiPricing.calculateChatCost(billedModel, inputTokens, outputTokens);

  /// Writes one text-model row and returns its cost. [recordingId] is null
  /// for a question across recordings.
  static Future<double> text(
    AppDatabase db,
    UsageOp op, {
    required String billedModel,
    required int inputTokens,
    required int outputTokens,
    required String? recordingId,
  }) async {
    final cost = textCost(billedModel, inputTokens, outputTokens);
    await db.insertUsageLog(UsageLogsCompanion(
      operationType: Value(op.id),
      model: Value(billedModel),
      provider: Value(ApiPricing.getProvider(billedModel)),
      inputTokens: Value(inputTokens),
      outputTokens: Value(outputTokens),
      costUsd: Value(cost),
      recordingId: Value(recordingId),
    ));
    return cost;
  }

  /// Writes one "transcription" row for [audioSeconds] of audio sent to the
  /// speech [model] and returns its cost.
  static Future<double> speech(
    AppDatabase db, {
    required String model,
    required int audioSeconds,
    required String recordingId,
  }) async {
    final cost = ApiPricing.calculateTranscriptionCost(audioSeconds, model: model);
    await db.insertUsageLog(UsageLogsCompanion(
      operationType: const Value('transcription'),
      model: Value(model),
      provider: Value(ApiPricing.getProvider(model)),
      audioDurationSeconds: Value(audioSeconds),
      costUsd: Value(cost),
      recordingId: Value(recordingId),
    ));
    return cost;
  }
}
