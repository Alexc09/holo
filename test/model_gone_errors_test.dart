// 1.1.2 (b): a retired or unknown model (a 404, or a 400 naming the model)
// reads plainly on every path and asks for another model. Never "404" or
// "returned an error".
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:holo/core/api/gemini_client.dart';
import 'package:holo/core/api/openai_client.dart';
import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/theme/app_theme.dart';
import 'package:holo/core/theme/holo_tokens.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/transcription/services/background_transcription_manager.dart';
import 'package:holo/features/transcription/services/summary_service.dart';
import 'package:holo/features/transcription/widgets/summary_tab.dart';

import 'support/app_harness.dart';

void main() {
  group('transcription', () {
    String d(Object e, [String p = 'Google Gemini']) => describeTranscriptionError(e, providerLabel: p);
    const gone = 'Google Gemini doesn’t offer this transcription model any more. '
        'Pick another one in Settings › Models & defaults, then retry.';

    test('a 404 asks for another model in Settings, with no status code', () {
      final text = d(TranscriptionException('models/gemini-3.5-transcribe is not found for API version v1beta', statusCode: 404));
      expect(text, gone);
      expect(text, isNot(contains('404')));
    });

    test('OpenAI’s 400 for a model that no longer exists reads the same', () {
      expect(
        d(TranscriptionException('The model `gpt-4o-transcribe-diarize` does not exist or you do not have access to it.',
            statusCode: 400), 'OpenAI'),
        'OpenAI doesn’t offer this transcription model any more. '
        'Pick another one in Settings › Models & defaults, then retry.',
      );
    });

    // Review L4: a Files API 404 (expired or missing upload) isn't a retired model.
    test('a 404 that isn\'t about the model says the upload expired', () {
      expect(d(TranscriptionException('Requested entity was not found.', statusCode: 404)),
          'The upload expired on Google Gemini’s side. Try again.');
      expect(d(TranscriptionException('Not found', statusCode: 404, failure: TranscriptionFailure.modelGone)), gone);
    });

    // Review L3: Google words a rate limit "quota … billing" too.
    test('a 429 that outlasted the wait, or a daily quota, never says "out of credit"', () {
      const google = 'You exceeded your current quota, please check your plan and billing details.';
      expect(d(TranscriptionException(google, statusCode: 429, failure: TranscriptionFailure.rateLimitPersisted), 'Gemini'),
          'Gemini’s rate limit didn’t clear. Try again later.');
      expect(d(TranscriptionException(google, statusCode: 429, failure: TranscriptionFailure.dailyQuota), 'Gemini'),
          'Your Gemini key has used today’s quota. Try again tomorrow or add billing in Google AI Studio.');
      expect(d(TranscriptionException(google, statusCode: 429), 'OpenAI'),
          'Your OpenAI account is out of credit. Add credit, then retry.', reason: 'OpenAI\'s insufficient_quota is unchanged');
    });

    test('a 400 about the audio still says the audio, not the model', () {
      expect(d(TranscriptionException('Invalid file format', statusCode: 400), 'OpenAI'),
          'OpenAI couldn’t read this audio. The file may be damaged or in an unsupported format.');
    });
  });

  group('summary', () {
    test('a Gemini 404 is "Model not found", shown as "This model isn’t available any more"', () {
      final reason = describeAiError(GeminiException('models/old is not found', statusCode: 404));
      expect(reason, 'Model not found');
      expect(summaryFailureText(reason), 'This model isn’t available any more');
      expect(summaryFailureText('Rate limited'), 'Rate limited', reason: 'other reasons are unchanged');
    });

    testWidgets('the failed card says the model is gone and to pick another, with Retry', (tester) async {
      VisibilityDetectorController.instance.updateInterval = Duration.zero;
      await loadAppFonts();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.fromMode(HoloThemeId.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SummaryTab(
              transcript: Transcript(
                id: 't',
                recordingId: 'r',
                fullText: 'x',
                createdAt: DateTime(2026, 11, 7),
                summaryStatus: SummaryStatus.failed,
                summaryError: 'Model not found',
                summaryErrorModel: 'gemini-3.5-flash-lite',
                summaryErrorAt: DateTime(2026, 11, 7),
              ),
              segments: const [
                TranscriptSegment(
                    id: 1, transcriptId: 't', speakerId: 'A', speakerLabel: 'Ann', startMs: 0, endMs: 4000,
                    segmentText: 'We need a budget.', orderIndex: 0),
              ],
              hasTranscript: true,
              isTranscribing: false,
              task: null,
              models: AppConstants.availableModels,
              onGenerate: () {},
              onAskFollowUp: () {},
            ),
          ),
        ),
      ));
      await tester.pump();
      final body = find.textContaining('This model isn’t available any more', findRichText: true);
      expect(body, findsOneWidget);
      final text = (tester.widget(body) as RichText).text.toPlainText();
      expect(text, contains('pick another model'));
      expect(text, isNot(contains('Model not found')));
      expect(text, isNot(contains('404')));
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('chat', () {
    test('a Gemini 404 asks for another model, no status code', () {
      final f = ChatViewModel.describeFailure(
        GeminiException('models/old is not found', statusCode: 404),
        ApiProvider.gemini,
        modelId: AppConstants.geminiFlashLite,
      );
      expect(f.title, 'Gemini doesn’t recognise this model');
      expect(f.detail, 'Pick another model and try again.');
      expect('${f.title} ${f.detail}', isNot(contains('404')));
    });

    test('an OpenAI 404 for a retired chat model reads the same', () {
      final f = ChatViewModel.describeFailure(
        OpenAIException('The model `gpt-5-nano` does not exist', statusCode: 404),
        ApiProvider.openai,
        modelId: 'gpt-5-nano',
      );
      expect(f.title, 'OpenAI doesn’t recognise this model');
      expect(f.detail, 'Pick another model and try again.');
    });
  });
}
