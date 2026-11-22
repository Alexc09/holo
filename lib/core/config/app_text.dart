// On-screen wording in assets/text/app_en.arb (how to edit it:
// assets/text/README.md). The file is in Flutter's ARB format, the one
// gen_l10n reads, so the keys and `{placeholders}` carry over when holo moves
// its wording there; until then [AppText] reads it at startup like every
// editable file (CODING_BEST_PRACTICES §1).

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
  'awsReviewNeeded': (placeholders: [], fallback: 'Needs AWS review data retention turned on in this AWS region'),
  'awsReviewNeededTitle': (placeholders: [], fallback: 'Bedrock needs AWS review turned on'),
  'awsReviewNeededDetail': (
    placeholders: [],
    fallback: 'This model runs only when your AWS account has AWS review data retention turned on in the selected '
        'region. Turn it on with AWS’s Data Retention API, then tap Retry, or pick another model.'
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

  /// A Bedrock model that needs the account opted in to AWS review (data
  /// retention mode aws_review; Claude Fable 5 and later) was refused
  /// because it isn't, in this region: the reason a failed summary shows,
  /// and the chat error card's title and text.
  static String get awsReviewNeeded => _fill('awsReviewNeeded', const {});

  static String get awsReviewNeededTitle => _fill('awsReviewNeededTitle', const {});

  static String get awsReviewNeededDetail => _fill('awsReviewNeededDetail', const {});
}

Map<String, String> _texts = const {};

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
