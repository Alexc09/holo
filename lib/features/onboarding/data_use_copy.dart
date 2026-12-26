// The data-use disclosure copy (Play prominent
// disclosure). ONE source for onboarding's Data use step and Settings ›
// About & privacy, so the two never disagree. Keep it accurate when
// providers change.

import '../../core/config/app_text.dart';
import '../../core/widgets/holo_icon.dart';

/// An icon and its sentence as runs of (text, bold).
typedef DataUseBullet = (HoloIcons icon, List<(String text, bool bold)> runs);

/// The five bullets, in order.
const List<DataUseBullet> dataUseBullets = [
  (
    HoloIcons.mic,
    [
      ('Audio', true),
      (' goes to OpenAI, Gemini, Meta or Deepgram only when you transcribe, to turn speech into text. With Auto-transcribe on, '
          'each new recording is transcribed by itself as soon as you stop, and uploaded for that with a cloud model.', false),
    ]
  ),
  (
    HoloIcons.users,
    [
      ('Voice profiles', true),
      (' stay on this phone and are included in backups. Their clips go to your chosen cloud AI provider only when a '
          'cloud transcription uses them. When a long recording is sent in parts, the names also go to your tag '
          'model’s provider, which matches the speakers between the parts. A voice can identify someone, so save only people who agree.', false),
    ]
  ),
  (
    HoloIcons.prompt,
    [
      ('Transcript text', true),
      (' goes to the summary provider you choose (OpenAI, Anthropic, Gemini, OpenRouter, AWS Bedrock or Meta) when you summarize, '
          'tag or chat, and on its own after each transcript for auto-tags (on by default), an auto-summary (if on) '
          'and matching speakers in long recordings. OpenRouter passes it on to the model you pick. With an '
          'OpenAI-compatible custom model, it goes to the address you entered, under that provider’s terms.', false),
    ]
  ),
  (
    HoloIcons.lock,
    [
      ('Screen off or locked', true),
      (': holo records in the background only during a recording you start. While it records, holo shows a '
          'notification if notifications are allowed; Android 12 and later also show the green microphone dot, '
          'even with notifications off.',
          false),
    ]
  ),
  (
    HoloIcons.key,
    [
      ('Your API keys', true),
      (' are stored encrypted on this phone. holo has no server and no analytics.', false),
    ]
  ),
];

/// AI on the phone (1.1.8), shown only where the phone can run it
/// ([dataUseBulletsFor]). Mirrors the privacy policy's "AI on your phone"
/// section (settings/privacy_policy_copy.dart).
const DataUseBullet dataUsePhoneBullet = (
  HoloIcons.cpu,
  [
    ('Made on this phone', true),
    (': with AI on this phone, the audio, transcript, tags, gist and a summary written on this phone never leave it. Its models '
        'download from github.com or huggingface.co only when you tap Download.', false),
  ]
);

/// With data use declined and speech to text on the phone: what still runs
/// there (setup's declined view, Settings › About & privacy).
String declinedPhoneSpeechText({required bool tags, required bool summary}) => switch ((tags, summary)) {
      (true, true) => AppText.declinedPhoneSpeechTagsSummary,
      (true, false) => AppText.declinedPhoneSpeechTags,
      (false, true) => AppText.declinedPhoneSpeechSummary,
      (false, false) => AppText.declinedPhoneSpeech,
    };

/// The bullets to show: [dataUseBullets], led by [dataUsePhoneBullet] when
/// this phone can run phone AI (PhoneAiSupport).
List<DataUseBullet> dataUseBulletsFor({required bool phoneAi}) => [
      if (phoneAi) dataUsePhoneBullet,
      ...dataUseBullets,
    ];
