// Settings › Usage › Recent activity names each row's model as the model
// menus do: a phone tags or summary row its local text model
// (phone_models.json), the phone's speech row and cloud rows their
// models.json name; an id holo doesn't know stays the id.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/pricing.dart';
import 'package:holo/features/local_ai/providers/local_ai_settings_provider.dart';
import 'package:holo/features/local_ai/services/local_ai.dart';
import 'package:holo/features/settings/screens/usage_stats_screen.dart';
import 'package:holo/features/settings/services/model_pick.dart';

void main() {
  Future<String> titleOf(
    WidgetTester tester,
    String op,
    String model,
    String provider,
  ) async {
    final row = UsageActivity(
      UsageLog(
        id: 1,
        operationType: op,
        model: model,
        provider: provider,
        inputTokens: 10,
        outputTokens: 5,
        audioDurationSeconds: 0,
        costUsd: 0,
        createdAt: DateTime(2026, 12, 14, 12, 54),
      ),
      null,
    );
    final models = [
      ...AppConstants.availableModels,
      ...AppConstants.phoneModels,
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: ActivityRow(activity: row, models: models),
        ),
      ),
    );
    final label = '${operationLabel(op)} · ';
    return tester
        .widget<Text>(find.textContaining(label))
        .data!
        .substring(label.length);
  }

  testWidgets(
    'phone summary and tag rows show the local text model’s name, not its id',
    (tester) async {
      final qwen = phoneModelFacts.textModel('qwen')!.name;
      final lfm = phoneModelFacts.textModel('lfm')!.name;
      expect(qwen, 'Qwen3.5 0.8B (fine-tuned)');

      expect(
        await titleOf(
          tester,
          'summary',
          AppConstants.roughNotesModelQwen,
          'local',
        ),
        qwen,
      );
      expect(
        await titleOf(tester, 'tagging', AppConstants.tagModelQwen, 'local'),
        qwen,
      );
      expect(
        await titleOf(
          tester,
          'summary',
          AppConstants.roughNotesModelLocal,
          'local',
        ),
        lfm,
      );
      expect(
        await titleOf(tester, 'tagging', AppConstants.tagModelLocal, 'local'),
        lfm,
      );
    },
  );

  testWidgets(
    'phone speech and cloud rows keep their models.json names; an unknown id stays the id',
    (tester) async {
      final phone = AppConstants.phoneModels.firstWhere(
        (m) => m.id == AppConstants.transcriptionModelLocal,
      );
      expect(
        await titleOf(
          tester,
          'transcription',
          AppConstants.transcriptionModelLocal,
          'local',
        ),
        phone.displayName,
      );

      // Newer rows name the speech model that ran, and stay free.
      for (final (asr, name) in [
        (LocalAsrModel.xasr, 'X-ASR'),
        (LocalAsrModel.senseVoice, 'SenseVoice'),
      ]) {
        final id = phoneSpeechMenuId(asr);
        expect(await titleOf(tester, 'transcription', id, 'local'), name);
        expect(isLocalTranscriptionModel(id), isTrue);
        expect(ApiPricing.calculateTranscriptionCost(3600, model: id), 0);
        expect(ApiPricing.knownProvider(id), 'local');
      }

      final cloud = AppConstants.availableModels.firstWhere(
        (m) => m.id == AppConstants.geminiFlash,
      );
      expect(cloud.displayName, isNot(cloud.id));
      expect(
        await titleOf(tester, 'summary', cloud.id, 'gemini'),
        cloud.displayName,
      );

      expect(
        await titleOf(tester, 'tagging', 'this-phone-gone', 'local'),
        'this-phone-gone',
      );
    },
  );
}
