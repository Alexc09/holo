// The local text model's tag and gist requests (1.1.9), built from the
// frozen phone copies in assets/config/prompts/phone/tags/ exactly as the
// fine-tuned Qwen3.5 0.8B was trained (holo-tagtune data/phone_prompt.py;
// test/phone_prompt_lock_test.dart pins them), and the long-recording parts:
// each part is tagged with the same request, then a merge request
// (LongRecordingMerge.learned) or a vote (LongRecordingMerge.vote, and the
// fallback when a merge reply can't be read) gives the recording's tags and
// gist. TagService runs them; this file only builds and merges.
import '../../../core/config/prompt_texts.dart';
import '../../../core/database/app_database.dart' show TranscriptSegment;
import '../../../core/local_ai/local_pipeline.dart' show joinAll;
import '../../../core/services/local_llm_channel.dart' show LocalLlmCancelled;
import '../../../core/services/local_text_parts.dart';
import '../../../core/utils/markdown_text.dart';
import '../../../core/utils/script_hint.dart' show mainLanguage;
import '../../chat/services/library_ask.dart';

/// Stop for a local tag job (a long recording's parts and merge): [stop]
/// ends the request running on the phone and every later one. The job then
/// throws [LocalLlmCancelled] and returns nothing, so the caller saves
/// nothing and the recording keeps its tags.
class LocalJobStop {
  bool _stopped = false;
  final _onStop = <Future<void> Function()>[];

  bool get isStopped => _stopped;

  Future<void> stop() async {
    _stopped = true;
    for (final f in [..._onStop]) {
      await f();
    }
  }

  /// Throws [LocalLlmCancelled] once stopped.
  void check() {
    if (_stopped) throw const LocalLlmCancelled();
  }

  /// [cancel] runs on [stop] while [job] runs (the request on the phone).
  Future<T> whileRunning<T>(Future<void> Function() cancel, Future<T> Function() job) async {
    check();
    _onStop.add(cancel);
    try {
      return await job();
    } finally {
      _onStop.remove(cancel);
    }
  }
}

/// The text a local tag request reads for a transcript: its segments
/// joined the way the phone's own transcripts are (joinAll: no space
/// between Chinese, Japanese or Korean pieces or before punctuation), as
/// in training (R13). The stored full text is joined with plain spaces
/// after an edit, and cloud transcripts have their own joins.
/// Pass them in order (orderIndex).
String localTagText(Iterable<TranscriptSegment> segments) => joinAll(segments.map((s) => s.segmentText));

/// What one part of a long recording said, as the merge request lists it.
typedef LocalPartNote = ({int startMs, int endMs, List<String> tags, String? gist});

/// The gist style the phone's requests ask for (phone/tags/gist_style.md).
String get localGistStyle => Prompts.phoneGistStyle.fill({'max_chars': '${LibraryAsk.gistMaxChars}'});

/// "The transcript is mainly in Korean; write [what] in that language.", or
/// null when no language clearly leads [text] (phone/tags/transcript_hint.md).
String? localLanguageHint(String text, {required String what}) {
  final lang = mainLanguage(text);
  return lang == null ? null : Prompts.phoneTranscriptLanguageHint.fill({'language': lang, 'what': what});
}

/// The line on new tags: in [language] (Settings › Language for AI notes),
/// else in the language [hintText] is mainly in, else the text's own; with
/// [listShown], "Copy tags from the list exactly as written…" after it.
String localNewTagRule(String? language, String hintText, {required bool listShown}) {
  final rule = language != null
      ? Prompts.phoneTagsNewInLanguage.fill({'language': language})
      : localLanguageHint(hintText, what: 'new tags') ?? Prompts.phoneTagsNewSameLanguage.text;
  return listShown ? '$rule ${Prompts.phoneTagsListAsWritten.text}' : rule;
}

/// The gist block of a whole or part request, with the gist hint worked
/// out on [hintText] when no language is picked.
String localGistBlock(String? language, String hintText) {
  if (language != null) {
    return Prompts.phoneTagsGistInLanguage.fill({
      'gist_style': localGistStyle,
      'language': language,
      'reply': Prompts.phoneTagsGistReply.text,
    });
  }
  final g = Prompts.phoneTagsGist.fill({
    'gist_style': localGistStyle,
    'mixed_language': Prompts.phoneGistMixedLanguage.text,
    'reply': Prompts.phoneTagsGistReply.text,
  });
  final hint = localLanguageHint(hintText, what: 'the gist');
  return hint == null ? g : '$g\n$hint';
}

/// The merge request (phone/tags/merge_*.md): the head, one line per part
/// ("Part 2 (8:44–17:28): tags: a, b | gist: …"), the tag sentence for the
/// mode, the new-tag line when new tags are allowed and [newTagLanguage],
/// and the gist block for the whole recording. [wholeText]: the whole
/// transcript, which the language hints are worked out on.
String localMergeRequest({
  required List<LocalPartNote> notes,
  required List<String>? allowedTags,
  required bool allowNew,
  required bool withGist,
  required String? language,
  required String wholeText,
  required bool newTagLanguage,
}) {
  final lines = <String>[];
  for (var i = 0; i < notes.length; i++) {
    final n = notes[i];
    final values = {
      'number': '${i + 1}',
      'start': localPartClock(n.startMs),
      'end': localPartClock(n.endMs),
      'tags': n.tags.isEmpty ? Prompts.phoneMergeNoTags.text : n.tags.join(', '),
    };
    final gist = n.gist;
    lines.add(
      gist != null && gist.isNotEmpty
          ? Prompts.phoneMergePartLineGist.fill({...values, 'gist': gist})
          : Prompts.phoneMergePartLine.fill(values),
    );
  }
  final noList = allowedTags == null || allowedTags.isEmpty;
  final sentence = noList
      ? Prompts.phoneMergeNoList.text
      : (allowNew ? Prompts.phoneMergePreferList : Prompts.phoneMergePickFromList).fill({
          'allowed_tags': allowedTags.join(', '),
        });
  var prompt = '${Prompts.phoneMergeHead.text}\n\n${lines.join('\n')}\n\n$sentence';
  if ((allowNew || noList) && newTagLanguage) {
    prompt = '$prompt\n\n${localNewTagRule(language, wholeText, listShown: !noList)}';
  }
  if (withGist) {
    if (language != null) {
      prompt =
          '$prompt\n\n${Prompts.phoneMergeGistInLanguage.fill({'gist_style': localGistStyle, 'language': language, 'reply': Prompts.phoneTagsGistReply.text})}';
    } else {
      prompt =
          '$prompt\n\n${Prompts.phoneMergeGist.fill({'gist_style': localGistStyle, 'mixed_language': Prompts.phoneGistMixedLanguage.text, 'reply': Prompts.phoneTagsGistReply.text})}';
      final hint = localLanguageHint(wholeText, what: 'the gist');
      if (hint != null) prompt = '$prompt\n$hint';
    }
  }
  return prompt;
}

/// A part's gist as training cleaned it for the merge notes: one plain
/// line, markdown and wrapping quotes gone, never cut (LibraryAsk.cleanGist
/// without its width cap). Null when empty.
String? localNoteGist(String gist) {
  var g = stripMarkdown(gist).replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final (open, close) in const [('"', '"'), ('“', '”'), ("'", "'"), ('「', '」')]) {
    if (g.length >= 2 && g.startsWith(open) && g.endsWith(close)) g = g.substring(1, g.length - 1).trim();
  }
  return g.isEmpty ? null : g;
}

/// The vote merge (holo-tagtune part_notes.py vote_merge): each part's tags
/// score its share of the text ([partTokens], each part's estimate); a tag
/// stays when two or more parts gave it or it scores at least 0.15, best
/// first (ties: the one seen first), at most 5. The gist is the one of the
/// part whose tags score highest (ties: the longer part, then the earlier).
({List<String> tags, String? gist}) localVoteMerge(
  List<({List<String> tags, String? gist})> parts,
  List<int> partTokens,
) {
  final total = partTokens.fold(0, (a, b) => a + b);
  final score = <String, double>{}, count = <String, int>{}, first = <String, (int, int)>{};
  for (var i = 0; i < parts.length; i++) {
    for (final t in {...parts[i].tags}) {
      score[t] = (score[t] ?? 0) + partTokens[i] / total;
      count[t] = (count[t] ?? 0) + 1;
      first.putIfAbsent(t, () => (i, first.length));
    }
  }
  final keep = [
    for (final t in score.keys)
      if (count[t]! >= 2 || score[t]! >= 0.15) t,
  ];
  int byFirst((int, int) a, (int, int) b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);
  _stableSort(keep, (a, b) {
    final s = score[b]!.compareTo(score[a]!);
    return s != 0 ? s : byFirst(first[a]!, first[b]!);
  });
  var best = 0;
  ({double sum, int est})? bestKey;
  for (var i = 0; i < parts.length; i++) {
    final key = (sum: {...parts[i].tags}.fold(0.0, (a, t) => a + (score[t] ?? 0)), est: partTokens[i]);
    if (bestKey == null || key.sum > bestKey.sum || (key.sum == bestKey.sum && key.est > bestKey.est)) {
      best = i;
      bestKey = key;
    }
  }
  return (tags: keep.take(5).toList(), gist: parts.isEmpty ? null : parts[best].gist);
}

/// Insertion sort: stable, like Python's sort (List.sort is not).
void _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  for (var i = 1; i < list.length; i++) {
    final x = list[i];
    var j = i - 1;
    while (j >= 0 && compare(list[j], x) > 0) {
      list[j + 1] = list[j];
      j--;
    }
    list[j + 1] = x;
  }
}
