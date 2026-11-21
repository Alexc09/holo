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
/// and its provider is derived from that id. Prompt caching (E10, "Save on
/// follow-up questions") adds cache-write and cache-read tokens to
/// [textCost] and [text], priced at the model's cache rates, so every row
/// and every cost shown next to an answer price them the same way. Without
/// cache tokens both are exactly what they were before caching.
abstract final class UsageLogger {
  /// What a text call costs, in USD. Callers that show a cost before the
  /// row is written (a chat answer) use this so the two always agree.
  /// [inputTokens] are the uncached ones; [cacheWriteTokens] and
  /// [cacheReadTokens] the prompt-cache ones (`ApiPricing.calculateCacheCost`).
  static double textCost(String billedModel, int inputTokens, int outputTokens,
      {int cacheWriteTokens = 0, int cacheReadTokens = 0}) {
    final cost = ApiPricing.calculateChatCost(billedModel, inputTokens, outputTokens);
    if (cacheWriteTokens == 0 && cacheReadTokens == 0) return cost;
    return cost + ApiPricing.calculateCacheCost(billedModel, cacheWriteTokens, cacheReadTokens);
  }

  /// Writes one text-model row and returns its cost. [recordingId] is null
  /// for a question across recordings. The row's input tokens are all the
  /// input sent: [inputTokens] plus the cache-write and cache-read ones.
  static Future<double> text(
    AppDatabase db,
    UsageOp op, {
    required String billedModel,
    required int inputTokens,
    required int outputTokens,
    required String? recordingId,
    int cacheWriteTokens = 0,
    int cacheReadTokens = 0,
  }) async {
    final cost = textCost(billedModel, inputTokens, outputTokens,
        cacheWriteTokens: cacheWriteTokens, cacheReadTokens: cacheReadTokens);
    await db.insertUsageLog(UsageLogsCompanion(
      operationType: Value(op.id),
      model: Value(billedModel),
      provider: Value(ApiPricing.getProvider(billedModel)),
      inputTokens: Value(inputTokens + cacheWriteTokens + cacheReadTokens),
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
