import 'dart:async';
import 'package:holo/core/config/custom_models.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Value;

import '../../../core/database/app_database.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/summary_language.dart';
import '../../chat/services/chat_service.dart';
import '../../chat/view_models/chat_view_model.dart';
import '../../home/providers/recordings_provider.dart';
import '../../transcription/providers/tag_provider.dart';
import '../../transcription/services/tag_service.dart';
import 'settings_provider.dart';
import '../widgets/data_use_disclosure.dart' show hasDataUseConsent;

/// The tag service every AI tagging run uses (bulk Retag here, the
/// recording page's Suggest tags / Retag); overridden in tests.
final tagServiceProvider = Provider<TagService>((ref) => TagService());

/// What an AI tagging run may return: the allowed tags (null when there are
/// none) and whether new tags are allowed. Null when it may return nothing
/// (no allowed tags and "Let AI suggest new tags" off): callers then make no
/// API call and show [noTagsAllowedMessage].
({List<String>? allowedTags, bool allowNew})? tagRunScope(SettingsState s) {
  if (s.configuredTags.isEmpty && !s.allowAiSuggestedTags) return null;
  return (allowedTags: s.configuredTags.isEmpty ? null : s.configuredTags, allowNew: s.allowAiSuggestedTags);
}

/// The toast for a tagging run [tagRunScope] refuses (message, sub).
const noTagsAllowedMessage = ('Add an allowed tag first', 'Or turn on “Let AI suggest new tags”');

class RetagState {
  final bool isRunning;
  final int total;
  /// While running: recordings processed so far. When done: recordings
  /// re-tagged successfully.
  final int completed;
  /// Recordings whose call failed; they keep the tags they had.
  final int failed;
  final double totalCost;
  final String? error;
  /// First failure's message, shown when some or all calls failed.
  final String? failureDetail;
  final bool isDone;

  const RetagState({
    this.isRunning = false,
    this.total = 0,
    this.completed = 0,
    this.failed = 0,
    this.totalCost = 0,
    this.error,
    this.failureDetail,
    this.isDone = false,
  });

  double get progress => total > 0 ? completed / total : 0;
}

class RetagNotifier extends StateNotifier<RetagState> {
  final Ref _ref;

  RetagNotifier(this._ref) : super(const RetagState());

  Future<void> startRetag() async {
    if (state.isRunning) return;
    // No data-use consent, nothing sent (Re-tag all asks first).
    if (!await hasDataUseConsent()) return;

    final settings = _ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;

    final configuredTags = settings.configuredTags;
    final allowAiSuggested = settings.allowAiSuggestedTags;
    if (configuredTags.isEmpty && !allowAiSuggested) {
      state = const RetagState(error: 'Add an allowed tag or turn on AI-suggested tags first');
      return;
    }

    final db = _ref.read(databaseProvider);
    final recordings = await db.select(db.recordings).get();
    final withTranscripts = <({String id, String transcriptId, String text, String? summary})>[];
    for (final r in recordings) {
      final transcript = await db.getTranscriptForRecording(r.id);
      if (transcript != null && transcript.fullText.isNotEmpty) {
        withTranscripts.add((id: r.id, transcriptId: transcript.id, text: transcript.fullText, summary: transcript.summary));
      }
    }

    if (withTranscripts.isEmpty) {
      state = const RetagState(error: 'No transcribed recordings yet');
      return;
    }

    final keys = await loadApiKeysSecure();
    final model = settings.defaultTagModel;
    final openaiKey = keys['openai_api_key'] ?? '';
    final bedrockApiKey = keys['bedrock_api_key'] ?? '';
    final bedrockRegion = keys[PrefKeys.bedrockRegion];

    // A tag model holo no longer knows is never sent anywhere; any of the
    // six providers: refuse up front when its key is missing.
    final apiProvider = ChatService.providerOf(model);
    if (apiProvider == null) {
      state = const RetagState(error: 'This model isn’t available any more. Pick another tag model first');
      return;
    }
    final saved = apiProvider.perModelKey ? CustomModelKeys.keyForModel(model) : keys[apiProvider.secureStorageKey];
    if ((saved ?? '').trim().isEmpty) {
      state = RetagState(error: missingKeyLine(model, apiProvider));
      return;
    }

    state = RetagState(isRunning: true, total: withTranscripts.length);

    final tagService = _ref.read(tagServiceProvider);
    int tagged = 0;
    int failed = 0;
    String? failureDetail;
    double totalCost = 0;

    // Process in parallel batches of 20
    const batchSize = 20;
    for (var i = 0; i < withTranscripts.length; i += batchSize) {
      // Data use withdrawn mid-run: no further batches.
      if (!await hasDataUseConsent()) break;
      final batch = withTranscripts.skip(i).take(batchSize).toList();
      // Generate first, then swap the AI tags in one step: a failed call
      // (offline, key rejected, provider down) leaves the old tags alone.
      final futures = batch.map<Future<({double cost, String? error})>>((rec) async {
        try {
          final result = await tagService.generateTags(
            rec.text,
            model: model,
            keys: settings.providerKeys,
            openaiKey: openaiKey,
            bedrockApiKey: bedrockApiKey,
            bedrockRegion: bedrockRegion,
            allowedTags: configuredTags.isNotEmpty ? configuredTags : null,
            customPrompt: settings.effectiveTagPrompt,
            allowAiSuggestedTags: allowAiSuggested,
            summary: rec.summary,
            withGist: true,
            gistLanguage: summaryLanguageForPrompt(settings.summaryLanguage),
          );
          await TagService.applyAutoTags(db, rec.id, result.tags);
          // Same call, so the gist "Ask across recordings" indexes is free.
          if (result.gist != null) await db.saveGist(rec.transcriptId, result.gist);
          final cost = ApiPricing.calculateChatCost(result.billedModel, result.inputTokens, result.outputTokens);
          await db.insertUsageLog(UsageLogsCompanion(
            operationType: const Value('tagging'),
            model: Value(result.billedModel),
            provider: Value(ApiPricing.getProvider(result.billedModel)),
            inputTokens: Value(result.inputTokens),
            outputTokens: Value(result.outputTokens),
            costUsd: Value(cost),
            recordingId: Value(rec.id),
          ));
          return (cost: cost, error: null);
        } catch (e) {
          return (cost: 0.0, error: tagFailureText(e, model));
        }
      });

      final results = await Future.wait(futures);
      for (final r in results) {
        if (r.error == null) {
          tagged++;
        } else {
          failed++;
          failureDetail ??= r.error;
        }
        totalCost += r.cost;
      }
      state = RetagState(
        isRunning: true,
        total: withTranscripts.length,
        completed: (i + batch.length).clamp(0, withTranscripts.length),
        failed: failed,
        totalCost: totalCost,
      );
    }

    _ref.invalidate(allDistinctTagsProvider);
    state = RetagState(
      isRunning: false,
      total: withTranscripts.length,
      completed: tagged,
      failed: failed,
      totalCost: totalCost,
      failureDetail: failureDetail,
      isDone: true,
    );
  }

  void dismiss() {
    state = const RetagState();
  }
}

final retagProvider = StateNotifierProvider<RetagNotifier, RetagState>((ref) {
  return RetagNotifier(ref);
});

/// A failed tag run in plain words: the chat's wording
/// ([ChatViewModel.describeFailure]) named after the tag model's real
/// provider, e.g. "OpenRouter doesn’t recognise this model. Check the ID
/// “qa/x” in Settings › Custom models." Never raw exception text. Used by
/// Retag and by a recording's Suggest tags.
String tagFailureText(Object error, String model) {
  final f = ChatViewModel.describeFailure(error, ChatService.providerOf(model), modelId: model);
  // Tags have no Retry button (the chat's "then tap Retry").
  return '${f.title}. ${f.detail.replaceFirst(', then tap Retry.', '.')}';
}
