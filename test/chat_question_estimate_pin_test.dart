// Pins the cost shown before a chat question is asked (the chat model
// menu's "About $0.01 per question on this recording", and the same figure
// in the Help demos) for every text model and several transcript lengths.
// Written on the old inline sum (transcript characters / 4 + 400 tokens in,
// 300 out) before it became chatQuestionCostUsd, reading app.json.
//
// Regenerate (only for an intended change of the estimate):
// UPDATE_GOLDENS=1 flutter test test/chat_question_estimate_pin_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';

const _golden = 'test/fixtures/chat_question_estimate.json';

double _cost(String modelId, int transcriptChars) =>
    ApiPricing.calculateChatCost(modelId, transcriptChars ~/ 4 + 400, 300);

void main() {
  test('the cost before a chat question matches the golden', () {
    final now = const JsonEncoder.withIndent('  ').convert({
      for (final m in AppConstants.availableModels)
        m.id: {for (final chars in [0, 3, 4, 40000, 70000, 123457]) '$chars': _cost(m.id, chars)},
    });
    final file = File(_golden);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') file.writeAsStringSync('$now\n');
    expect(now, file.readAsStringSync().trimRight());
  });
}
