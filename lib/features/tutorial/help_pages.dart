// What "How to use holo" teaches (D26): one page per step of the journey,
// each with a live mini demo on top and its tips below.
//
// RULE: when a new gesture or trick ships, add it to [HelpTrick],
// give it a tip on the right page (and its demo, if it's a gesture), or
// test/s6_help_demos_test.dart fails.

import 'package:flutter/widgets.dart';

import '../../core/widgets/holo_icon.dart';
import 'demos/background_demo.dart';
import 'demos/chat_demo.dart';
import 'demos/hold_row_demo.dart';
import 'demos/jump_demo.dart';
import 'demos/price_demo.dart';
import 'demos/pull_search_demo.dart';
import 'demos/record_demo.dart';
import 'demos/recording_tabs_demo.dart';
import 'demos/speakers_demo.dart';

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
  moreMenu,
  speakerPreview,
  renameMerge,
  matchSpeakers,
  chatCitations,
  newChat,
  holdModelPrice,
  jumpButton,
  costLink,
  backgroundWork,
}

/// One tip: icon (null = the AI mark), title, text, and the trick it teaches.
@immutable
class HelpTip {
  const HelpTip(this.icon, this.title, this.text, {this.trick});
  final HoloIcons? icon;
  final String title;
  final String text;
  final HelpTrick? trick;
}

/// Builds a page's demo; [active] is false while the page isn't on screen.
typedef HelpDemoBuilder = Widget Function(bool active);

@immutable
class HelpPage {
  const HelpPage({required this.title, required this.demo, required this.tips});
  final String title;
  final HelpDemoBuilder demo;
  final List<HelpTip> tips;
}

Widget _record(bool active) => RecordDemo(active: active);
Widget _search(bool active) => PullSearchDemo(active: active);
Widget _hold(bool active) => HoldRowDemo(active: active);
Widget _tabs(bool active) => RecordingTabsDemo(active: active);
Widget _speakers(bool active) => SpeakersDemo(active: active);
Widget _chat(bool active) => ChatDemo(active: active);
Widget _jump(bool active) => JumpDemo(active: active);
Widget _price(bool active) => PriceDemo(active: active);
Widget _away(bool active) => BackgroundDemo(active: active);

const List<HelpPage> helpPages = [
  HelpPage(
    title: 'Record',
    demo: _record,
    tips: [
      HelpTip(HoloIcons.mic, 'Tap Record', 'The recorder slides up and starts right away. It keeps going in the background and with the screen off.', trick: HelpTrick.record),
      HelpTip(HoloIcons.expand, 'Make it bigger', 'Drag the handle up, or tap the expand button, for a full-screen recorder.'),
      HelpTip(HoloIcons.collapse, 'Tuck it away', 'Drag the handle down past halfway, or press Back. It keeps recording, and a Recording bar on Home brings it back with Open. Press Back again and holo goes to the background, still recording.'),
      HelpTip(HoloIcons.pause, 'Pause, stop or discard', 'Stop & save keeps it in the folder you picked. Discard always asks first.'),
      HelpTip(HoloIcons.bell, 'From the notification', 'While you record, the notification shows the time and lets you pause or stop. Tap it to come back. If Android closes holo mid-recording, that recording shows up in your library as “(recovered)” so you know, but its audio usually can’t be played.'),
    ],
  ),
  HelpPage(
    title: 'Find a recording',
    demo: _search,
    tips: [
      HelpTip(HoloIcons.search, 'Pull to search', 'At the top of Home, pull the list down until it says Release to search, then let go. It finds titles and words inside transcripts.', trick: HelpTrick.pullToSearch),
      HelpTip(HoloIcons.sort, 'Sort and filter', 'Change the order next to ALL RECORDINGS, or use Tags to see only recordings with one tag.'),
      HelpTip(HoloIcons.plus, 'New folder', 'Tap + New folder at the end of the folder chips and type a name. The new folder opens right away. Changed your mind? Tap Undo.', trick: HelpTrick.newFolderChip),
    ],
  ),
  HelpPage(
    title: 'Hold or swipe',
    demo: _hold,
    tips: [
      HelpTip(HoloIcons.more, 'Hold for the menu', 'Hold a recording and its menu opens: Select, Rename, Move to folder, Tags, Share and Delete. Keep holding, slide onto one and let go. Or let go first, then tap one.', trick: HelpTrick.slideToPick),
      HelpTip(HoloIcons.rename, 'Swipe right to rename', 'Swipe a recording right all the way and its name opens, selected and ready to type. The audio file is renamed too. A short swipe leaves Rename showing; tap the recording to close it.', trick: HelpTrick.swipeRename),
      HelpTip(HoloIcons.trash, 'Swipe left to delete', 'Swipe a recording left all the way to delete it, then tap Undo if you didn’t mean to. Delete in the menu works the same way.', trick: HelpTrick.swipeDelete),
      HelpTip(HoloIcons.select, 'Select several', 'Pick Select from the menu, then tap more recordings to move, tag or delete them together. Or hold a selected one and drag them all onto a folder chip. Drop them on another recording instead and they all go into a new folder called “New folder”, that one too. Hold its chip to rename it, or tap Undo.'),
      HelpTip(HoloIcons.folder, 'Folders and tags', 'Hold a folder chip to rename or delete it. Default always stays as it is. holo can tag recordings once they’re transcribed; change tags with Tags in the menu. The AI prefers your tags from Settings › Tags, and uses only those if you turn off “Let AI suggest new tags”.'),
    ],
  ),
  HelpPage(
    title: 'Inside a recording',
    demo: _tabs,
    tips: [
      HelpTip(HoloIcons.captions, 'Summary, Transcript, Chat', 'Three tabs under the player. Tap one, or swipe sideways.', trick: HelpTrick.recordingTabs),
      HelpTip(HoloIcons.play, 'Tap a line', 'It plays from that moment, and the playing line stays lit as it goes.', trick: HelpTrick.tapLine),
      HelpTip(HoloIcons.rewind10, 'Player', 'Skip 10 seconds either way, tap the speed for 0.5× to 2×, or drag along the waveform. If the audio file is missing or can’t be read, holo says so.'),
      HelpTip(HoloIcons.edit, 'Edit and copy', 'Edit fixes text, splits or merges lines. Hold a line to pick lines and copy them with names.'),
      HelpTip(HoloIcons.more, 'More options', 'Tap ⋮ at the top to rename, move or tag the recording, rename speakers, regenerate the summary, transcribe again, see what it cost, clear the chat, or delete it.', trick: HelpTrick.moreMenu),
      HelpTip(HoloIcons.share, 'Share or export', 'Tap the share icon to copy the full transcript or the summary, export plain text, SubRip or WebVTT captions or a PDF with the summary, or send the audio file. Before a recording is transcribed, Share sends its audio.'),
    ],
  ),
  HelpPage(
    title: 'Speakers',
    demo: _speakers,
    tips: [
      HelpTip(HoloIcons.play, 'Hear who it is', 'Hold a speaker’s name to hear 5 seconds of their voice. Tap to stop early.', trick: HelpTrick.speakerPreview),
      HelpTip(HoloIcons.rename, 'Rename', 'Tap a name to rename that speaker everywhere. Give two speakers the same name and holo offers to merge them.', trick: HelpTrick.renameMerge),
      HelpTip(HoloIcons.users, 'Match speakers', 'Long recordings are sent in parts, and voices can get mixed up between them. Tap Check, then answer Looks right, Same person or Swap names, or pick who a new voice is.', trick: HelpTrick.matchSpeakers),
    ],
  ),
  HelpPage(
    title: 'Chat',
    demo: _chat,
    tips: [
      HelpTip(HoloIcons.chat, 'Ask anything', 'Ask about this recording. Tap a number in the answer to jump to the moment it came from.', trick: HelpTrick.chatCitations),
      HelpTip(HoloIcons.plus, 'New chat', 'Clears the conversation so you can start fresh. Changed your mind? Tap Undo.', trick: HelpTrick.newChat),
      HelpTip(HoloIcons.refresh, 'Not answered', 'If a question can’t be answered (no key, no connection), it stays in the chat marked Not answered. Tap Retry once you’ve fixed the problem.'),
      HelpTip(HoloIcons.alert, 'Report a reply', 'If an AI answer or summary is offensive or harmful, tap Report under it, pick a reason and add a note if you like. Your email app opens with a draft to hello@useholo.app; nothing is sent unless you send it.'),
    ],
  ),
  HelpPage(
    title: 'Long transcripts',
    demo: _jump,
    tips: [
      HelpTip(HoloIcons.arrowUp, 'Jump to the end', 'Scroll a long transcript or chat quickly and an arrow shows up. Tap it to jump to the top or bottom.', trick: HelpTrick.jumpButton),
      HelpTip(HoloIcons.search, 'Search inside', 'Search the Transcript tab for a word and step through the matches.'),
    ],
  ),
  HelpPage(
    title: 'Models and costs',
    demo: _price,
    tips: [
      HelpTip(HoloIcons.cpu, 'Hold a model', 'In any model list, hold a model to see its price. Let go to close it.', trick: HelpTrick.holdModelPrice),
      HelpTip(HoloIcons.chart, 'What it cost', 'The “spent” link next to the player shows what this recording has cost so far, job by job.', trick: HelpTrick.costLink),
      HelpTip(null, 'Summaries', 'Choose a model and see the estimated cost before it runs.'),
      HelpTip(HoloIcons.plus, 'Hold a placeholder', 'Under a prompt, hold a button like + {speakers} to see what it becomes, such as “Hannah, Marcus”. Let go to close it, or tap it to add it. For tagging, {transcript} is the summary, or the whole transcript if there’s no summary.'),
      HelpTip(HoloIcons.key, 'Your keys', 'One Google Gemini key covers transcripts, summaries and chat. You can also add OpenAI, Anthropic, OpenRouter, Bedrock or Meta keys. They stay encrypted on this phone. A model whose provider has no key yet says Needs a key; it won’t run until you add one. OpenAI’s transcription says Ends Feb 2027: OpenAI stops it then. Removed a key by mistake? Tap Undo.'),
      HelpTip(HoloIcons.shield, 'Sending data', 'Turn Send data to AI providers on or off in Settings › About & privacy. While it’s off, recording still works and nothing leaves this phone; Transcribe or Summarize asks you first.'),
      HelpTip(HoloIcons.sliders, 'Custom models', 'Add a Bedrock or OpenRouter model in Settings › Custom models to use for summaries, chat and tags. Enter its prices so holo can track costs. Bedrock prices are at aws.amazon.com/bedrock/pricing; OpenRouter prices fill in for you.'),
    ],
  ),
  HelpPage(
    title: 'While you’re away',
    demo: _away,
    tips: [
      HelpTip(HoloIcons.bell, 'Leave it running', 'Transcripts and summaries keep going when you switch apps or lock the phone. The notification shows how far along they are.', trick: HelpTrick.backgroundWork),
      HelpTip(HoloIcons.check, 'When it’s done', 'A Transcript ready notification comes in if notifications are on. Tap it to open the recording. If an automatic summary or tags were skipped because a key is missing, it says so. Notifications off? Tap Allow; on Android 12 and older it opens holo’s notification settings.'),
      HelpTip(HoloIcons.gear, 'Defaults', 'In Settings, pick default models and what happens on its own after you record.'),
      HelpTip(HoloIcons.storage, 'Backup', 'Export everything to one file. API keys are never exported. Restore waits until recording and transcribing are done. On older Android, long-press the backup file, then tap Open. If holo can’t read a recording’s audio, the backup leaves that audio out and says how many.'),
      HelpTip(HoloIcons.folder, 'Recordings folder', 'In Settings › Storage & backup, pick a folder on your phone for new recordings, such as one in Download. On Android 10 and older, holo asks for storage access first. If Android won’t let holo save in it, holo tells you and keeps them in its own storage. If Storage permission is the reason, the note there lets you allow it.'),
    ],
  ),
];
