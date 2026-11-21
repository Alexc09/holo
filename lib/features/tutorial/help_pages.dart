// What "How to use holo" teaches (D26): one page per step of the journey,
// each with a live mini demo on top and its tips below.
//
// RULE: when a new gesture or trick ships, add it to [HelpTrick],
// give it a tip on the right page (and its demo, if it's a gesture), or
// test/s6_help_demos_test.dart fails.

import 'package:flutter/widgets.dart';

import '../../core/services/ai_report.dart' show aiReportEmail;
import '../../core/widgets/holo_icon.dart';
import 'demos/ask_demo.dart';
import 'demos/background_demo.dart';
import 'demos/chat_demo.dart';
import 'demos/hold_row_demo.dart';
import 'demos/jump_demo.dart';
import 'demos/name_speakers_demo.dart';
import 'demos/price_demo.dart';
import 'demos/prompt_demo.dart';
import 'demos/pull_search_demo.dart';
import 'demos/record_demo.dart';
import 'demos/recording_tabs_demo.dart';
import 'demos/speakers_demo.dart';
import 'demos/voice_profiles_demo.dart';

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
Widget _voices(bool active) => VoiceProfilesDemo(active: active);
Widget _names(bool active) => NameSpeakersDemo(active: active);
Widget _chat(bool active) => ChatDemo(active: active);
Widget _ask(bool active) => AskDemo(active: active);
Widget _jump(bool active) => JumpDemo(active: active);
Widget _price(bool active) => PriceDemo(active: active);
Widget _prompts(bool active) => PromptDemo(active: active);
Widget _away(bool active) => BackgroundDemo(active: active);

const List<HelpPage> helpPages = [
  HelpPage(
    title: 'Record',
    demo: _record,
    tips: [
      HelpTip(HoloIcons.mic, 'Start recording', 'Tap Record and the recorder starts right away. It keeps going in the background and with the screen off.', trick: HelpTrick.record),
      HelpTip(HoloIcons.expand, 'Make it bigger', 'Drag the recorder’s handle up, or tap the expand button, to fill the screen.'),
      HelpTip(HoloIcons.collapse, 'Hide the recorder', 'Drag the handle down or press Back. It keeps recording, and the bar above Record brings it back. Press Back again and holo leaves, still recording.'),
      HelpTip(HoloIcons.pause, 'Pause, stop or discard', 'Stop & save puts the recording in the folder you picked. Discard always asks first.'),
      HelpTip(HoloIcons.bell, 'From the notification', 'While you record, the notification shows the time and lets you pause or stop. Tap it to come back.'),
      HelpTip(HoloIcons.history, 'If holo gets closed', 'If Android closes holo mid-recording, the recording still shows up, marked “(recovered)”. Its audio usually can’t be played.'),
    ],
  ),
  HelpPage(
    title: 'Find a recording',
    demo: _search,
    tips: [
      HelpTip(HoloIcons.search, 'Pull down to search', 'On Home, pull the list down until it says Release to search, then let go. It finds titles and words inside transcripts.', trick: HelpTrick.pullToSearch),
      HelpTip(HoloIcons.sort, 'Sort and filter', 'Change the order next to ALL RECORDINGS, or tap Tags to see only recordings with one tag.'),
      HelpTip(HoloIcons.plus, 'Make a folder', 'Tap + New folder at the end of the folder chips and type a name. It opens right away. Changed your mind? Tap Undo.', trick: HelpTrick.newFolderChip),
      HelpTip(null, 'The line under each title', 'The short line under each recording’s title is its gist: what it’s about in a few words. Regenerate on the Summary tab rewrites it.'),
    ],
  ),
  HelpPage(
    title: 'Hold or swipe',
    demo: _hold,
    tips: [
      HelpTip(HoloIcons.more, 'Hold for the menu', 'Hold a recording to open its menu: Select, Rename, Move to folder, Tags, Share and Delete. Slide onto one and let go, or let go first and tap.', trick: HelpTrick.slideToPick),
      HelpTip(HoloIcons.rename, 'Swipe right to rename', 'Swipe a recording all the way right to rename it, and its audio file too. A short swipe leaves Rename showing. Tap the recording to close it.', trick: HelpTrick.swipeRename),
      HelpTip(HoloIcons.trash, 'Swipe left to delete', 'Swipe a recording all the way left to delete it. Tap Undo if you didn’t mean to. Delete in the menu works the same way.', trick: HelpTrick.swipeDelete),
      HelpTip(HoloIcons.select, 'Select several', 'Pick Select in the menu, then tap more recordings to move, tag or delete them together.'),
      HelpTip(HoloIcons.folderMove, 'Drag them into a folder', 'Hold a selected recording and drag them all onto a folder chip. Drop them on another recording and they all go into a new folder with it. Undo takes it back.'),
      HelpTip(HoloIcons.folder, 'Folders', 'Hold a folder chip to rename or delete it. The Default folder always stays.'),
      HelpTip(HoloIcons.tag, 'Tags', 'After transcribing, holo can add tags. Change them with Tags in the menu. It prefers your tags in Settings › Tags, and uses only those with Let AI suggest new tags off.'),
    ],
  ),
  HelpPage(
    title: 'Inside a recording',
    demo: _tabs,
    tips: [
      HelpTip(HoloIcons.captions, 'The three tabs', 'Summary, Transcript and Chat sit under the player. Tap one, or swipe sideways.', trick: HelpTrick.recordingTabs),
      HelpTip(HoloIcons.play, 'Play from a line', 'Tap a line to play from that moment. The playing line stays lit as it goes.', trick: HelpTrick.tapLine),
      HelpTip(HoloIcons.rewind10, 'The player', 'Skip 10 seconds either way, or drag along the waveform. Tap the speed for 0.5× to 2×, or hold it for a slider from 0.1× to 3× and slide to any speed. If the audio is missing or can’t be read, holo says so.', trick: HelpTrick.speedSlider),
      HelpTip(HoloIcons.edit, 'Edit and copy', 'Tap Edit to fix text, split or merge lines. Hold a line to pick lines and copy them with speaker names.'),
      HelpTip(HoloIcons.more, 'More options', 'Tap ⋮ at the top to rename, move or tag the recording, rename speakers, redo the summary or transcript, see details and cost, clear the chat, or delete it.', trick: HelpTrick.moreMenu),
      HelpTip(HoloIcons.share, 'Share or export', 'Tap the share icon to copy the transcript or summary, or export text, SubRip or WebVTT captions, a PDF or the audio. Before transcribing, it shares the audio.'),
    ],
  ),
  HelpPage(
    title: 'Speakers',
    demo: _speakers,
    tips: [
      HelpTip(HoloIcons.play, 'Hear who it is', 'Hold a speaker’s name to hear 5 seconds of their voice. Tap to stop early.', trick: HelpTrick.speakerPreview),
      HelpTip(HoloIcons.rename, 'Rename a speaker', 'Tap a name to rename that speaker everywhere. Give two speakers the same name and holo offers to merge them.', trick: HelpTrick.renameMerge),
      HelpTip(HoloIcons.users, 'Fix mixed-up voices', 'If a long recording says Speakers in later parts may not match, tap Check. Answer Looks right, Same person or Swap names, or pick who a new voice is.', trick: HelpTrick.matchSpeakers),
    ],
  ),
  HelpPage(
    title: 'Voice profiles',
    demo: _voices,
    tips: [
      HelpTip(HoloIcons.users, 'What a voice profile is', 'A name plus up to 30 seconds of that person’s voice, kept in Settings › Voice profiles. When you transcribe, holo uses it to put their name on their lines.'),
      HelpTip(HoloIcons.voiceMark, 'Save a voice from a transcript', 'Tap a speaker’s name and pick Save voice to a profile, or hold lines by one speaker and tap Save as voice clip. That speaker then gets the person’s name. Undo takes back both.', trick: HelpTrick.saveVoice),
      HelpTip(HoloIcons.plus, 'Three ways to add a clip', 'Tap Add a person, or Add a clip on a person’s page, then From a recording, Record now or Import a file, and keep just the clearest part. Clips under 2 seconds can’t be saved.'),
      HelpTip(HoloIcons.waveform, 'Several short clips', 'A profile can hold several clips. A few short ones from different recordings work better than one long one. If a new clip won’t fit in the 30 seconds, holo asks which to remove.'),
      HelpTip(HoloIcons.download, 'Move them to another phone', 'In Settings › Voice profiles, Export puts the people you pick in one file, and Import adds them on another phone. A full backup has every voice profile, and restoring it replaces them all.'),
    ],
  ),
  HelpPage(
    title: 'Name speakers',
    demo: _names,
    tips: [
      HelpTip(HoloIcons.captions, 'Pick who’s in it', 'Before you transcribe, tick who’s in the recording, or tap Nobody I’ve saved. Speakers who match get their name, and the rest stay Speaker A, B and so on.', trick: HelpTrick.whoIsIn),
      HelpTip(HoloIcons.mic, 'With Auto-transcribe on', 'When you stop recording, holo asks Who was speaking? Pick people, Skip or Don’t ask again. The Ask who was speaking switch in Settings › Models & defaults brings it back. It never asks without voice profiles.'),
      HelpTip(null, 'How it knows who’s who', 'Gemini 3.5 Transcribe splits speakers but can’t tell who’s who, so Gemini 3.8 Flash hears the clips and names them (97–100% right in tests). Meta and Deepgram hear the clips before each part; OpenAI gets one clip per person.'),
      HelpTip(HoloIcons.chart, 'Extra cost', 'Naming people costs more: with Gemini, Flash’s extra request can more than double it. Who’s in this recording? shows about how much more, and Why? explains Flash. OpenAI takes at most 4 people.'),
      HelpTip(HoloIcons.rename, 'When holo isn’t sure', 'If holo isn’t sure, the speaker stays unnamed and a line under the names says who it sounded like: tap Rename it. Wrong name? Rename or merge speakers, or Transcribe again to pick other people.'),
    ],
  ),
  HelpPage(
    title: 'Chat',
    demo: _chat,
    tips: [
      HelpTip(HoloIcons.chat, 'Ask about a recording', 'Ask anything about this recording. Tap a number in the answer to jump to the moment it came from.', trick: HelpTrick.chatCitations),
      HelpTip(HoloIcons.plus, 'Start a new chat', 'New chat clears the conversation so you can start fresh. Changed your mind? Tap Undo.', trick: HelpTrick.newChat),
      HelpTip(HoloIcons.clock, 'Save on follow-up questions', 'With a Claude model, tap the model name above the message box. Save on follow-up questions (on by default) makes questions within 5 minutes cost much less, here and in Ask across recordings.'),
      HelpTip(HoloIcons.waveform, 'Transcribe again', 'Your chat stays. A line marks the answers that used the old transcript; new questions don’t see them and use only the new transcript.'),
      HelpTip(HoloIcons.refresh, 'If a question fails', 'With no key or no connection, the question stays marked Not answered. Tap Retry once it’s fixed.'),
      HelpTip(HoloIcons.alert, 'Report a bad answer', 'Offensive or harmful AI answer or summary? Tap Report under it and pick a reason. Your email app opens a draft to $aiReportEmail for you to send.'),
    ],
  ),
  HelpPage(
    title: 'Ask across recordings',
    demo: _ask,
    tips: [
      HelpTip(HoloIcons.library, 'Ask all your recordings', 'Type a question in search and tap Ask holo: “…”. It asks right away. Tap a source to open the recording at that line. Just “…” asks only the best match.', trick: HelpTrick.askAcross),
      HelpTip(HoloIcons.tag, 'Search filters carry over', 'Ask holo asks only the Folder, Speaker or Tag you set in search. Tap All to ask everything instead. Before you type, Ask holo opens a clean page.'),
      HelpTip(HoloIcons.sliders, 'Pick where it looks', 'Pick All, Folder, Tag or the last 7 or 30 days. A folder and a tag work together. The line below says how many it searches. None? Tap ✕ to remove a filter.'),
      HelpTip(HoloIcons.info, 'What it read', 'The line at the top, like Read 4 of 12 recordings, shows how many holo read. Tap it to see which ones. Follow-ups use the same recordings.'),
      HelpTip(HoloIcons.plus, 'New question or follow-up', 'New question starts fresh and searches again, so new recordings count too. To stay with the same recordings, ask a follow-up instead.'),
      HelpTip(HoloIcons.history, 'Past questions', 'Past questions, or Your questions across recordings in search, lists what you asked before. Tap one to follow it up. Hold one to select several and delete them.'),
    ],
  ),
  HelpPage(
    title: 'Long transcripts',
    demo: _jump,
    tips: [
      HelpTip(HoloIcons.arrowUp, 'Jump to the top or end', 'Scroll a long transcript or chat fast and an arrow shows up. Tap it to jump to the top or bottom.', trick: HelpTrick.jumpButton),
      HelpTip(HoloIcons.search, 'Search a transcript', 'Search the Transcript tab for a word, then step through the matches.'),
    ],
  ),
  HelpPage(
    title: 'Models and costs',
    demo: _price,
    tips: [
      HelpTip(HoloIcons.cpu, 'See a model’s price', 'In any model list, hold a model to see its price. Let go to close it.', trick: HelpTrick.holdModelPrice),
      HelpTip(HoloIcons.chart, 'What a recording cost', 'The “spent” link next to the player shows what this recording has cost so far, job by job.', trick: HelpTrick.costLink),
      HelpTip(null, 'Summary cost', 'Before a summary runs, you pick the model and see an estimate of the cost.'),
      HelpTip(HoloIcons.key, 'Your keys', 'One Google Gemini key covers transcripts, summaries and chat. OpenAI, Anthropic, OpenRouter, Bedrock, Meta and Deepgram keys work too. Keys stay encrypted on this phone.'),
      HelpTip(HoloIcons.info, 'Model labels', 'A model marked Needs a key is greyed out until you add that provider’s key. Tap Add key next to it. Ends Feb 2027 means OpenAI stops that model then. Removed a key by mistake? Tap Undo.'),
      HelpTip(HoloIcons.globe, 'Languages', 'No language to set: transcription finds it. Gemini (the default) knows 85+ languages, Meta 25, Deepgram about 55 and OpenAI about 57. Deepgram also follows a switch of language mid-recording. Chat answers in the language you ask in.'),
      HelpTip(HoloIcons.file, 'Summaries in one language', 'Settings › Models & defaults › Summary language sets the language of new summaries and gists. To redo an older summary, tap Regenerate on its Summary tab.'),
      HelpTip(HoloIcons.shield, 'Sending data', 'Turn Send data to AI providers on or off in Settings › About & privacy. While it’s off, nothing leaves this phone, and Transcribe or Summarize asks first.'),
      HelpTip(HoloIcons.sliders, 'Custom models', 'Add a Bedrock or OpenRouter model in Settings › Custom models for summaries, chat and tags. Enter its prices so holo can track costs. OpenRouter fills them in.'),
      HelpTip(HoloIcons.globe, 'Other AI services', 'To use Groq, Together, Fireworks, Mistral, DeepSeek or your own server, add a custom model and pick OpenAI-compatible. Enter its Base URL (https:// only), API key and Model ID, then tap Test connection.'),
      HelpTip(HoloIcons.chart, 'Cost unknown', 'Leave an OpenAI-compatible model’s prices blank and its costs show as Cost unknown, not \$0.'),
    ],
  ),
  HelpPage(
    title: 'Prompts',
    demo: _prompts,
    tips: [
      HelpTip(HoloIcons.plus, 'Hold a placeholder', 'Under a prompt, hold a button like + {speakers} to see what it becomes, such as “Hannah, Marcus”. Tap it to add it to the prompt.', trick: HelpTrick.holdPlaceholder),
      HelpTip(HoloIcons.prompt, 'What the prompts do', 'Settings › Prompts has a Summary prompt for what summaries cover and a Tagging prompt for how tags get picked. For tags, {transcript} is the summary if there is one.'),
      HelpTip(HoloIcons.check, 'Saved as you type', 'Changes save on their own, and Saved appears a moment after you stop typing. Tap Expand to edit a long prompt full screen.'),
      HelpTip(HoloIcons.history, 'Back to the default', 'Tap Reset under a prompt to go back to the default. holo shows what will change first, and Undo brings your version back.'),
    ],
  ),
  HelpPage(
    title: 'While you’re away',
    demo: _away,
    tips: [
      HelpTip(HoloIcons.bell, 'Work keeps going', 'Transcripts and summaries keep going when you switch apps or lock the phone. The notification shows how far along they are.', trick: HelpTrick.backgroundWork),
      HelpTip(HoloIcons.check, 'When it’s done', 'A Transcript ready notification lets you know. Tap it to open the recording. If a summary or tags were skipped for a missing key, it says so.'),
      HelpTip(HoloIcons.bell, 'Turn on notifications', 'Notifications off? Tap Allow when holo offers it. On Android 12 and older, that opens holo’s notification settings.'),
      HelpTip(HoloIcons.gear, 'Defaults', 'In Settings › Models & defaults, pick default models and what runs on its own after you record.'),
      HelpTip(HoloIcons.storage, 'Backup', 'In Settings › Storage & backup, export everything to one file. API keys are never included. If some audio can’t be read, holo leaves it out and says how many.'),
      HelpTip(HoloIcons.download, 'Restore', 'Restore waits until recording and transcribing are done. On older Android, long-press the backup file, then tap Open.'),
      HelpTip(HoloIcons.folder, 'Recordings folder', 'In Settings › Storage & backup, pick a folder for new recordings, like one in Download. If holo can’t save there, it says why and keeps them in its own storage.'),
      HelpTip(HoloIcons.mic, 'Recording quality', 'Settings › Storage & backup › Recording quality: Standard saves mono audio, about 28 MB per hour. High saves stereo at twice the size. Only new recordings change.'),
    ],
  ),
];
