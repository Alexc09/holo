// On-screen wording in assets/text/app_en.arb (how to edit it:
// assets/text/README.md). The file is in Flutter's ARB format, the one
// gen_l10n reads, so the keys and `{placeholders}` carry over when holo moves
// its wording there; until then [AppText] reads it at startup like every
// editable file (CODING_STANDARDS §1).

import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import 'config_file.dart';

const appTextAsset = 'assets/text/app_en.arb';

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> appTextConfigFiles = [(asset: appTextAsset, read: readAppText)];

/// Each message the code shows, with the placeholders it fills and the
/// wording used when the file lacks it.
const appTextMessages = <String, ({List<String> placeholders, String fallback})>{
  'transcribeAgainKeptTitle': (placeholders: ['title'], fallback: 'Couldn’t transcribe {title} again'),
  'transcribeAgainKept': (placeholders: [], fallback: 'Your old transcript is kept.'),
  'transcribeAgainTitle': (placeholders: [], fallback: 'Transcribe again?'),
  'transcribeAgainMessage': (
    placeholders: ['title'],
    fallback: 'This makes a new transcript for “{title}”. Your chat and your own tags stay.'
  ),
  'transcribeAgainButton': (placeholders: [], fallback: 'Transcribe again'),
  'transcribeOnly': (placeholders: [], fallback: 'Transcribe only'),
  'transcribeAndSummarize': (placeholders: [], fallback: 'Transcribe and summarize'),
  'summaryFromEarlier': (placeholders: [], fallback: 'Made from the earlier transcript.'),
  'summarizeAgain': (placeholders: [], fallback: 'Summarize again'),
  'askPickTooLong': (placeholders: ['model'], fallback: '1 more picked was too long for {model}'),
  'askPicksTooLong': (placeholders: ['count', 'model'], fallback: '{count} more picked were too long for {model}'),
  'askPickOverCap': (placeholders: ['limit'], fallback: '1 more picked didn’t fit in Ask’s {limit}-token limit'),
  'askPicksOverCap': (placeholders: ['count', 'limit'], fallback: '{count} more picked didn’t fit in Ask’s {limit}-token limit'),
  'noSpeechFound': (placeholders: [], fallback: 'No speech found'),
  'passagePlay': (placeholders: [], fallback: 'Play this passage'),
  'passageStop': (placeholders: [], fallback: 'Stop'),
  'voiceProfilesPickHint': (
    placeholders: [],
    fallback: 'Before transcribing, tick the saved people who speak in it. holo uses their voices to match audio.'
  ),
  'cloudModelsOnly': (placeholders: [], fallback: 'Only for cloud AI models.'),
  'awsReviewNeeded': (placeholders: [], fallback: 'Needs AWS review data retention turned on in this AWS region'),
  'awsReviewNeededTitle': (placeholders: [], fallback: 'Bedrock needs AWS review turned on'),
  'awsReviewNeededDetail': (
    placeholders: [],
    fallback: 'This model runs only when your AWS account has AWS review data retention turned on in the selected '
        'region. Turn it on with AWS’s Data Retention API, then tap Retry, or pick another model.'
  ),
  'phoneSpeakersFirst': (placeholders: [], fallback: 'Download speaker detection first'),
  'phoneModelsMissing': (placeholders: ['models'], fallback: 'Download {models} first, in Settings › Local inference.'),
  'phoneDownloadAddsSpeakers': (placeholders: ['size'], fallback: 'Also downloads speaker detection · {size} in all'),
  'phoneSpeakersMissed': (
    placeholders: [],
    fallback: 'Couldn’t tell the speakers apart, so everyone is Speaker A. Transcribe again to retry.'
  ),
  'phoneSpeakersNeededHelp': (
    placeholders: [],
    fallback: 'Download both speaker models above first. Phone transcription needs them.'
  ),
  // Where AI runs (1.1.8, 2026-11-22): free per-job picks in Both.
  'aiPlaceBoth': (placeholders: [], fallback: 'Both'),
  'aiModeNowBoth': (placeholders: [], fallback: 'AI mode is now Both, so local or cloud models can be used'),
  'wherePhoneSub': (
    placeholders: [],
    fallback: 'Transcripts, speakers, tags and summaries. Nothing leaves this phone, so no chat or Ask.'
  ),
  'whereBothSub': (placeholders: [], fallback: 'Pick the phone or the cloud for each job. Chat and Ask use the cloud.'),
  'phoneOnlyLockTitle': (placeholders: [], fallback: 'AI runs on this phone only'),
  'phoneOnlyLockBody': (
    placeholders: [],
    fallback: 'Nothing leaves this phone, so cloud summaries, chat and Ask are off. Switch to Both to use cloud models.'
  ),
  'switchToBoth': (placeholders: [], fallback: 'Switch to Both'),
  'switchToBothTitle': (placeholders: [], fallback: 'Switch to Both?'),
  'switchToBothPhoneModel': (
    placeholders: ['model'],
    fallback: '{model} runs on this phone. To use it, Where AI runs changes from In the cloud to Both, so local or '
        'cloud models can be used.'
  ),
  'switchToBothCloudAudio': (
    placeholders: ['model', 'provider'],
    fallback: '{model} runs in the cloud: this job will send the recording’s audio to {provider}. To use it, '
        'Where AI runs changes from On this phone to Both, so local or cloud models can be used.'
  ),
  'switchToBothCloudTranscript': (
    placeholders: ['model', 'provider'],
    fallback: '{model} runs in the cloud: this job will send the transcript to {provider}. To use it, '
        'Where AI runs changes from On this phone to Both, so local or cloud models can be used.'
  ),
  // Stop transcribing and Transcribe with… (recording page, 2026-11-22).
  'stopTranscribing': (placeholders: [], fallback: 'Stop transcribing'),
  'stoppingTranscription': (placeholders: [], fallback: 'Stopping…'),
  'transcriptionStopped': (placeholders: [], fallback: 'Transcription stopped'),
  'recordingKept': (placeholders: [], fallback: 'The recording is kept.'),
  'partStillCharged': (placeholders: ['provider'], fallback: 'The part already sent is still charged by {provider}.'),
  'transcribeWith': (placeholders: [], fallback: 'Transcribe with…'),
  'transcribeWithNote': (placeholders: [], fallback: 'Also becomes the default in Settings › Models & defaults.'),
  'transcribeWithHint': (placeholders: [], fallback: 'Long-press to pick the model'),
  // The Summary tab's summary written on the phone (1.1.8, 2026-11-22).
  'phoneSummaryLine': (placeholders: ['model'], fallback: 'Written on this phone · {model}'),
  'phoneSummaryOfferTitle': (placeholders: [], fallback: 'Summarize on this phone'),
  'phoneSummaryOfferNoKey': (placeholders: ['minutes'], fallback: 'No cloud key, so the phone can write the summary: an overview and key points, no decisions or action items. About {minutes}; it may have mistakes.'),
  'phoneSummaryOfferPhoneOnly': (placeholders: ['minutes'], fallback: 'AI runs on this phone only, so the phone can write the summary: an overview and key points, no decisions or action items. About {minutes}; it may have mistakes.'),
  'phoneSummaryReplaces': (placeholders: [], fallback: 'It replaces this summary.'),
  'phoneSummaryModelNeeded': (placeholders: ['model'], fallback: 'Summaries on this phone need {model}. Download it once in Settings › Local inference.'),
  'phoneSummaryModelOnItsWay': (placeholders: ['model', 'status'], fallback: '{model}, the model it uses, is on its way ({status}).'),
  'phoneSummaryWriting': (placeholders: ['step', 'time'], fallback: '{step} · {time}. On this phone; it keeps going if you leave this page.'),
  'phoneSummaryWaiting': (placeholders: [], fallback: 'Waiting for the phone'),
  'phoneSummaryPart': (placeholders: ['part', 'parts'], fallback: 'Part {part} of {parts}'),
  'phoneSummaryOverviewStep': (placeholders: [], fallback: 'Overview'),
  'phoneSummaryFailed': (placeholders: [], fallback: 'Something went wrong on the phone'),
  'phoneSummaryNotice': (placeholders: [], fallback: 'Summarizing on this phone…'),
  'phoneSummaryNoticeStep': (placeholders: ['step'], fallback: 'Summarizing on this phone · {step}…'),
  // Save to phone remembers its folder; Import settings keeps the Recordings folder (2026-11-23).
  'saveToFolderAgain': (placeholders: ['folder'], fallback: 'Save to {folder} again'),
  'pickAnotherFolder': (placeholders: [], fallback: 'Pick another folder'),
  'saveFolderFailed': (placeholders: ['folder'], fallback: 'Couldn’t save to {folder}'),
  'importSettingsMessage': (
    placeholders: [],
    fallback: 'Your models, tags, prompts, theme and folders are replaced with the ones in the file. API keys and '
        'the Recordings folder are not changed.'
  ),
};

/// The messages, read from the file.
abstract final class AppText {
  /// Toast when Transcribe again ends without a new transcript; [title] is
  /// the recording's name already in quotes (JobNotifications.quote).
  static String transcribeAgainKeptTitle(String title) => _fill('transcribeAgainKeptTitle', {'title': title});

  static String get transcribeAgainKept => _fill('transcribeAgainKept', const {});

  /// ⋮ › Transcribe again's confirm: the title, the message ([title] is the
  /// recording's name, without quotes) and the one button.
  static String get transcribeAgainTitle => _fill('transcribeAgainTitle', const {});

  static String transcribeAgainMessage(String title) => _fill('transcribeAgainMessage', {'title': title});

  static String get transcribeAgainButton => _fill('transcribeAgainButton', const {});

  /// Its two buttons over a summary a cloud AI can remake: keep the summary,
  /// or make a new one.
  static String get transcribeOnly => _fill('transcribeOnly', const {});

  static String get transcribeAndSummarize => _fill('transcribeAndSummarize', const {});

  /// The Summary tab's line over a summary Transcribe only kept, and its
  /// button.
  static String get summaryFromEarlier => _fill('summaryFromEarlier', const {});

  static String get summarizeAgain => _fill('summarizeAgain', const {});

  /// Ask across recordings: after "Read 2 of 12 recordings" when picks were
  /// left out because, with the others, they didn't fit the model's input
  /// limit ([model] is its name): one pick, or [count] of them.
  static String askPickTooLong(String model) => _fill('askPickTooLong', {'model': model});

  static String askPicksTooLong(int count, String model) =>
      _fill('askPicksTooLong', {'count': '$count', 'model': model});

  /// The same when Ask's own limit (app.json `maxPickTokens`, which [limit]
  /// gives as "200,000") was the smaller one.
  static String askPickOverCap(String limit) => _fill('askPickOverCap', {'limit': limit});

  static String askPicksOverCap(int count, String limit) =>
      _fill('askPicksOverCap', {'count': '$count', 'limit': limit});

  /// Home's row for a recording whose transcript has no words in it, as the
  /// notification says.
  static String get noSpeechFound => _fill('noSpeechFound', const {});

  /// Save voice › a speaker's passages: the screen-reader label of the ▶
  /// next to each passage, and of its ■ while that passage plays.
  static String get passagePlay => _fill('passagePlay', const {});

  static String get passageStop => _fill('passageStop', const {});

  /// Voice profiles, above the saved people: what ticking them does.
  static String get voiceProfilesPickHint => _fill('voiceProfilesPickHint', const {});

  /// Models & defaults, On this phone: the first words of a setting's help
  /// when it applies only to cloud models (Parallel chunks; Auto-summarize
  /// with a cloud summary model).
  static String get cloudModelsOnly => _fill('cloudModelsOnly', const {});

  /// A Bedrock model that needs the account opted in to AWS review (data
  /// retention mode aws_review; Claude Fable 5 and later) was refused
  /// because it isn't, in this region: the reason a failed summary shows,
  /// and the chat error card's title and text.
  static String get awsReviewNeeded => _fill('awsReviewNeeded', const {});

  static String get awsReviewNeededTitle => _fill('awsReviewNeededTitle', const {});

  static String get awsReviewNeededDetail => _fill('awsReviewNeededDetail', const {});

  /// Phone transcription needs both speaker packs (user, 2026-11-22). A
  /// model menu's line for the phone speech model while only they are
  /// missing.
  static String get phoneSpeakersFirst => _fill('phoneSpeakersFirst', const {});

  /// A phone transcription that started without some of its models;
  /// [models] are their names ("pyannote segmentation 3.0 and 3D-Speaker
  /// CAM++").
  static String phoneModelsMissing(List<String> models) => _fill('phoneModelsMissing', {'models': _joinNames(models)});

  /// Over a phone transcript whose speaker detection failed (Detect speakers
  /// on, both speaker models here), so it has one speaker.
  static String get phoneSpeakersMissed => _fill('phoneSpeakersMissed', const {});

  /// Under a speech model on Settings › Local inference when its Download
  /// also fetches the speaker packs; [size] is the whole download ("210 MB").
  static String phoneDownloadAddsSpeakers(String size) => _fill('phoneDownloadAddsSpeakers', {'size': size});

  /// The greyed Detect speakers switch's help while a speaker pack is
  /// missing.
  static String get phoneSpeakersNeededHelp => _fill('phoneSpeakersNeededHelp', const {});

  /// Where AI runs' third choice (Settings, setup, toasts).
  static String get aiPlaceBoth => _fill('aiPlaceBoth', const {});

  /// Toast after a lock card's Switch to Both (with Undo).
  static String get aiModeNowBoth => _fill('aiModeNowBoth', const {});

  /// Settings › Where AI runs: the line under On this phone.
  static String get wherePhoneSub => _fill('wherePhoneSub', const {});

  /// Settings › Where AI runs: the line under Both.
  static String get whereBothSub => _fill('whereBothSub', const {});

  /// The summaries / chat / Ask lock while AI runs on this phone only and a
  /// key is saved: its title and text, and its button.
  static String get phoneOnlyLockTitle => _fill('phoneOnlyLockTitle', const {});
  static String get phoneOnlyLockBody => _fill('phoneOnlyLockBody', const {});
  static String get switchToBoth => _fill('switchToBoth', const {});

  /// The question before a model pick Where AI runs doesn't allow.
  static String get switchToBothTitle => _fill('switchToBothTitle', const {});

  /// Its text for a phone [model] picked while AI runs in the cloud.
  static String switchToBothPhoneModel(String model) => _fill('switchToBothPhoneModel', {'model': model});

  /// Its text for a cloud speech-to-text [model] of [provider] picked while
  /// AI runs on this phone only: it sends the recording's audio.
  static String switchToBothCloudAudio(String model, String provider) =>
      _fill('switchToBothCloudAudio', {'model': model, 'provider': provider});

  /// Its text for a cloud tags or summaries [model] of [provider] picked
  /// while AI runs on this phone only: it sends the transcript.
  static String switchToBothCloudTranscript(String model, String provider) =>
      _fill('switchToBothCloudTranscript', {'model': model, 'provider': provider});

  /// The recording page's Transcribe button while this recording is being
  /// transcribed, and the background-work notification's button; after a
  /// tap, until the job has stopped.
  static String get stopTranscribing => _fill('stopTranscribing', const {});
  static String get stoppingTranscription => _fill('stoppingTranscription', const {});

  /// The toast after Stop transcribing, and its line for a first
  /// transcription (Transcribe again's is [transcribeAgainKept]).
  static String get transcriptionStopped => _fill('transcriptionStopped', const {});
  static String get recordingKept => _fill('recordingKept', const {});

  /// After that toast's line, when a cloud part was on its way at the Stop:
  /// it still answers and [provider] (its name, "OpenAI") bills it.
  static String partStillCharged(String provider) => _fill('partStillCharged', {'provider': provider});

  /// Long-press on Transcribe / Transcribe again: the model menu's title,
  /// its note, and the buttons' screen-reader hint.
  static String get transcribeWith => _fill('transcribeWith', const {});
  static String get transcribeWithNote => _fill('transcribeWithNote', const {});
  static String get transcribeWithHint => _fill('transcribeWithHint', const {});

  /// A summary written on the phone (it was "Rough notes"): the grey line
  /// under its heading ([model] is the phone model's name), the offer while
  /// no cloud summary can run ([minutes] is "3 minutes"), the model it
  /// needs, the card while it's written ([step] from [phoneSummaryWaiting],
  /// [phoneSummaryPart], [phoneSummaryOverviewStep]; [time] "1:42"), a
  /// failure and the notification.
  static String phoneSummaryLine(String model) => _fill('phoneSummaryLine', {'model': model});

  static String get phoneSummaryOfferTitle => _fill('phoneSummaryOfferTitle', const {});

  static String phoneSummaryOfferNoKey(String minutes) => _fill('phoneSummaryOfferNoKey', {'minutes': minutes});

  static String phoneSummaryOfferPhoneOnly(String minutes) => _fill('phoneSummaryOfferPhoneOnly', {'minutes': minutes});

  static String get phoneSummaryReplaces => _fill('phoneSummaryReplaces', const {});

  static String phoneSummaryModelNeeded(String model) => _fill('phoneSummaryModelNeeded', {'model': model});

  static String phoneSummaryModelOnItsWay(String model, String status) =>
      _fill('phoneSummaryModelOnItsWay', {'model': model, 'status': status});

  static String phoneSummaryWriting(String step, String time) => _fill('phoneSummaryWriting', {'step': step, 'time': time});

  static String get phoneSummaryWaiting => _fill('phoneSummaryWaiting', const {});

  static String phoneSummaryPart(int part, int parts) => _fill('phoneSummaryPart', {'part': '$part', 'parts': '$parts'});

  static String get phoneSummaryOverviewStep => _fill('phoneSummaryOverviewStep', const {});

  static String get phoneSummaryFailed => _fill('phoneSummaryFailed', const {});

  static String get phoneSummaryNotice => _fill('phoneSummaryNotice', const {});

  static String phoneSummaryNoticeStep(String step) => _fill('phoneSummaryNoticeStep', {'step': step});

  /// Save to phone after a first save (Backup ready, Settings file ready,
  /// a voice profile file): the button that saves into the last folder
  /// again ([folder] is its name, "Download"), and the one that opens
  /// Android's folder picker instead.
  static String saveToFolderAgain(String folder) => _fill('saveToFolderAgain', {'folder': folder});

  static String get pickAnotherFolder => _fill('pickAnotherFolder', const {});

  /// Toast when the last folder refused the save; the reason goes under it
  /// and the folder picker opens.
  static String saveFolderFailed(String folder) => _fill('saveFolderFailed', {'folder': folder});

  /// The "Import settings?" confirmation's text.
  static String get importSettingsMessage => _fill('importSettingsMessage', const {});
}

Map<String, String> _texts = const {};

/// "A", "A and B", "A, B and C".
String _joinNames(List<String> names) =>
    names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

String _fill(String key, Map<String, String> values) {
  var text = _texts[key] ?? appTextMessages[key]!.fallback;
  values.forEach((name, value) => text = text.replaceAll('{$name}', value));
  return text;
}

/// Reads [text] (the file) into [AppText]. A message that is missing, empty
/// or lacks a placeholder the code fills keeps its fallback, and a key the
/// code doesn't read is reported; a file that can't be read at all leaves
/// the messages as they were, so a broken edit can't stop holo starting.
void readAppText(String text) {
  try {
    _texts = parseAppText(text, problem: (p) => debugPrint('Text: $p'));
  } catch (e) {
    debugPrint('Text: $appTextAsset could not be read: $e');
  }
}

/// The file's usable messages by key; [problem] gets each fault.
Map<String, String> parseAppText(String text, {void Function(String problem)? problem}) {
  final report = problem ?? (_) {};
  final json = jsonDecode(text);
  if (json is! Map<String, dynamic>) throw const FormatException('app_en.arb must be a JSON object');
  final out = <String, String>{};
  for (final key in json.keys) {
    if (key.startsWith('@')) continue;
    final message = appTextMessages[key];
    if (message == null) {
      report('unknown message "$key"');
      continue;
    }
    final value = json[key];
    if (value is! String || value.trim().isEmpty) {
      report('"$key" must be some text');
      continue;
    }
    final missing = message.placeholders.where((name) => !value.contains('{$name}'));
    if (missing.isNotEmpty) {
      report('"$key" must contain ${missing.map((n) => '{$n}').join(', ')}');
      continue;
    }
    out[key] = value;
  }
  for (final key in appTextMessages.keys) {
    if (!json.containsKey(key)) report('"$key" is missing');
  }
  return out;
}
