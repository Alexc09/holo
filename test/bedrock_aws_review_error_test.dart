// AWS Bedrock Claude Fable 5.2 runs only on an AWS account opted in to AWS
// review (data retention mode aws_review) in the region the request goes to
// (model card, Data Retention; docs.aws.amazon.com/bedrock/latest/userguide/
// data-retention.html). AWS documents the refusal as a ValidationException
// on bedrock-runtime, and the model's status_reason as "This model is not
// available under data retention mode 'default'." holo says why and what to
// do instead of "Something went wrong" (the words are AppText's, the
// phrases it matches providers.json bedrock `awsReviewErrors`). Not seen
// live: the user's account is opted in where its key works (2026-11-22).
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/api/ai_errors.dart';
import 'package:holo/core/api/bedrock_client.dart';
import 'package:holo/core/config/api_config.dart';
import 'package:holo/core/config/app_text.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/services/key_health.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/model_catalog.dart';
import 'package:holo/features/chat/services/chat_service.dart';
import 'package:holo/features/chat/view_models/chat_view_model.dart';
import 'package:holo/features/settings/widgets/model_select.dart';

import 'support/fake_http.dart';
import 'support/platform_mocks.dart';

const _awsText = "This model is not available under data retention mode 'default'.";
const _keys = ProviderKeys(bedrock: 'ABSK-fable-test-0000', bedrockRegion: 'us-east-1');

FakeReply _refusal() => FakeReply.json(400, {'message': _awsText},
    headers: {'x-amzn-errortype': 'ValidationException:http://internal.amazon.com/coral/com.amazon.bedrock/'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final http = useFakeHttp();
  setUp(mockStorage);

  test('the phrases come from providers.json', () {
    expect(ApiConfig.bedrockAwsReviewErrors, ['data retention', 'aws_review']);
  });

  test('a one-off request refused for AWS review says why, not "Something went wrong"', () async {
    http.reset((_) => _refusal());
    Object? error;
    try {
      await ChatService().sendMessage('Summarize.', '', const [], model: AppConstants.bedrockFable, keys: _keys);
    } catch (e) {
      error = e;
    }
    expect(error, isA<BedrockException>().having((e) => e.statusCode, 'status', 400));
    expect(http.requests.single.uri.host, 'bedrock-runtime.us-east-1.amazonaws.com');
    expect(describeAiError(error!), 'Needs AWS review data retention turned on in this AWS region');
    expect(describeAiError(error), AppText.awsReviewNeeded);
    // A 400 is not about the key: no key banner.
    expect(KeyHealth.issues.value[ApiProvider.bedrock], isNull);
  });

  test('a streamed chat refused the same way says the same', () async {
    http.reset((_) => _refusal());
    Object? error;
    try {
      await ChatService()
          .sendMessageStream('What was decided?', 'Emma: approved.', const [], model: AppConstants.bedrockFable, keys: _keys)
          .join();
    } catch (e) {
      error = e;
    }
    expect(describeAiError(error!), AppText.awsReviewNeeded);
  });

  test('an error event in the stream ("aws_review") and a 403 wording say it too', () {
    expect(describeAiError(BedrockException('validationException: Requires data retention mode aws_review.')),
        AppText.awsReviewNeeded);
    expect(describeAiError(BedrockException('AccessDeniedException: $_awsText', statusCode: 403)), AppText.awsReviewNeeded);
  });

  test('other Bedrock errors keep their reasons', () {
    expect(
        describeAiError(BedrockException(
            'AccessDeniedException: anthropic.claude-fable-5-2 is not available for this account.',
            statusCode: 403)),
        'Model not available in this region');
    expect(describeAiError(BedrockException('ValidationException: The provided model identifier is invalid.', statusCode: 400)),
        'Model not found');
  });

  test('the chat error card names the opt-in and offers Retry', () {
    final f = ChatViewModel.describeFailure(BedrockException('ValidationException: $_awsText', statusCode: 400), ApiProvider.bedrock,
        modelId: AppConstants.bedrockFable);
    expect(f.reason, AppText.awsReviewNeeded);
    expect(f.title, 'Bedrock needs AWS review turned on');
    expect(
        f.detail,
        'This model runs only when your AWS account has AWS review data retention turned on in the selected region. '
        'Turn it on with AWS’s Data Retention API, then tap Retry, or pick another model.');
    expect(f.fix, ChatErrorFix.retry);
  });

  test('the Bedrock menu says Fable 5.2 needs it before anyone picks it', () {
    final m = modelCatalog.textModels.firstWhere((m) => m.id == AppConstants.bedrockFable);
    expect(m.notice, 'Needs AWS review data retention turned on');
    expect(modelSubLine(m), 'Needs AWS review data retention turned on · Deepest reasoning · most careful');
  });
}
