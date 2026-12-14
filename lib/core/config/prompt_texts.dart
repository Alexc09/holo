// The AI prompts, one Markdown file per prompt in assets/config/prompts/
// (how to edit: assets/config/prompts/README.md).
// Code holds only which prompts exist, the {{tokens}} each one takes, and a
// short fallback used when its file is missing or broken.

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import 'config_file.dart';

/// Where the prompt files live, in the bundle and on disk.
const promptsFolder = 'assets/config/prompts/';

/// The text read from each prompt file, by [PromptText.name]. Read once at
/// startup, read-only afterwards (§11, "Few globals").
final _loaded = <String, String>{};

/// `{{name}}`, as [PromptText.fill] replaces it.
final _token = RegExp(r'\{\{(\w+)\}\}');

/// Anything between `{{` and `}}`, so a misspelt token is caught too.
final _anyToken = RegExp(r'\{\{([^{}]*)\}\}');

/// One AI prompt: its file, the `{{tokens}}` it takes, and a [fallback].
class PromptText {
  const PromptText(this.name, {this.tokens = const [], required this.fallback});

  /// The file under [promptsFolder] without `.md`, such as `summary/default`.
  final String name;

  /// Every token the file must hold, each at least once, and no others.
  final List<String> tokens;

  /// Sent when the file is missing, empty or broken, so a request never goes
  /// out empty. Short on purpose: the real wording is the file's.
  final String fallback;

  String get asset => '$promptsFolder$name.md';

  /// The file's text, or [fallback] until a good file has been read.
  String get text => _loaded[name] ?? fallback;

  /// [text] with each `{{token}}` replaced by its value in [values], in one
  /// pass, so a value that itself holds `{{…}}` (a transcript) is sent as it
  /// is. [values] must name exactly [tokens]: anything else is a bug in the
  /// caller.
  String fill(Map<String, String> values) {
    final given = values.keys.toSet();
    if (given.length != tokens.length || !given.containsAll(tokens)) {
      throw ArgumentError('Prompt $name takes ${tokens.join(', ')}; got ${given.join(', ')}');
    }
    return text.replaceAllMapped(_token, (m) => values[m.group(1)] ?? m.group(0)!);
  }
}

/// What is wrong with [fileText] as the file of [prompt] (after
/// [promptFileText]); empty when it is good.
List<String> promptProblems(PromptText prompt, String text) {
  if (text.trim().isEmpty) return ['is empty'];
  final found = {for (final m in _anyToken.allMatches(text)) m.group(1)!};
  return [
    for (final t in prompt.tokens)
      if (!found.contains(t)) 'is missing {{$t}}',
    for (final t in found)
      if (!prompt.tokens.contains(t)) 'has an unknown token {{$t}}',
  ];
}

/// A file's text as a prompt: Windows line ends made plain, and the one line
/// break editors add at the end dropped.
String promptFileText(String raw) {
  final text = raw.replaceAll('\r\n', '\n');
  return text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
}

/// Reads [raw] as the file of [prompt]. A file with a problem is logged and
/// leaves the previous text (the fallback on a first read) in place.
void readPrompt(PromptText prompt, String raw) {
  final text = promptFileText(raw);
  final problems = promptProblems(prompt, text);
  if (problems.isEmpty) {
    _loaded[prompt.name] = text;
    return;
  }
  debugPrint('Prompts: ${prompt.asset} ${problems.join('; ')}; keeping the previous text');
}

/// Forgets every file read, so each prompt is back on its fallback.
@visibleForTesting
void forgetPromptFilesForTest() => _loaded.clear();

/// Every prompt holo sends, by where it is used.
abstract final class Prompts {
  // Settings › Prompts. The defaults double as markers: a saved prompt equal
  // to one is "not the user's own" (SettingsState). The v1 texts are old
  // defaults that saved settings are upgraded from; they never change.
  static const summaryDefault = PromptText('summary/default',
      tokens: ['speakers', 'transcript'],
      fallback: 'Summarize this recorded conversation.\n\nSpeakers: {{speakers}}\n\nTranscript:\n{{transcript}}');
  static const summaryDefaultV1 = PromptText('summary/default_v1',
      tokens: ['transcript'], fallback: 'holo v1 summary prompt (file missing).\n\n{{transcript}}');
  static const tagsDefault = PromptText('tags/default',
      tokens: ['allowed_tags', 'transcript'],
      fallback: 'Pick 0-5 tags from [{{allowed_tags}}] for this text. Reply with a JSON array.\n\n{{transcript}}');
  static const tagsDefaultSuggest = PromptText('tags/default_suggest',
      tokens: ['allowed_tags', 'transcript'],
      fallback: 'Pick 0-5 tags for this text, preferring [{{allowed_tags}}]. Reply with a JSON array of lowercase '
          'strings.\n\n{{transcript}}');
  static const tagsDefaultV1 = PromptText('tags/default_v1',
      tokens: ['allowed_tags', 'transcript'],
      fallback: 'holo v1 tag prompt (file missing): [{{allowed_tags}}]\n\n{{transcript}}');
  static const tagsDefaultSuggestV1 = PromptText('tags/default_suggest_v1',
      tokens: ['allowed_tags', 'transcript'],
      fallback: 'holo v1 tag prompt with suggestions (file missing): [{{allowed_tags}}]\n\n{{transcript}}');

  // Summaries.
  static const summaryPresetBrief =
      PromptText('summary/preset_brief', fallback: 'A short summary, then the action items with their owners.');
  static const summaryPresetDetailed =
      PromptText('summary/preset_detailed', fallback: 'A detailed summary with the decisions and action items.');
  static const summaryPresetMinutes =
      PromptText('summary/preset_minutes', fallback: 'Meeting minutes with the decisions and action items.');
  static const summaryOutputFormat = PromptText('summary/output_format',
      tokens: ['gist_style'],
      fallback: 'Reply with one JSON object and nothing else: {"overview": "...", "points": [], "decisions": [], '
          '"actions": [{"owner": null, "text": "..."}], "gist": "..."}. The "gist" is {{gist_style}}.');
  static const summarySameLanguage =
      PromptText('summary/same_language', fallback: 'Write every value in the language of the transcript.');
  static const summaryPickedLanguage =
      PromptText('summary/picked_language', tokens: ['language'], fallback: 'Write every value in {{language}}.');
  static const summaryLanguageRepair = PromptText('summary/language_repair',
      tokens: ['language', 'extra_lines', 'items'],
      fallback: 'Rewrite these lines in {{language}}.\n{{extra_lines}}Reply with the same JSON object shape.\n{{items}}');
  static const summaryLanguageRepairOverview = PromptText('summary/language_repair_overview',
      tokens: ['overview'], fallback: 'Use the language of this overview: {{overview}}');
  static const summaryLanguageRepairGist =
      PromptText('summary/language_repair_gist', tokens: ['gist_style'], fallback: 'The "gist" is {{gist_style}}.');

  // Tags (a user prompt that has none of these is sent as written).
  static const tagsPickFromList = PromptText('tags/pick_from_list',
      tokens: ['source', 'allowed_tags'],
      fallback: 'Pick 0-5 tags for the {{source}} above from [{{allowed_tags}}]. Reply with a JSON array.');
  static const tagsPreferList = PromptText('tags/prefer_list',
      tokens: ['source', 'allowed_tags'],
      fallback: 'Pick 0-5 tags for the {{source}} above, preferring [{{allowed_tags}}]. Reply with a JSON array of '
          'lowercase strings.');
  static const tagsNoList = PromptText('tags/no_list',
      tokens: ['source'], fallback: 'Pick 0-5 short tags for the {{source}} above. Reply with a JSON array of lowercase strings.');
  static const tagsGist = PromptText('tags/gist',
      tokens: ['gist_style', 'mixed_language', 'reply'],
      fallback: 'Also write a gist: {{gist_style}}. Use the language of the text above; {{mixed_language}} {{reply}}');
  static const tagsGistInLanguage = PromptText('tags/gist_in_language',
      tokens: ['gist_style', 'language', 'reply'],
      fallback: 'Also write a gist: {{gist_style}}. Write it in {{language}}. {{reply}}');
  // New tags (not from the user's list) follow Settings › Language for AI
  // notes, or the text's own language; list tags stay as written.
  static const tagsNewInLanguage = PromptText('tags/new_tags_in_language',
      tokens: ['language'], fallback: 'Write each tag you make up yourself in {{language}}.');
  static const tagsNewSameLanguage = PromptText('tags/new_tags_same_language',
      fallback: 'Write each tag you make up yourself in the same language as the text above.');
  static const tagsListAsWritten = PromptText('tags/list_tags_as_written',
      fallback: 'Copy tags from the list exactly as written, never translated.');
  static const tagsLanguageRepair = PromptText('tags/language_repair',
      tokens: ['language', 'extra_lines', 'items'],
      fallback: 'Rewrite these tags and this gist in {{language}}.\n{{extra_lines}}Reply with the same JSON object shape.\n{{items}}');
  static const tagsGistReply = PromptText('tags/gist_reply',
      fallback: 'Reply with only a JSON object: {"tags": [the tags], "gist": "the sentence"}');

  // Gists and "Ask across recordings".
  static const gistStyle = PromptText('library/gist_style',
      tokens: ['max_chars'], fallback: 'one plain sentence of at most {{max_chars}} characters');
  static const gistMixedLanguage =
      PromptText('library/mixed_language', fallback: 'if it mixes languages, use the main one.');
  static const libraryGist = PromptText('library/gist',
      tokens: ['transcript', 'gist_style', 'mixed_language'],
      fallback: 'Transcript:\n{{transcript}}\n\nWrite a gist of this recording: {{gist_style}}. Use the language of '
          'the transcript; {{mixed_language}} Reply with only that sentence.');
  static const libraryGistInLanguage = PromptText('library/gist_in_language',
      tokens: ['transcript', 'gist_style', 'language'],
      fallback: 'Transcript:\n{{transcript}}\n\nWrite a gist of this recording: {{gist_style}}. Write it in '
          '{{language}}. Reply with only that sentence.');
  static const libraryPick = PromptText('library/pick',
      tokens: ['today', 'question', 'max_picks', 'index'],
      fallback: 'Today is {{today}}. Question: "{{question}}"\nPick at most {{max_picks}} recordings from the index '
          'that best answer it. Reply with only {"recordings": [numbers]}.\n\nIndex:\n{{index}}');
  static const libraryAnswer = PromptText('library/answer',
      tokens: ['today'],
      fallback: 'Answer only from the transcripts below; if the answer is not there, say so. Today is {{today}}.\n'
          'Cite the lines you use as [#12].');
  static const libraryPickedNote = PromptText('library/picked_note',
      tokens: ['looked_in', 'scope_count', 'scope'],
      fallback: 'You were given {{looked_in}} of the {{scope_count}} recordings in "{{scope}}".');
  static const libraryPickedNoteFollowUp = PromptText('library/picked_note_follow_up',
      tokens: ['looked_in', 'scope_count', 'scope'],
      fallback: 'You were given {{looked_in}} of the {{scope_count}} recordings in "{{scope}}".');

  // Chat about one recording, and the model checks.
  static const chatRecording = PromptText('chat/recording',
      fallback: 'Answer questions about this recorded conversation only from the transcript below; if the answer is '
          'not there, say so.');
  static const chatCitations =
      PromptText('chat/citations', fallback: 'Cite the transcript lines you use as [#12], at most three.');
  static const chatNeutral =
      PromptText('chat/neutral', fallback: 'You are a helpful assistant. Follow the instructions exactly.');
  static const chatStoppedAnswer =
      PromptText('chat/stopped_answer', fallback: '(The user stopped this answer before it began.)');
  static const checkModel = PromptText('chat/check_model', fallback: 'Reply with OK');

  // Language lines.
  static const transcriptLanguageHint = PromptText('language/transcript_hint',
      tokens: ['language', 'what'], fallback: 'The transcript is in {{language}}; write {{what}} in it.');
  static const answerLanguage =
      PromptText('language/answer', fallback: 'Answer in the language of the user’s question.');
  static const answerLanguageNamed = PromptText('language/answer_named',
      tokens: ['language'], fallback: 'The question is in {{language}}; answer in {{language}}.');
  static const answerLanguageSame = PromptText('language/answer_same',
      tokens: ['language'], fallback: 'The question is in {{language}}; answer in that language.');

  // Speakers.
  static const unnamedSpeakerOne = PromptText('speakers/unnamed_one',
      tokens: ['who'], fallback: '{{who}} has not been named; write it exactly as shown.');
  static const unnamedSpeakerMany = PromptText('speakers/unnamed_many',
      tokens: ['who'], fallback: '{{who}} have not been named; write each exactly as shown.');
  static const speakerLinking = PromptText('speakers/linking',
      tokens: ['known_voices', 'part1_speakers', 'part1_count', 'part1_turns', 'part2_speakers', 'part2_count', 'part2_turns'],
      fallback: 'A recording was transcribed in two parts, each with its own speaker letters. Decide which speaker in '
          'part 2 is which in part 1, using only names, handoffs and answers.\n\n{{known_voices}}'
          'PART 1 (speakers: {{part1_speakers}}) — last {{part1_count}} turns:\n{{part1_turns}}\n\n'
          'PART 2 (speakers: {{part2_speakers}}) — first {{part2_count}} turns:\n{{part2_turns}}\n\n'
          'Reply with one JSON object only: {"mapping": {"<part-2 label>": "<part-1 label>"}, "new": [], "cues": '
          '[{"type": "named", "part2": "", "part1": "", "quote": ""}], "confidence": 0.5, "evidence": ""}');
  static const speakerLinkingKnown = PromptText('speakers/linking_known',
      tokens: ['names'], fallback: 'Speakers shown by name ({{names}}) are the same in both parts: never map them.');
  static const voiceNamesIntro = PromptText('speakers/voice_names_intro', fallback: 'Voice samples of known people.');
  static const voiceNamesSample =
      PromptText('speakers/voice_names_sample', tokens: ['number', 'person'], fallback: 'Voice sample {{number}} of {{person}}:');
  static const voiceNamesRecording = PromptText('speakers/voice_names_recording', fallback: 'The recording to transcribe:');
  static const voiceNamesInstructions = PromptText('speakers/voice_names_instructions',
      tokens: ['labels'],
      fallback: 'Transcribe the recording in speaker turns. Label each turn with the matching person ({{labels}}), '
          'else "Unknown 1", "Unknown 2" and so on. start and end are seconds from the start of the recording.');

  // Phone summaries, written on the phone (features/local_ai/services/
  // rough_notes.dart). [phoneRoughNotesPart] is the Settings › Prompts
  // default the user may edit; the frame around it, the overview call and the
  // system line are fixed. The overview reply's "Overview:" and "Gist:"
  // labels are parsed by code.
  static const phoneRoughNotesPart = PromptText('phone/rough_notes_part',
      tokens: ['max_points'],
      fallback: 'List the key points of this part only, at most {{max_points}}, as short bullets, one per line, each '
          'starting with "- ". Reply with the bullets only.');
  static const phoneRoughNotesPartFrame = PromptText('phone/rough_notes_part_frame',
      tokens: ['part', 'parts', 'span', 'lines', 'instruction'],
      fallback: 'Here is part {{part}} of {{parts}} of a recorded conversation{{span}}.\n\nTranscript part:\n{{lines}}'
          '\n\n{{instruction}}');
  static const phoneRoughNotesOverview = PromptText('phone/rough_notes_overview',
      tokens: ['speakers', 'points', 'gist_style'],
      fallback: 'Speakers: {{speakers}}\n\nKey points:\n{{points}}\n\nReply with exactly two lines:\n'
          'Overview: <at most three sentences>\nGist: <the gist>\nThe gist is {{gist_style}}.');
  // Settings › Language for AI notes, when the phone's model can write the
  // picked language: last in each part and overview prompt, instead of the
  // transcript's language hint.
  static const phoneLanguage =
      PromptText('phone/language', tokens: ['what', 'language'], fallback: 'Write {{what}} in {{language}}.');
  static const phoneRoughNotesSystem =
      PromptText('phone/rough_notes_system', fallback: 'You are a helpful assistant. Follow the user\'s instructions exactly.');
  // "Prepare older recordings" on a local model that wasn't fine-tuned
  // (LFM2.5): the gist-only request, ending with the language by name (QA4
  // 1.1.9: the cloud wording, which names Chinese for the length, got
  // Chinese gists for English transcripts). Not the frozen phone/tags/ files.
  static const phoneGist = PromptText('phone/gist',
      tokens: ['transcript', 'gist_style', 'language_line'],
      fallback: 'Transcript:\n{{transcript}}\n\nWrite a gist of this recording: {{gist_style}}. Reply with only that '
          'sentence.\n{{language_line}}');
  static const phoneGistLocalStyle = PromptText('phone/gist_style',
      tokens: ['max_chars', 'cjk_length'], fallback: 'one plain sentence of at most {{max_chars}} characters{{cjk_length}}');
  static const phoneGistCjkLength =
      PromptText('phone/gist_cjk_length', fallback: '(about 22 Chinese, Japanese or Korean characters)');
  static const phoneGistSameLanguage = PromptText('phone/gist_same_language',
      fallback: 'Write the gist in the same language as the transcript; if it mixes languages, use the main one.');

  // Tags and gists written on the phone (whole recording, each part of a long
  // one, the merge of the parts, the gist backfill). FROZEN: byte for byte
  // the text the fine-tuned local model was trained on, so they never follow
  // an edit of the cloud files above (assets/config/prompts/README.md). The
  // first ones are copies of tags/*, library/gist_style, library/
  // mixed_language, language/transcript_hint and chat/neutral.
  static const phoneTagsDefault = PromptText('phone/tags/default',
      tokens: ['allowed_tags', 'transcript'],
      fallback: 'Pick 0-5 tags from [{{allowed_tags}}] for this text. Reply with a JSON array.\n\n{{transcript}}');
  static const phoneTagsDefaultSuggest = PromptText('phone/tags/default_suggest',
      tokens: ['allowed_tags', 'transcript'],
      fallback: 'Pick 0-5 tags for this text, preferring [{{allowed_tags}}]. Reply with a JSON array of lowercase '
          'strings.\n\n{{transcript}}');
  static const phoneTagsNoList = PromptText('phone/tags/no_list',
      tokens: ['source'], fallback: 'Pick 0-5 short tags for the {{source}} above. Reply with a JSON array of lowercase strings.');
  static const phoneTagsGist = PromptText('phone/tags/gist',
      tokens: ['gist_style', 'mixed_language', 'reply'],
      fallback: 'Also write a gist: {{gist_style}}. Use the language of the text above; {{mixed_language}} {{reply}}');
  static const phoneTagsGistInLanguage = PromptText('phone/tags/gist_in_language',
      tokens: ['gist_style', 'language', 'reply'],
      fallback: 'Also write a gist: {{gist_style}}. Write it in {{language}}. {{reply}}');
  static const phoneTagsGistReply = PromptText('phone/tags/gist_reply',
      fallback: 'Reply with only a JSON object: {"tags": [the tags], "gist": "the sentence"}');
  static const phoneTagsNewInLanguage = PromptText('phone/tags/new_tags_in_language',
      tokens: ['language'], fallback: 'Write each tag you make up yourself in {{language}}.');
  static const phoneTagsNewSameLanguage = PromptText('phone/tags/new_tags_same_language',
      fallback: 'Write each tag you make up yourself in the same language as the text above.');
  static const phoneTagsListAsWritten = PromptText('phone/tags/list_tags_as_written',
      fallback: 'Copy tags from the list exactly as written, never translated.');
  static const phoneGistStyle = PromptText('phone/tags/gist_style',
      tokens: ['max_chars'], fallback: 'one plain sentence of at most {{max_chars}} characters');
  static const phoneGistMixedLanguage =
      PromptText('phone/tags/mixed_language', fallback: 'if it mixes languages, use the main one.');
  static const phoneTranscriptLanguageHint = PromptText('phone/tags/transcript_hint',
      tokens: ['language', 'what'], fallback: 'The transcript is in {{language}}; write {{what}} in it.');
  static const phoneTagsSystem =
      PromptText('phone/tags/system', fallback: 'You are a helpful assistant. Follow the instructions exactly.');
  // The merge of a long recording's parts: the head, one line per part
  // ([phoneMergePartLine], or [phoneMergePartLineGist] when the part has a
  // gist; tags joined with ", ", or [phoneMergeNoTags]), the tag sentence for
  // the mode, the new-tag line, and the gist block for the whole recording.
  static const phoneMergeHead = PromptText('phone/tags/merge_head',
      fallback: 'Here are notes on each part of one long recording, in order.');
  static const phoneMergePartLine = PromptText('phone/tags/merge_part_line',
      tokens: ['number', 'start', 'end', 'tags'], fallback: 'Part {{number}} ({{start}}–{{end}}): tags: {{tags}}');
  static const phoneMergePartLineGist = PromptText('phone/tags/merge_part_line_gist',
      tokens: ['number', 'start', 'end', 'tags', 'gist'],
      fallback: 'Part {{number}} ({{start}}–{{end}}): tags: {{tags}} | gist: {{gist}}');
  static const phoneMergeNoTags = PromptText('phone/tags/merge_no_tags', fallback: 'none');
  static const phoneMergeNoList = PromptText('phone/tags/merge_no_list',
      fallback: 'Pick 0-5 short tags for the whole recording from the part notes above. Reply with a JSON array of '
          'lowercase strings.');
  static const phoneMergePreferList = PromptText('phone/tags/merge_prefer_list',
      tokens: ['allowed_tags'],
      fallback: 'Pick 0-5 tags for the whole recording from the part notes above, preferring [{{allowed_tags}}]. '
          'Reply with a JSON array of lowercase strings.');
  static const phoneMergePickFromList = PromptText('phone/tags/merge_pick_from_list',
      tokens: ['allowed_tags'],
      fallback: 'Pick 0-5 tags for the whole recording from the part notes above from [{{allowed_tags}}]. Reply with '
          'a JSON array.');
  static const phoneMergeGist = PromptText('phone/tags/merge_gist',
      tokens: ['gist_style', 'mixed_language', 'reply'],
      fallback: 'Also write a gist of the whole recording: {{gist_style}}. Use the language of the part notes above; '
          '{{mixed_language}} {{reply}}');
  static const phoneMergeGistInLanguage = PromptText('phone/tags/merge_gist_in_language',
      tokens: ['gist_style', 'language', 'reply'],
      fallback: 'Also write a gist of the whole recording: {{gist_style}}. Write it in {{language}}. {{reply}}');

  static const all = [
    summaryDefault,
    summaryDefaultV1,
    tagsDefault,
    tagsDefaultSuggest,
    tagsDefaultV1,
    tagsDefaultSuggestV1,
    summaryPresetBrief,
    summaryPresetDetailed,
    summaryPresetMinutes,
    summaryOutputFormat,
    summarySameLanguage,
    summaryPickedLanguage,
    summaryLanguageRepair,
    summaryLanguageRepairOverview,
    summaryLanguageRepairGist,
    tagsPickFromList,
    tagsPreferList,
    tagsNoList,
    tagsGist,
    tagsGistInLanguage,
    tagsNewInLanguage,
    tagsNewSameLanguage,
    tagsListAsWritten,
    tagsGistReply,
    tagsLanguageRepair,
    gistStyle,
    gistMixedLanguage,
    libraryGist,
    libraryGistInLanguage,
    libraryPick,
    libraryAnswer,
    libraryPickedNote,
    libraryPickedNoteFollowUp,
    chatRecording,
    chatCitations,
    chatNeutral,
    chatStoppedAnswer,
    checkModel,
    transcriptLanguageHint,
    answerLanguage,
    answerLanguageNamed,
    answerLanguageSame,
    unnamedSpeakerOne,
    unnamedSpeakerMany,
    speakerLinking,
    speakerLinkingKnown,
    voiceNamesIntro,
    voiceNamesSample,
    voiceNamesRecording,
    voiceNamesInstructions,
    phoneRoughNotesPart,
    phoneRoughNotesPartFrame,
    phoneRoughNotesOverview,
    phoneLanguage,
    phoneRoughNotesSystem,
    phoneGist,
    phoneGistLocalStyle,
    phoneGistCjkLength,
    phoneGistSameLanguage,
    phoneTagsDefault,
    phoneTagsDefaultSuggest,
    phoneTagsNoList,
    phoneTagsGist,
    phoneTagsGistInLanguage,
    phoneTagsGistReply,
    phoneTagsNewInLanguage,
    phoneTagsNewSameLanguage,
    phoneTagsListAsWritten,
    phoneGistStyle,
    phoneGistMixedLanguage,
    phoneTranscriptLanguageHint,
    phoneTagsSystem,
    phoneMergeHead,
    phoneMergePartLine,
    phoneMergePartLineGist,
    phoneMergeNoTags,
    phoneMergeNoList,
    phoneMergePreferList,
    phoneMergePickFromList,
    phoneMergeGist,
    phoneMergeGistInLanguage,
  ];
}

/// Every file this part reads at startup (see lib/config_files.dart).
final List<ConfigFile> promptConfigFiles = [
  for (final p in Prompts.all) (asset: p.asset, read: (String text) => readPrompt(p, text)),
];
