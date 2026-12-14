// Settings › Prompts: the warning under a local prompt box shows only when
// the local model that prompt feeds is the job's pick (review note,
// 2026-11-26: it also showed with a cloud model picked).
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/settings/screens/prompts_page.dart';

void main() {
  const edited = 'My own tag prompt';
  const editedSummary = 'My own summary prompt';

  test('Local tagging prompt: warns with the fine-tuned model picked for tags', () {
    final s = const SettingsState().copyWith(defaultTagModel: AppConstants.tagModelQwen, localTagPrompt: edited);
    expect(localTagPromptWarningFor(s), contains('Qwen3.5 0.8B (fine-tuned)'));
  });

  test('Local tagging prompt: no warning while tags use a cloud model', () {
    final s = const SettingsState().copyWith(defaultTagModel: AppConstants.geminiFlash, localTagPrompt: edited);
    expect(localTagPromptWarningFor(s), isNull);
  });

  test('Local tagging prompt: no warning for LFM2.5 (it did not learn the default)', () {
    final s = const SettingsState().copyWith(defaultTagModel: AppConstants.tagModelLocal, localTagPrompt: edited);
    expect(localTagPromptWarningFor(s), isNull);
  });

  test('Local summary prompt: warns with the fine-tuned model picked for summaries', () {
    final s = const SettingsState()
        .copyWith(defaultSummaryModel: AppConstants.roughNotesModelQwen, roughNotesPrompt: editedSummary);
    expect(localSummaryPromptWarningFor(s), contains('Qwen3.5 0.8B (fine-tuned)'));
  });

  test('Local summary prompt: no warning while summaries use a cloud model', () {
    final s =
        const SettingsState().copyWith(defaultSummaryModel: AppConstants.geminiFlash, roughNotesPrompt: editedSummary);
    expect(localSummaryPromptWarningFor(s), isNull);
  });

  test('No warning for the default text', () {
    final s = const SettingsState().copyWith(defaultTagModel: AppConstants.tagModelQwen);
    expect(localTagPromptWarningFor(s), isNull);
  });
}
