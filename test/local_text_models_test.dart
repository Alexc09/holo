// Two local text models (1.1.9): Qwen3.5 0.8B (fine-tuned), the default,
// and LFM2.5 1.2B, the second choice (phone_models.json `textModels`).
// Each has a tags pick and a summary pick (AppConstants.localTextPicks);
// each pick maps to its own pack, new setups get Qwen's, and an unknown or
// cloud id maps to none.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/local_ai/services/local_ai.dart';
import 'package:holo/features/local_ai/services/rough_notes.dart';

void main() {
  test('the four picks are local text models, each on its own pack', () {
    final cases = {
      AppConstants.tagModelQwen: 'qwen35_08b_ft',
      AppConstants.roughNotesModelQwen: 'qwen35_08b_ft',
      AppConstants.tagModelLocal: 'lfm25_12b',
      AppConstants.roughNotesModelLocal: 'lfm25_12b',
    };
    for (final MapEntry(key: id, value: pack) in cases.entries) {
      expect(isLocalTextModel(id), isTrue, reason: id);
      expect(localTextPackFor(id)?.id, pack, reason: id);
    }
    expect(isLocalTagModel(AppConstants.tagModelQwen) && isLocalTagModel(AppConstants.tagModelLocal), isTrue);
    expect(isLocalTagModel(AppConstants.roughNotesModelQwen), isFalse);
    expect(isLocalSummaryModel(AppConstants.roughNotesModelQwen) && isLocalSummaryModel(AppConstants.roughNotesModelLocal),
        isTrue);
    expect(isLocalSummaryModel(AppConstants.tagModelQwen), isFalse);
    // A saved phone summary from either model shows as written on the phone.
    expect(isRoughNotesModel(AppConstants.roughNotesModelQwen) && isRoughNotesModel(AppConstants.roughNotesModelLocal),
        isTrue);
  });

  test('other ids are not local text models', () {
    for (final id in [AppConstants.defaultTagModel, AppConstants.transcriptionModelLocal, 'nope', null]) {
      expect(isLocalTextModel(id), isFalse, reason: '$id');
      expect(localTextPackFor(id), isNull, reason: '$id');
    }
    // A job with no local pick runs the default model's pack.
    expect(localTextPackOrDefault(AppConstants.defaultTagModel)?.id, 'qwen35_08b_ft');
  });

  test('new setups get Qwen for tags and summaries; a local pick stays as it is', () {
    expect(defaultLocalTagModel(), AppConstants.tagModelQwen);
    expect(defaultLocalSummaryModel(), AppConstants.roughNotesModelQwen);
    expect(localTagModelFor(AppConstants.defaultTagModel), AppConstants.tagModelQwen);
    expect(localTagModelFor(AppConstants.tagModelLocal), AppConstants.tagModelLocal);
    expect(localSummaryModelFor(AppConstants.defaultSummaryModel), AppConstants.roughNotesModelQwen);
    expect(localSummaryModelFor(AppConstants.roughNotesModelLocal), AppConstants.roughNotesModelLocal);
  });

  test('the default follows the first of textModels', () {
    final lfmFirst = PhoneModelFacts(
      packs: phoneModelFacts.packs,
      textModels: phoneModelFacts.textModels.reversed.toList(),
    );
    expect(defaultLocalTagModel(facts: lfmFirst), AppConstants.tagModelLocal);
    expect(defaultLocalSummaryModel(facts: lfmFirst), AppConstants.roughNotesModelLocal);
    expect(lfmFirst.defaultTextPack?.id, 'lfm25_12b');
  });
}
