// What "How to use holo" teaches (D26): one page per step of the journey,
// each with a live mini demo on top and its tips below.
//
// The words live in assets/text/help_en.json (how-to: assets/text/README.md):
// pages in order, each with an id, a title and tips. This file turns them
// into [HelpPage]s: the page id picks its demo from [helpDemos], and a tip's
// icon, trick and picture names map to [HoloIcons], [HelpTrick] and
// [helpPictures].
// test/help_content_test.dart fails on an unknown name; at runtime a bad
// name falls back (no demo, holo's logo, no trick) instead of crashing.
//
// RULE: when a new gesture or trick ships, add it to [HelpTrick],
// give it a tip on the right page in the JSON (and its demo, if it's a
// gesture), or test/s6_help_demos_test.dart fails.

import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../core/services/ai_report.dart' show aiReportEmail;
import '../../core/widgets/holo_icon.dart';
import 'demos/ask_demo.dart';
import 'demos/background_demo.dart';
import 'demos/chat_demo.dart';
import 'demos/hold_row_demo.dart';
import 'demos/jump_demo.dart';
import 'demos/name_speakers_demo.dart';
import 'demos/phone_demo.dart';
import 'demos/price_demo.dart';
import 'demos/prompt_demo.dart';
import 'demos/pull_search_demo.dart';
import 'demos/record_demo.dart';
import 'demos/recording_tabs_demo.dart';
import 'demos/speakers_demo.dart';
import 'demos/voice_profiles_demo.dart';
import 'help_pictures.dart';

/// Every quick trick the help must cover (one tip each, at least).
enum HelpTrick {
  record,
  pullToSearch,
  newFolderChip,
  slideToPick,
  swipeRename,
  swipeDelete,
  recordingTabs,
  tapLine,
  speedSlider,
  moreMenu,
  speakerPreview,
  renameMerge,
  matchSpeakers,
  saveVoice,
  whoIsIn,
  chatCitations,
  newChat,
  askAcross,
  holdModelPrice,
  holdPlaceholder,
  jumpButton,
  costLink,
  backgroundWork,
  holdTranscribe,
}

/// One tip: icon (null = the AI mark), title, text, the trick it teaches,
/// and an optional still [picture] under it (help_pictures.dart).
@immutable
class HelpTip {
  const HelpTip(this.icon, this.title, this.rawText, {this.trick, this.picture});
  final HoloIcons? icon;
  final String title;

  /// The text as written, `{{placeholders}}` and all.
  final String rawText;
  final HelpTrick? trick;
  final HelpPictureBuilder? picture;

  /// The text with [helpPlaceholders] filled in when it's read, so a value
  /// from another editable file (app.json) is current whichever file was
  /// read first.
  String get text => fillHelpPlaceholders(rawText);
}

/// Builds a page's demo; [active] is false while the page isn't on screen.
typedef HelpDemoBuilder = Widget Function(bool active);

@immutable
class HelpPage {
  const HelpPage({required this.id, required this.title, required this.demo, required this.tips});

  /// The JSON page id; it picks [demo] from [helpDemos].
  final String id;
  final String title;
  final HelpDemoBuilder demo;
  final List<HelpTip> tips;
}

Widget _record(bool active) => RecordDemo(active: active);
Widget _phone(bool active) => PhoneDemo(active: active);
Widget _search(bool active) => PullSearchDemo(active: active);
Widget _hold(bool active) => HoldRowDemo(active: active);
Widget _tabs(bool active) => RecordingTabsDemo(active: active);
Widget _speakers(bool active) => SpeakersDemo(active: active);
Widget _voices(bool active) => VoiceProfilesDemo(active: active);
Widget _names(bool active) => NameSpeakersDemo(active: active);
Widget _chat(bool active) => ChatDemo(active: active);
Widget _ask(bool active) => AskDemo(active: active);
Widget _jump(bool active) => JumpDemo(active: active);
Widget _price(bool active) => PriceDemo(active: active);
Widget _prompts(bool active) => PromptDemo(active: active);
Widget _away(bool active) => BackgroundDemo(active: active);
Widget _noDemo(bool active) => const SizedBox.shrink();

/// Each JSON page id's demo.
const Map<String, HelpDemoBuilder> helpDemos = {
  'record': _record,
  'on-this-phone': _phone,
  'find': _search,
  'hold-swipe': _hold,
  'inside-recording': _tabs,
  'speakers': _speakers,
  'voice-profiles': _voices,
  'name-speakers': _names,
  'chat': _chat,
  'ask-across': _ask,
  'long-transcripts': _jump,
  'models-costs': _price,
  'prompts': _prompts,
  'away': _away,
};

/// The names a tip's `icon` and `trick` may use.
final Map<String, HoloIcons> helpIcons = HoloIcons.values.asNameMap();
final Map<String, HelpTrick> helpTricks = HelpTrick.values.asNameMap();

/// `{{name}}` in a tip's text is replaced by its value.
Map<String, String> get helpPlaceholders => {'aiReportEmail': aiReportEmail};

final _placeholder = RegExp(r'\{\{(\w+)\}\}');

/// [text] with each known `{{name}}` replaced; unknown ones stay as written.
String fillHelpPlaceholders(String text) {
  final values = helpPlaceholders;
  return text.replaceAllMapped(_placeholder, (m) => values[m[1]] ?? m[0]!);
}

const helpAsset = 'assets/text/help_en.json';

/// Turns help JSON into pages. [problem] hears each entry that had to fall
/// back: an unknown page id, icon, trick, picture or placeholder, or an empty title
/// or text.
List<HelpPage> parseHelpPages(String json, {void Function(String problem)? problem}) {
  final report = problem ?? (_) {};
  final root = jsonDecode(json) as Map<String, dynamic>;
  return [
    for (final p in (root['pages'] as List).cast<Map<String, dynamic>>())
      _page(p, report),
  ];
}

HelpPage _page(Map<String, dynamic> p, void Function(String) report) {
  final id = p['id'] as String? ?? '';
  final title = p['title'] as String? ?? '';
  final demo = helpDemos[id];
  if (demo == null) report('page "$id": no demo has this id');
  if (title.trim().isEmpty) report('page "$id": empty title');
  final tips = (p['tips'] as List? ?? const []).cast<Map<String, dynamic>>();
  if (tips.isEmpty) report('page "$id": no tips');
  return HelpPage(id: id, title: title, demo: demo ?? _noDemo, tips: [for (final t in tips) _tip(t, '$id › ${t['title']}', report)]);
}

HelpTip _tip(Map<String, dynamic> t, String where, void Function(String) report) {
  final title = t['title'] as String? ?? '';
  final raw = t['text'] as String? ?? '';
  if (title.trim().isEmpty) report('$where: empty title');
  if (raw.trim().isEmpty) report('$where: empty text');
  for (final m in _placeholder.allMatches(raw)) {
    if (!helpPlaceholders.containsKey(m[1])) report('$where: unknown placeholder ${m[0]}');
  }
  final iconName = t['icon'] as String?;
  final icon = iconName == null ? null : helpIcons[iconName];
  if (iconName != null && icon == null) report('$where: unknown icon "$iconName"');
  final trickName = t['trick'] as String?;
  final trick = trickName == null ? null : helpTricks[trickName];
  if (trickName != null && trick == null) report('$where: unknown trick "$trickName"');
  final pictureName = t['picture'] as String?;
  final picture = pictureName == null ? null : helpPictures[pictureName];
  if (pictureName != null && picture == null) report('$where: unknown picture "$pictureName"');
  return HelpTip(icon, title, raw, trick: trick, picture: picture);
}

List<HelpPage> _pages = const [];

/// The Help pages, in order, as last read by [readHelpPages].
List<HelpPage> get helpPages => _pages;

/// Reads [json] into [helpPages]. A file that can't be read keeps the pages
/// as they were, so a broken edit can't stop holo from starting.
void readHelpPages(String json) {
  try {
    _pages = parseHelpPages(json, problem: (p) => debugPrint('Help: $p'));
  } catch (e) {
    debugPrint('Help: $helpAsset could not be read: $e');
  }
}

