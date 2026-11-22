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
  'askPickTooLong': (placeholders: ['model'], fallback: '1 more picked was too long for {model}'),
  'askPicksTooLong': (placeholders: ['count', 'model'], fallback: '{count} more picked were too long for {model}'),
  'askPickOverCap': (placeholders: ['limit'], fallback: '1 more picked didn’t fit in Ask’s {limit}-token limit'),
  'askPicksOverCap': (placeholders: ['count', 'limit'], fallback: '{count} more picked didn’t fit in Ask’s {limit}-token limit'),
  'noSpeechFound': (placeholders: [], fallback: 'No speech found'),
  'passagePlay': (placeholders: [], fallback: 'Play this passage'),
  'passageStop': (placeholders: [], fallback: 'Stop'),
};

/// The messages, read from the file.
abstract final class AppText {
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
