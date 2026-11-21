import 'dart:convert';

import 'package:drift/drift.dart';

import 'app_database.dart';

/// Per-recording chat messages and their stats.
extension ChatQueries on AppDatabase {
  // Chat queries
  Stream<List<ChatMessage>> watchChatMessages(String recordingId) =>
      (select(chatMessages)
            ..where((t) => t.recordingId.equals(recordingId))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .watch();

  Future<List<ChatMessage>> getChatMessages(String recordingId) =>
      (select(chatMessages)
            ..where((t) => t.recordingId.equals(recordingId))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();

  Future<int> insertChatMessage(ChatMessagesCompanion entry) =>
      into(chatMessages).insert(entry);

  /// Updates the message whose `id` is in [entry], present columns only
  /// (e.g. the partial `content` + `stopped: true` after "Stop generating").
  Future<int> updateChatMessage(ChatMessagesCompanion entry) =>
      (update(chatMessages)..where((t) => t.id.equals(entry.id.value))).write(entry);

  Future<int> deleteChatMessages(String recordingId) =>
      (delete(chatMessages)..where((t) => t.recordingId.equals(recordingId))).go();

  /// Lines were joined: citations of each [absorbed] line (key) now point at
  /// the line it joined (value), in this transcript's recording only.
  /// Returns the old `sources` of each changed message, for
  /// [restoreChatSources].
  Future<Map<String, String>> repointChatSources(String transcriptId, Map<int, int> absorbed) async {
    if (absorbed.isEmpty) return const {};
    return transaction(() async {
      final transcript = await (select(transcripts)..where((t) => t.id.equals(transcriptId))).getSingleOrNull();
      if (transcript == null) return const <String, String>{};
      final rows = await (select(chatMessages)
            ..where((t) => t.recordingId.equals(transcript.recordingId) & t.sources.isNotNull()))
          .get();
      final originals = <String, String>{};
      for (final m in rows) {
        final next = _repointed(m.sources!, absorbed);
        if (next == null) continue;
        await (update(chatMessages)..where((t) => t.id.equals(m.id))).write(ChatMessagesCompanion(sources: Value(next)));
        originals[m.id] = m.sources!;
      }
      return originals;
    });
  }

  /// [raw] with the [absorbed] ids replaced and duplicates dropped (first seen
  /// stays), or null when it cites none of them or isn't a JSON list.
  static String? _repointed(String raw, Map<int, int> absorbed) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! List || !decoded.any((e) => e is num && absorbed.containsKey(e.toInt()))) return null;
    return jsonEncode({for (final e in decoded) e is num ? absorbed[e.toInt()] ?? e : e}.toList());
  }

  /// Undo for [repointChatSources].
  Future<void> restoreChatSources(Map<String, String> originals) async {
    await transaction(() async {
      for (final e in originals.entries) {
        await (update(chatMessages)..where((t) => t.id.equals(e.key))).write(ChatMessagesCompanion(sources: Value(e.value)));
      }
    });
  }

  Future<ChatStats> getChatStats(String recordingId) async =>
      _chatStatsFrom(await getChatMessages(recordingId));

  Stream<ChatStats> watchChatStats(String recordingId) => watchChatMessages(recordingId).map(_chatStatsFrom);

  static ChatStats _chatStatsFrom(List<ChatMessage> messages) {
    var questions = 0;
    var cost = 0.0;
    for (final m in messages) {
      if (m.role == 'user') questions++;
      cost += m.costUsd ?? 0;
    }
    return ChatStats(questions: questions, costUsd: cost);
  }
}
