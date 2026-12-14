import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/transcription/services/summary_service.dart';

void main() {
  group('ApiPricing.estimateSummaryCost', () {
    test('counts transcript, prompt and overhead; scales output by preset', () {
      final e = ApiPricing.estimateSummaryCost(
        modelId: 'gpt-6-luna',
        transcriptChars: 40000,
        promptChars: 400,
        outputFactor: SummaryPreset.detailed.outputFactor,
      );
      expect(e.inputTokens, 10000 + 100 + ApiPricing.summaryPromptOverheadTokens);
      expect(e.outputTokens, 1050);
      // Luna: $0.10 in, $0.50 out per 1M.
      expect(e.costUsd, closeTo((10700 * 0.10 + 1050 * 0.50) / 1e6, 1e-12));
      // ≈ $0.0016: under a cent the label is "<$0.01" with no "≈".
      expect(e.label, '<\$0.01');
    });

    test('brief is cheaper than detailed on the same transcript', () {
      double cost(SummaryPreset p) => ApiPricing.estimateSummaryCost(
            modelId: 'global.anthropic.claude-sonnet-5-5',
            transcriptChars: 20000,
            outputFactor: p.outputFactor,
          ).costUsd;
      expect(cost(SummaryPreset.brief), lessThan(cost(SummaryPreset.standard)));
      expect(cost(SummaryPreset.standard), lessThan(cost(SummaryPreset.minutes)));
      expect(cost(SummaryPreset.minutes), lessThan(cost(SummaryPreset.detailed)));
    });

    test('unknown model estimates 0 cost but still reports tokens', () {
      final e = ApiPricing.estimateSummaryCost(modelId: 'nope', transcriptChars: 4000);
      expect(e.costUsd, 0);
      expect(e.inputTokens, greaterThan(0));
    });
  });

  group('ApiPricing.estimateRetagCost', () {
    test('uses the token estimate per recording', () {
      final e = ApiPricing.estimateRetagCost(modelId: 'gpt-6-luna', recordingCount: 10);
      final one = ApiPricing.estimateTagCost('gpt-6-luna');
      expect(e.costUsd, closeTo(one.costUsd * 10, 1e-12));
      expect(e.inputTokens, one.inputTokens * 10);
    });

    test('prefers the average of past tagging logs when given', () {
      final e = ApiPricing.estimateRetagCost(
        modelId: 'gpt-6-luna',
        recordingCount: 4,
        averagePastCostUsd: 0.002,
      );
      expect(e.costUsd, closeTo(0.008, 1e-12));
    });

    test('ignores a zero average', () {
      final e = ApiPricing.estimateRetagCost(modelId: 'gpt-6-luna', recordingCount: 1, averagePastCostUsd: 0);
      expect(e.costUsd, ApiPricing.estimateTagCost('gpt-6-luna').costUsd);
    });
  });

  group('ApiPricing.costPerHour', () {
    test('text models: one hour-long summary', () {
      // Sonnet 5.5: $2 in / $10 out → (12000*2 + 800*10)/1e6 = 0.032
      expect(ApiPricing.costPerHour('global.anthropic.claude-sonnet-5-5'), closeTo(0.032, 1e-9));
      expect(ApiPricing.formatCostPerHour('global.anthropic.claude-sonnet-5-5'), '\$0.03/hr');
      expect(ApiPricing.formatCostPerHour('gpt-6-luna'), '<1¢/hr');
      expect(ApiPricing.formatCostPerHour('gpt-6.2-astra'), '\$0.13/hr');
    });

    test('transcription models: per-minute × 60', () {
      expect(ApiPricing.costPerHour(AppConstants.transcriptionModelDiarize), closeTo(0.36, 1e-9));
      expect(ApiPricing.formatCostPerHour(AppConstants.transcriptionModelMuse), '\$0.18/hr');
    });

    test('unknown model has no figure', () {
      expect(ApiPricing.costPerHour('nope'), isNull);
      expect(ApiPricing.formatCostPerHour('nope'), '');
    });
  });

  group('Model metadata', () {
    test('every built-in has a strength line and a creature', () {
      for (final m in [...AppConstants.availableModels, ...AppConstants.transcriptionModels]) {
        expect(m.strength, isNotNull, reason: m.id);
        expect(m.creature, isNotNull, reason: m.id);
        expect(m.strengthLabel, m.strength);
      }
    });

    test('tiers follow the creature ladder', () {
      AIModel byId(String id) => AppConstants.availableModels.firstWhere((m) => m.id == id);
      expect(byId('gpt-6.3-astra').tier, 4);
      expect(byId('gpt-6.2-sol').tier, 3);
      expect(byId('gpt-6.1-terra').tier, 2);
      expect(byId('gpt-6-luna').tier, 1);
      expect(byId('global.anthropic.claude-fable-5-2').creature, ModelCreature.dragon);
      expect(byId('global.anthropic.claude-opus-5-5').creature, ModelCreature.wolf);
      expect(byId('global.anthropic.claude-sonnet-5-5').creature, ModelCreature.fox);
      expect(byId('global.anthropic.claude-haiku-5-5').creature, ModelCreature.hummingbird);
      expect(AppConstants.transcriptionModels.first.tier, 0);
    });

    test('custom models get a creature by name pattern, else the Blob', () {
      const sonnet35 = AIModel(id: 'anthropic.claude-3-5-sonnet-20241022-v2:0', displayName: 'Claude 3.5 Sonnet', provider: 'bedrock');
      expect(ModelCreature.forModel(sonnet35), ModelCreature.fox);
      expect(sonnet35.strengthLabel, 'Your Bedrock model');
      const deepseek = AIModel(id: 'us.deepseek.r1-v1:0', displayName: 'DeepSeek R1', provider: 'bedrock');
      expect(ModelCreature.forModel(deepseek), ModelCreature.owl);
      expect(deepseek.tier, 3);
      // P1: "pro" / "large" → wolf, so Nova Pro is no longer a blob.
      const nova = AIModel(id: 'amazon.nova-pro-v1:0', displayName: 'Nova Pro', provider: 'bedrock');
      expect(ModelCreature.forModel(nova), ModelCreature.wolf);
      const micro = AIModel(id: 'amazon.nova-micro-v1:0', displayName: 'Nova Micro', provider: 'bedrock');
      expect(ModelCreature.forModel(micro), ModelCreature.blob);
      const lite = AIModel(id: 'amazon.nova-lite-v1:0', displayName: 'Nova Lite', provider: 'bedrock');
      expect(ModelCreature.forModel(lite), ModelCreature.hummingbird);
      const whisper = AIModel(id: 'whisper-1', displayName: 'Whisper', provider: 'openai');
      expect(ModelCreature.forModel(whisper), ModelCreature.parrot);
    });

    test('"sol" and "r1" only match as whole words', () {
      expect(ModelCreature.forName('solaris-model Solaris'), ModelCreature.blob);
      expect(ModelCreature.forName('mistral-r12 R12'), ModelCreature.blob);
    });

    test('equality stays by id and the stale-id remap still works', () {
      const a = AIModel(id: 'x', displayName: 'A', provider: 'openai');
      const b = AIModel(id: 'x', displayName: 'B', provider: 'bedrock', strength: 's');
      expect(a, b);
      expect({a, b}.length, 1);
      expect(AppConstants.replacementModelId('gpt-5.6-terra', 'f'), 'gpt-6.1-terra');
      expect(AppConstants.replacementModelId('global.anthropic.claude-opus-4-6-v1', 'f'), 'global.anthropic.claude-opus-5-5');
      expect(AppConstants.replacementModelId('gpt-5-nano', 'f'), 'gpt-6-luna', reason: 'stale OpenAI ids stay on OpenAI');
    });
  });
}
