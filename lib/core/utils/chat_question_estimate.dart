import '../config/app_tuning.dart';
import 'pricing.dart';

/// What one chat question on a transcript of [transcriptChars] characters
/// costs before it is asked: the chat model menu's "About $0.01 per
/// question" and the Help demos' figure. The transcript in tokens plus the
/// prompt's overhead goes in, a typical answer comes out
/// (`chatQuestionEstimate` in assets/config/app.json).
double chatQuestionCostUsd(String modelId, int transcriptChars) {
  final e = appTuning.chatQuestionEstimate;
  return ApiPricing.calculateChatCost(
    modelId,
    transcriptChars ~/ e.charsPerToken + e.promptOverheadTokens,
    e.answerTokens,
  );
}
