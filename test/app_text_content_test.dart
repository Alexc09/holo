// assets/text/app_en.arb: the shipped file reads with no problem, uses curly
// quotes, and a bad edit is named and falls back instead of stopping holo (an
// unknown or missing message, empty text, a dropped placeholder).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_text.dart';

final _text = File(appTextAsset).readAsStringSync();

List<String> _problems(String text) {
  final out = <String>[];
  parseAppText(text, problem: out.add);
  return out;
}

String _edited(void Function(Map<String, dynamic> root) edit) {
  final root = jsonDecode(_text) as Map<String, dynamic>;
  edit(root);
  return jsonEncode(root);
}

void main() {
  test('the shipped file reads with no problem and has every message', () {
    expect(_problems(_text), isEmpty);
    expect(parseAppText(_text).keys.toSet(), appTextMessages.keys.toSet());
  });

  test('messages use curly quotes and apostrophes', () {
    for (final MapEntry(:key, :value) in parseAppText(_text).entries) {
      expect(value, isNot(matches(RegExp('[\'"]'))), reason: key);
    }
  });

  test('the code fills the placeholders', () {
    readAppText(_text);
    expect(AppText.transcribeAgainKeptTitle('“Kickoff”'), 'Couldn’t transcribe “Kickoff” again');
    expect(AppText.transcribeAgainKept, 'Your old transcript is kept.');
    expect(AppText.transcribeAgainTitle, 'Transcribe again?');
    expect(AppText.transcribeAgainMessage('Kickoff'),
        'This makes a new transcript for “Kickoff”. Your chat and your own tags stay.');
    expect(AppText.transcribeAgainNames, 'Speaker names don’t carry over.');
    expect(AppText.transcribeAgainButton, 'Transcribe again');
    expect(AppText.transcribeOnly, 'Transcribe only');
    expect(AppText.transcribeAndSummarize, 'Transcribe and summarize');
    expect(AppText.summaryFromEarlier, 'Made from the earlier transcript.');
    expect(AppText.summarizeAgain, 'Summarize again');
    expect(AppText.askPickTooLong('Claude Haiku 5.5'), '1 more picked was too long for Claude Haiku 5.5');
    expect(AppText.askPicksTooLong(3, 'Claude Haiku 5.5'), '3 more picked were too long for Claude Haiku 5.5');
    expect(AppText.askPickOverCap('200,000'), '1 more picked didn’t fit in Ask’s 200,000-token limit');
    expect(AppText.askPicksOverCap(3, '200,000'), '3 more picked didn’t fit in Ask’s 200,000-token limit');
    expect(AppText.noSpeechFound, 'No speech found');
    expect(AppText.passagePlay, 'Play this passage');
    expect(AppText.passageStop, 'Stop');
    expect(AppText.voiceProfilesPickHint,
        'Before transcribing, tick the saved people who speak in it. holo uses their voices to match audio.');
    expect(AppText.cloudModelsOnly, 'Only for cloud AI models.');
    expect(AppText.awsReviewNeeded, 'Needs AWS review data retention turned on in this AWS region');
    expect(AppText.awsReviewNeededTitle, 'Bedrock needs AWS review turned on');
    expect(AppText.awsReviewNeededDetail, startsWith('This model runs only when your AWS account has AWS review'));
    expect(AppText.switchToBothTitle, 'Switch to Both?');
    expect(AppText.switchToBothPhoneModel('X-ASR'),
        'X-ASR runs on this phone. To use it, Where AI runs changes from In the cloud to Both, so local or cloud '
        'models can be used.');
    expect(AppText.switchToBothCloudAudio('GPT-4o Transcribe', 'OpenAI'),
        'GPT-4o Transcribe runs in the cloud: this job will send the recording’s audio to OpenAI. To use it, Where '
        'AI runs changes from On this phone to Both, so local or cloud models can be used.');
    expect(AppText.switchToBothCloudTranscript('GPT-6 Luna', 'OpenAI'),
        'GPT-6 Luna runs in the cloud: this job will send the transcript to OpenAI. To use it, Where '
        'AI runs changes from On this phone to Both, so local or cloud models can be used.');
    expect(AppText.partStillCharged('OpenAI'), 'The part already sent is still charged by OpenAI.');
    expect(AppText.partsStillCharged(2, 'Gemini'), 'The 2 parts sent are still charged by Gemini.');
    expect(AppText.allPartsStillCharged('Gemini'), 'All parts were sent and are charged by Gemini.');
  });

  test('a bad edit is named and keeps the fallback', () {
    expect(_problems(_edited((r) => r['typo'] = 'x')), ['unknown message "typo"']);
    expect(_problems(_edited((r) => r.remove('transcribeAgainKept'))), ['"transcribeAgainKept" is missing']);
    expect(_problems(_edited((r) => r['transcribeAgainKept'] = ' ')), ['"transcribeAgainKept" must be some text']);
    final dropped = _edited((r) => r['transcribeAgainKeptTitle'] = 'Couldn’t transcribe again');
    expect(_problems(dropped), ['"transcribeAgainKeptTitle" must contain {title}']);
    readAppText(dropped);
    expect(AppText.transcribeAgainKeptTitle('“Kickoff”'), 'Couldn’t transcribe “Kickoff” again');
    readAppText('not json');
    expect(AppText.transcribeAgainKept, 'Your old transcript is kept.');
    readAppText(_text);
  });
}
