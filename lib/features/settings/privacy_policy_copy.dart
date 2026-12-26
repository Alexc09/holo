// The privacy policy text (D27). ONE source for the in-app page
// (screens/privacy_policy_page.dart) and docs/PRIVACY.md, which is
// generated from [privacyPolicyMarkdown] so it can be hosted unchanged.
// test/s4_privacy_policy_page_test.dart fails when the two drift; to
// regenerate the file run
//   UPDATE_PRIVACY_MD=1 flutter test --no-pub test/s4_privacy_policy_page_test.dart
//
// Every sentence must stay true to the code. Re-check it when providers,
// storage, permissions or backups change, and keep it in step with
// onboarding's data_use_copy.dart.
import '../../core/services/ai_report.dart' show aiReportEmail;

/// A paragraph or a bullet, with an optional bold [lead] run before [text]
/// (the text carries its own leading space or colon).
class PolicyLine {
  const PolicyLine(this.text, {this.lead}) : bullet = false;
  const PolicyLine.bullet(this.text, {this.lead}) : bullet = true;

  final String? lead;
  final String text;
  final bool bullet;
}

class PolicySection {
  const PolicySection(this.title, this.lines);
  final String title;
  final List<PolicyLine> lines;
}

const privacyPolicyTitle = 'Privacy policy';
const privacyPolicyUpdated = 'Last updated: 25 December 2026';

const privacyPolicyIntro = 'holo records your conversations and, with an AI provider you set up, turns them into '
    'transcripts, summaries and answers. This page explains what holo keeps, what it sends and to whom.';

final privacyPolicySections = <PolicySection>[
  PolicySection('The short version', [
    PolicyLine.bullet(
      ' holo has no server and no account to sign up for. The people who make holo never receive your '
      'recordings, transcripts, keys or anything else, unless you email them yourself (for example to report an '
      'AI reply).',
      lead: 'No server.',
    ),
    PolicyLine.bullet(' No analytics, no crash reporting, no tracking and no ads.', lead: 'Nothing tracks you.'),
    PolicyLine.bullet(
      ' Recordings, transcripts, summaries, chats, tags, folders, voice profiles and settings are stored only on '
      'this phone.',
      lead: 'Your data stays on your phone.',
    ),
    PolicyLine.bullet(
      ' When you use an AI feature, holo sends what that feature needs straight from your phone to the AI '
      'provider you set up, using your own API key.',
      lead: 'You choose what is sent.',
    ),
  ]),
  PolicySection('What holo keeps on your phone', [
    PolicyLine.bullet(
      ': audio files in holo’s private storage, which other apps can’t read. If you pick a different '
      'recordings folder in Settings › Storage & backup, new recordings and imported audio are saved there instead.',
      lead: 'Recordings',
    ),
    PolicyLine.bullet(
      ': the names and voice clips you save, in holo’s private storage. They’re included in backups, and sent only '
      'to your chosen cloud AI provider when a transcription uses them. When a long recording is sent in parts, '
      'the names also go to your tag model’s provider, which matches the speakers between the parts. '
      'With AI on the phone they never leave it. '
      'A voice can identify someone, so save only people who agree.',
      lead: 'Voice profiles',
    ),
    PolicyLine.bullet(': in a local database in holo’s private storage.',
        lead: 'Transcripts, summaries, chats, tags and folders'),
    PolicyLine.bullet(': in holo’s private storage.', lead: 'Settings, prompts and recent searches'),
    PolicyLine.bullet(
      ': one line per AI request with the task, the model, its size (tokens or minutes) and the cost. It holds '
      'none of your content. Settings › API usage & costs is built from it.',
      lead: 'A cost log',
    ),
    PolicyLine('holo is left out of Android’s automatic cloud backup, so your phone doesn’t copy this data to '
        'your Google account.'),
  ]),
  PolicySection('Your API keys', [
    PolicyLine('holo works with API keys you get from each provider and paste in yourself.'),
    PolicyLine.bullet('They are stored encrypted on your phone, in Android’s encrypted storage, locked with a key '
        'kept in the Android Keystore.'),
    PolicyLine.bullet('Each key is sent only to the provider it belongs to, to sign your requests. It never goes '
        'anywhere else.'),
    PolicyLine.bullet('The key of an OpenAI-compatible custom model is stored the same way and sent only to the '
        'https:// address you entered for that model. holo doesn’t follow redirects, so it can’t be passed on to '
        'another address.'),
    PolicyLine.bullet('When you check a key, holo makes one small request to that provider to see if it works.'),
    PolicyLine.bullet('Keys are never put in backups or settings exports. Removing a key in Settings › API keys '
        'erases it from your phone, and deleting the last custom model at an address erases that address’s key.'),
  ]),
  PolicySection('AI on your phone', [
    PolicyLine('Local inference is off until you turn it on.'),
    PolicyLine.bullet(
      ': when you use AI on the phone, the audio, the transcript, the tags, the one-line gist and a summary written '
      'on the phone are made there and never leave it.',
      lead: 'Made on the phone',
    ),
    PolicyLine.bullet(
      ': a model is downloaded from github.com or huggingface.co only when you tap Download. Those sites see your '
      'IP address and the file requested, nothing else.',
      lead: 'Model downloads',
    ),
    PolicyLine.bullet(
      ': when you pick people from your voice profiles, holo works out a voiceprint on the phone for each '
      'transcription. Voiceprints are never stored and never sent anywhere.',
      lead: 'Voice profiles matched on the phone',
    ),
  ]),
  PolicySection('What goes to AI providers', [
    PolicyLine('This section is about cloud AI providers. holo sends something only when you use a feature, and only to providers you’ve added a key for. '
        'It goes straight from your phone to the provider. There is no holo server in between.'),
    PolicyLine('Everything holo sends travels over encrypted HTTPS connections.'),
    PolicyLine.bullet(
      ': goes to OpenAI, Google Gemini, Meta or Deepgram, whichever transcription model you choose. If you turn on '
      'Auto-transcribe (it’s off until you do), each new recording is sent as soon as you stop. With OpenAI, '
      'holo also sends a few short clips (2 to 10 seconds) of each voice from the same recording, so speakers '
      'keep their labels across a long recording.',
      lead: 'Audio, for transcripts',
    ),
    PolicyLine.bullet(
      ': if you pick people from your voice profiles before a transcription (or when holo asks for known speakers), '
      'their saved clips go only to the same transcription provider, with every part of the recording that’s '
      'sent, so it can tell who is who. With Google Gemini, each part also goes a second time, with the clips '
      '(labelled Person 1, Person 2…, never by name), to Gemini 3.8 Flash under the same key, which says who is speaking. OpenAI gets '
      'one clip of each person, for up to 4 people. With nobody picked, no clips are sent.',
      lead: 'Voice clips, for naming speakers',
    ),
    PolicyLine.bullet(
      ': goes to the provider of the model you choose: OpenAI, Anthropic, Google Gemini, OpenRouter, AWS '
      'Bedrock or Meta. Custom models you add run on AWS Bedrock, OpenRouter or the OpenAI-compatible address you entered. '
      'Your question, your prompt and your list of allowed tags go with it, and for speaker matching the names '
      'of the people you picked.',
      lead: 'Transcript text, for summaries, chat, tags and speaker matching',
    ),
    PolicyLine.bullet(
      ': if you add one in Settings › Custom models, the transcript text, questions and prompts of the summaries, '
      'chats and tags that use it go to the https:// address you entered. That can be any service (Groq, Together, '
      'Fireworks, Mistral, DeepSeek and others) or your own server. holo doesn’t know who runs it: what you send is handled '
      'under that provider’s own terms and privacy policy.',
      lead: 'OpenAI-compatible custom models',
    ),
    PolicyLine.bullet(
      ': the titles, dates, lengths, folders, tags, speaker names and short summaries (the one-line gist and, '
      'when there’s a summary, its overview) of the recordings in the scope you pick go to your chat model’s '
      'provider, then the transcripts of the few recordings holo picks '
      '(up to 5; all of them when they’re small enough to fit). The one-line gists are written during the tagging or '
      'summarizing requests that already read each transcript, so nothing extra is sent for them; only if you '
      'tap Prepare older recordings does holo send one request per older recording to your tag model’s provider.',
      lead: 'Asking across recordings',
    ),
    PolicyLine.bullet(
      ': auto-tags (on by default), an auto-summary (only if you turn it on), and matching speakers between the '
      'parts of a long recording.',
      lead: 'Sent on its own after a transcript',
    ),
    PolicyLine('Deepgram only ever gets audio. Anthropic, OpenRouter, AWS Bedrock and OpenAI-compatible addresses only '
        'ever get text. OpenRouter passes your request on to the company that runs the model you picked.'),
    PolicyLine('Each provider handles what you send under its own privacy policy and the terms of your account '
        'with it.'),
    PolicyLine('Claude Fable 5.2 and Claude Opus 5.6 on AWS Bedrock need AWS review turned on in your AWS account: AWS '
        'then keeps what you send them for up to 30 days and may have people review it.'),
  ]),
  PolicySection('The providers and their privacy policies', [
    PolicyLine.bullet(' (audio and text, api.openai.com): https://openai.com/policies/privacy-policy', lead: 'OpenAI'),
    PolicyLine.bullet(' (audio and text, generativelanguage.googleapis.com): https://policies.google.com/privacy',
        lead: 'Google Gemini'),
    PolicyLine.bullet(' (audio and text, api.meta.ai): https://www.facebook.com/privacy/policy/', lead: 'Meta'),
    PolicyLine.bullet(' (audio, api.deepgram.com): https://deepgram.com/privacy', lead: 'Deepgram'),
    PolicyLine.bullet(' (text, api.anthropic.com): https://www.anthropic.com/legal/privacy', lead: 'Anthropic'),
    PolicyLine.bullet(' (text, openrouter.ai): https://openrouter.ai/privacy', lead: 'OpenRouter'),
    PolicyLine.bullet(' (text, sent to the AWS region you choose. For the Claude models, AWS may process a request in another AWS region (AWS global cross-Region inference)): '
        'https://aws.amazon.com/privacy/', lead: 'AWS Bedrock'),
    PolicyLine.bullet(' (text, the https:// address you entered): the policy of the service that runs it.',
        lead: 'OpenAI-compatible custom models'),
  ]),
  PolicySection('How long providers keep it', [
    PolicyLine('holo can’t decide what a provider keeps. That’s set by the provider’s policy and your account '
        'settings with it.'),
    PolicyLine('Where holo can limit it, it does. For Gemini transcripts, holo asks Google not to store the request, '
        'and deletes the uploaded audio right after the transcript comes back. Google would otherwise keep '
        'uploads for 48 hours. For Deepgram transcripts, holo asks Deepgram not to keep the audio for training its '
        'models.'),
  ]),
  PolicySection('Backups and exports', [
    PolicyLine('Backups and exports go only where you send them: a folder you pick in the system file picker, or '
        'an app you pick in the share sheet. holo never uploads them anywhere.'),
    PolicyLine('A backup holds your recordings, transcripts, summaries, chats, settings and every voice profile, '
        'but no API keys. It isn’t encrypted, so keep it somewhere safe. Restoring one replaces every voice profile '
        'on this phone with the backup’s.'),
    PolicyLine('Export in Settings › Voice profiles puts the people you pick, with their voice clips, in one file. '
        'A voice can identify someone, so share it only with people you trust.'),
    PolicyLine('Audio files, backups and voice profile files you import are read only from the file you choose.'),
  ]),
  PolicySection('Notifications and widgets', [
    PolicyLine('Notifications are made on your phone. Nothing is pushed from a server. Notifications and '
        'home-screen widgets can show a recording’s title.'),
  ]),
  PolicySection('Permissions', [
    PolicyLine.bullet(
      ': to record. holo uses it only during a recording you start. While it records, holo shows a notification if '
      'notifications are allowed; Android 12 and later also show the green microphone dot, even with notifications '
      'off.',
      lead: 'Microphone',
    ),
    PolicyLine.bullet(': for the recording notification, and to tell you when a transcript or summary is ready.',
        lead: 'Notifications'),
    PolicyLine.bullet(': so a recording, transcript, summary, answer or tagging keeps going when the screen is off '
        'or you switch apps.', lead: 'Background work'),
    PolicyLine.bullet(': to reach the providers you set up, and to wait for a connection when you’re offline.',
        lead: 'Internet and network status'),
    PolicyLine.bullet(': to import audio you pick and to save into a folder you choose (storage only on Android 10 '
        'and older).', lead: 'Audio files and storage'),
    PolicyLine('One library holo uses also declares permission to start when your phone restarts. holo doesn’t '
        'use it.'),
  ]),
  PolicySection('Deleting your data', [
    PolicyLine.bullet('Delete a recording in holo to remove its audio, transcript, summary, chat and tags from your '
        'phone. The cost log keeps its lines, with no content, so your spending totals stay right.'),
    PolicyLine.bullet('Delete a person or a clip in Settings › Voice profiles to remove it. Its audio is kept hidden '
        'for at least an hour so Undo can bring it back, then erased the next time holo uses its voice clips. Clips '
        'are copies, so deleting the recording a clip came from doesn’t delete the clip.'),
    PolicyLine.bullet('To remove everything, clear holo’s storage in Android settings, or uninstall holo.'),
    PolicyLine.bullet('Recordings saved to a folder you picked, and backups or exports you saved or shared, stay '
        'where they are. Delete those yourself.'),
    PolicyLine.bullet('What a provider already received is kept or deleted under its own policy. Your account with '
        'it may let you delete it.'),
  ]),
  PolicySection('Children', [
    PolicyLine('holo isn’t made for children under 13. holo’s makers don’t collect personal data from anyone, '
        'children included.'),
  ]),
  PolicySection('Changes to this policy', [
    PolicyLine('If this policy changes, the new version comes with an app update and the date at the top changes.'),
  ]),
  PolicySection('Reporting an AI reply', [
    PolicyLine('If an AI reply or summary is offensive or harmful, you can report it. holo opens your own email '
        'app with a draft to $aiReportEmail holding the reason you picked, your note, the model, the reported '
        'text and your holo and Android versions. A report is sent only if you choose to send that email; holo '
        'sends nothing itself.'),
  ]),
  PolicySection('Contact', [
    PolicyLine('holo is made by Alex.'),
    PolicyLine('Questions about this policy or your data? Email hello@useholo.app.'),
  ]),
];

/// The same policy as Markdown, for docs/PRIVACY.md.
String privacyPolicyMarkdown() {
  final b = StringBuffer()
    ..writeln('<!-- Generated from lib/features/settings/privacy_policy_copy.dart. Edit it there, then run')
    ..writeln('     UPDATE_PRIVACY_MD=1 flutter test --no-pub test/s4_privacy_policy_page_test.dart -->')
    ..writeln()
    ..writeln('# $privacyPolicyTitle')
    ..writeln()
    ..writeln('_${privacyPolicyUpdated}_')
    ..writeln()
    ..writeln(privacyPolicyIntro);
  for (final s in privacyPolicySections) {
    b
      ..writeln()
      ..writeln('## ${s.title}');
    var lastBullet = false;
    for (final l in s.lines) {
      final text = l.lead == null ? l.text : '**${l.lead}**${l.text}';
      if (!(l.bullet && lastBullet)) b.writeln();
      b.writeln(l.bullet ? '- $text' : text);
      lastBullet = l.bullet;
    }
  }
  return b.toString();
}
