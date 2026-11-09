// T1: cost tracking basics — every model the app offers has a price, costs
// are computed per 1M tokens / per audio minute, providers route correctly.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vesper/core/config/custom_models.dart';
import 'package:vesper/core/utils/constants.dart';
import 'package:vesper/core/utils/pricing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CustomModelStore.save(const []);
  });

  test('every built-in text model has a price (usage never silently logs \$0)', () {
    for (final m in AppConstants.availableModels) {
      expect(ApiPricing.chatRates(m.id), isNotNull, reason: '${m.id} has no rate in ApiPricing');
      expect(ApiPricing.calculateChatCost(m.id, 1000000, 0), greaterThan(0), reason: m.id);
    }
  });

  test('every transcription model has a per-minute price', () {
    for (final m in AppConstants.transcriptionModels) {
      expect(ApiPricing.transcriptionPricing[m.id], isNotNull, reason: m.id);
    }
  });

  test('chat cost is input and output tokens at their per-1M rates', () {
    // gpt-6-luna: $0.10 in / $0.50 out per 1M.
    expect(ApiPricing.calculateChatCost('gpt-6-luna', 1000000, 1000000), closeTo(0.60, 1e-12));
    expect(ApiPricing.calculateChatCost('gpt-6-luna', 2000, 400), closeTo(0.0004, 1e-12));
    expect(ApiPricing.calculateChatCost('gpt-6-luna', 0, 0), 0);
    expect(ApiPricing.calculateChatCost('unknown-model', 1000, 1000), 0);
  });

  test('transcription cost is per audio minute, by model, with the OpenAI rate as fallback', () {
    expect(ApiPricing.calculateTranscriptionCost(600, model: AppConstants.transcriptionModelDiarize), closeTo(0.06, 1e-12));
    expect(ApiPricing.calculateTranscriptionCost(600, model: AppConstants.transcriptionModelMuse), closeTo(0.03, 1e-12));
    expect(ApiPricing.calculateTranscriptionCost(90), closeTo(0.009, 1e-12));
    expect(ApiPricing.calculateTranscriptionCost(0), 0);
  });

  test('provider: OpenAI, Bedrock, Meta Muse; custom models are Bedrock', () async {
    expect(ApiPricing.getProvider('gpt-6-luna'), 'openai');
    expect(ApiPricing.getProvider('global.anthropic.claude-haiku-5-5'), 'bedrock');
    expect(ApiPricing.getProvider(AppConstants.transcriptionModelMuse), 'meta');
    expect(ApiPricing.getProvider(AppConstants.transcriptionModelDiarize), 'openai');

    await CustomModelStore.save(const [
      CustomModel(id: 'amazon.nova-pro-v9', displayName: 'Nova', inputPricePerMillion: 1, outputPricePerMillion: 4),
    ]);
    expect(ApiPricing.getProvider('amazon.nova-pro-v9'), 'bedrock');
    expect(ApiPricing.calculateChatCost('amazon.nova-pro-v9', 1000000, 1000000), closeTo(5, 1e-12));
  });

  test('custom model prices survive a reload from prefs; malformed entries are skipped', () async {
    await CustomModelStore.save(const [
      CustomModel(id: 'meta.llama-9', displayName: 'Llama', inputPricePerMillion: 0.5, outputPricePerMillion: 1.5),
    ]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('custom_models', [...prefs.getStringList('custom_models')!, '{bad', '{"name":"no id"}']);
    final loaded = await CustomModelStore.load();
    expect(loaded.map((m) => m.id), ['meta.llama-9']);
    expect(ApiPricing.chatRates('meta.llama-9'), (0.5, 1.5));
  });

  test('formatCost: \$0.00, <\$0.01, two decimals with grouping', () {
    expect(ApiPricing.formatCost(0), '\$0.00');
    expect(ApiPricing.formatCost(0.0004), '<\$0.01');
    expect(ApiPricing.formatCost(0.0099), '<\$0.01');
    expect(ApiPricing.formatCost(0.01), '\$0.01');
    expect(ApiPricing.formatCost(0.394), '\$0.39');
    expect(ApiPricing.formatCost(12.5), '\$12.50');
    expect(ApiPricing.formatCost(86398.949), '\$86,398.95');
  });

  test('tag estimate is the fixed tag budget priced at the model rate', () {
    final e = ApiPricing.estimateTagCost('gpt-6-luna');
    expect((e.inputTokens, e.outputTokens), (ApiPricing.tagInputTokens, ApiPricing.tagOutputTokens));
    expect(e.costUsd, closeTo(ApiPricing.calculateChatCost('gpt-6-luna', e.inputTokens, e.outputTokens), 1e-15));
    expect(e.label, e.costUsd < 0.01 ? '<\$0.01' : startsWith('≈ '));
  });

  test('estimate label: "≈" before an amount, never before "<\$0.01"', () {
    const tiny = CostEstimate(inputTokens: 10, outputTokens: 10, costUsd: 0.004);
    const some = CostEstimate(inputTokens: 10, outputTokens: 10, costUsd: 0.0234);
    expect(tiny.label, '<\$0.01');
    expect(some.label, '≈ \$0.02');
  });

  test('token estimate is ~4 characters per token', () {
    expect(ApiPricing.estimateTokens(''), 0);
    expect(ApiPricing.estimateTokens('a' * 400), 100);
  });
}
