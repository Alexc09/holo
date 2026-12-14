import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import '../../../core/api/provider_registry.dart';
import '../../../core/api/providers/phone_text.dart';
import '../../../core/api/text_model_client.dart';
import '../../../core/config/phone_model_facts.dart';
import '../../../core/config/prompt_texts.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/local_llm_channel.dart' show LocalLlmCancelled, localExcerpt, localTokenEstimate;
import '../../../core/services/local_text_parts.dart';
import '../../../core/utils/script_hint.dart';
import '../../chat/services/chat_service.dart';
import '../../chat/services/library_ask.dart';
import '../../local_ai/services/local_ai.dart' show isLocalTagModel, localTextPackOrDefault;
import '../../settings/providers/settings_state.dart' show SettingsState;
import 'summary_service.dart' show SummaryLanguageRepair;
import 'local_long_tags.dart';

export 'local_long_tags.dart' show LocalJobStop, localTagText;

/// One request to a local text model; [stop] ends it (TagService's seam:
/// tests record the requests instead of running the phone's model).
typedef LocalTextCall = Future<TextReply> Function(TextRequest request, LocalJobStop? stop);

/// The phone's own model through [ProviderRegistry] (PhoneText), stopped
/// with [LocalJobStop].
Future<TextReply> phoneTextCall(TextRequest request, LocalJobStop? stop) {
  final client = ProviderRegistry.text(request.model, ProviderKeys.none);
  if (stop == null) return client.complete(request);
  return stop.whileRunning(
    () async {
      if (client is PhoneText) await client.cancel();
    },
    () => client.complete(request),
  );
}

/// Tags proposed by the model for one recording, before anything is saved.
/// Callers show them (pre-selected) and then call [TagService.applyAutoTags]
/// with the ones the user kept.
/// Tags (and, when asked for, a gist) with the call's token counts; the
/// cache ones are not in `inputTokens` (see [TagSuggestion]).
typedef TagReply = ({
  List<String> tags,
  String? gist,
  int inputTokens,
  int outputTokens,
  String billedModel,
  int cacheWriteTokens,
  int cacheReadTokens,
});

class TagSuggestion {
  final List<String> tags;
  final int inputTokens;
  final int outputTokens;

  /// Prompt-cache tokens the provider reported; not in [inputTokens].
  final int cacheWriteTokens;
  final int cacheReadTokens;

  /// The model to price and log this call under (see [ChatReply]).
  final String billedModel;

  const TagSuggestion({
    required this.tags,
    required this.inputTokens,
    required this.outputTokens,
    required this.billedModel,
    this.cacheWriteTokens = 0,
    this.cacheReadTokens = 0,
  });
}

class TagService {
  final ChatService _chatService;
  final LocalTextCall _localCall;

  /// [chatService] runs cloud models, [localCall] the local text models.
  TagService({ChatService? chatService, LocalTextCall? localCall})
      : _chatService = chatService ?? ChatService(),
        _localCall = localCall ?? phoneTextCall;

  /// Prompt tokens replaced by the configured tag list: the v1 `{{tags}}`
  /// and `{{allowed_tags}}` (shown as the "{allowed_tags}" chip).
  static const tagTokens = ['{{tags}}', '{{allowed_tags}}'];

  /// What tagging reads, and what `{{transcript}}` becomes: the recording's
  /// summary when it has one (the stored plain text), else the WHOLE
  /// transcript. Before 2026-11-10 it was the transcript's first 2,000
  /// characters.
  static ({String text, bool isSummary}) input({required String transcriptText, String? summary}) {
    final s = summary?.trim() ?? '';
    return s.isNotEmpty ? (text: s, isSummary: true) : (text: transcriptText, isSummary: false);
  }

  /// What `{{allowed_tags}}` / `{{tags}}` become: "meeting, product, planning".
  static String tagList(List<String> tags) => tags.join(', ');

  /// Appended when [generateTags] also wants a gist: the one-line "what
  /// this recording is about" that "Ask across recordings" indexes, got
  /// from the tagging call already being made (no extra call).
  static String get gistInstruction => Prompts.tagsGist.fill({
        'gist_style': LibraryAsk.gistStyle,
        'mixed_language': LibraryAsk.gistMixedClause,
        'reply': Prompts.tagsGistReply.text,
      });

  /// [gistInstruction] with a Summary language picked: "Write it in
  /// [language]." instead of the text’s own language (no script hint).
  static String gistInstructionIn(String language) => Prompts.tagsGistInLanguage.fill({
        'gist_style': LibraryAsk.gistStyle,
        'language': language,
        'reply': Prompts.tagsGistReply.text,
      });

  /// Suggest-only: asks the model for tags (and, with [withGist], a gist)
  /// and returns them. Nothing is written to the database — see
  /// [applyAutoTags] and `AppDatabase.saveGist`.
  ///
  /// A local text model ([isLocalTagModel]) gets the requests it was
  /// trained on ([_generateLocal]); a transcript too long for one request
  /// is tagged in parts: pass [recordingLength] (the part times), and
  /// [onProgress] (requests done, of all) and [stop] for the job's progress
  /// and Stop. A stopped job throws `LocalLlmCancelled`. With
  /// [localFirstPartOnly] (Settings › Local inference › Long recordings ›
  /// First 15 minutes only) a long one gets the one request a short one
  /// gets, on its first excerpt ([localExcerpt]); cloud models ignore it.
  Future<TagReply> generateTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    bool withGist = false,
    String? language,
    Duration? recordingLength,
    void Function(int done, int total)? onProgress,
    LocalJobStop? stop,
    bool localFirstPartOnly = false,
  }) async {
    if (isLocalTagModel(model)) {
      return _generateLocal(
        transcriptText,
        model: model,
        allowedTags: allowedTags,
        customPrompt: customPrompt,
        allowNew: allowAiSuggestedTags,
        summary: summary,
        withGist: withGist,
        language: language,
        recordingLength: recordingLength,
        onProgress: onProgress,
        stop: stop,
        firstPartOnly: localFirstPartOnly,
      );
    }
    final src = input(transcriptText: transcriptText, summary: summary);
    final noun = src.isSummary ? 'summary' : 'transcript';
    // Text the prompt doesn't place itself goes first, labelled, so "the
    // summary above" / "the transcript above" is true either way.
    final labelled = '${src.isSummary ? 'Summary' : 'Transcript'}:\n${src.text}\n\n';

    String prompt;
    // The user's tag list is in the prompt: its tags stay as written.
    var listShown = false;

    if (customPrompt != null && customPrompt.isNotEmpty) {
      // `{{allowed_tags}}` is the design's token (editor chip "{allowed_tags}");
      // `{{tags}}` is the v1 spelling, still accepted for stored prompts.
      final wantsTags = tagTokens.any(customPrompt.contains);
      if (wantsTags && (allowedTags == null || allowedTags.isEmpty)) {
        prompt = '$labelled${Prompts.tagsNoList.fill({'source': noun})}';
      } else {
        String expanded = customPrompt;
        if (allowedTags != null && allowedTags.isNotEmpty) {
          listShown = wantsTags;
          for (final token in tagTokens) {
            expanded = expanded.replaceAll(token, tagList(allowedTags));
          }
        }
        prompt = expanded.contains('{{transcript}}')
            ? expanded.replaceAll('{{transcript}}', src.text)
            : '$labelled$expanded';
      }
    } else {
      if (allowedTags != null && allowedTags.isNotEmpty) {
        listShown = true;
        final builtIn = allowAiSuggestedTags ? Prompts.tagsPreferList : Prompts.tagsPickFromList;
        prompt = '$labelled${builtIn.fill({'source': noun, 'allowed_tags': tagList(allowedTags)})}';
      } else {
        prompt = '$labelled${Prompts.tagsNoList.fill({'source': noun})}';
      }
    }

    // New tags (any the model makes up, so not in list-only mode) follow
    // Settings › Language for AI notes, like the gist and summaries; tags
    // from the user's list stay as written.
    final newTagsAllowed = allowAiSuggestedTags || allowedTags == null || allowedTags.isEmpty;
    if (newTagsAllowed) {
      final String rule;
      if (language != null) {
        rule = Prompts.tagsNewInLanguage.fill({'language': language});
      } else {
        final hint = transcriptLanguageHint(src.text, what: 'new tags');
        rule = hint ?? Prompts.tagsNewSameLanguage.text;
      }
      prompt = '$prompt\n\n$rule';
      if (listShown) prompt = '$prompt ${Prompts.tagsListAsWritten.text}';
    }

    if (withGist && language != null) {
      // Settings › Language for AI notes: the gist follows it, like summaries.
      prompt = '$prompt\n\n${gistInstructionIn(language)}';
    } else if (withGist) {
      prompt = '$prompt\n\n$gistInstruction';
      // Names the language when a non-Latin script dominates (as summaries).
      final hint = transcriptLanguageHint(src.text, what: 'the gist');
      if (hint != null) prompt = '$prompt\n$hint';
    }

    // No separate context: the text is in the prompt, so the plain system
    // prompt is used (not the chat assistant's "Transcript:" one).
    final result = await _chatService.sendMessage(
      prompt,
      '',
      [],
      model: model,
      keys: keys,
    );

    final reply = parseTagReply(result.text, allowedTags: allowAiSuggestedTags ? null : allowedTags);
    var tags = reply.tags;
    var gist = withGist ? reply.gist : null;
    var inputTokens = result.inputTokens;
    var outputTokens = result.outputTokens;
    var cacheWriteTokens = result.cacheWriteTokens;
    var cacheReadTokens = result.cacheReadTokens;

    // New tags or the gist clearly in another language than asked for (Groq
    // tagged a Spanish recording in English, QA 1.1.5): one rewrite call, on
    // every cloud provider. Its tokens go on this call's usage line; any
    // failure keeps the reply as it came.
    final plan = TagLanguageRepair.plan(
      tags: tags,
      gist: gist,
      listTags: allowedTags ?? const [],
      language: language,
      source: src.text,
    );
    if (plan != null) {
      try {
        final fix = await _chatService.sendMessage(
          TagLanguageRepair.prompt(tags: tags, gist: gist, plan: plan, source: src.text),
          '',
          [],
          model: model,
          keys: keys,
        );
        if (result.promptTokens > 0) {
          inputTokens += fix.inputTokens;
          cacheWriteTokens += fix.cacheWriteTokens;
          cacheReadTokens += fix.cacheReadTokens;
        }
        if (outputTokens > 0) outputTokens += fix.outputTokens;
        final fixed = TagLanguageRepair.apply(tags: tags, gist: gist, plan: plan, reply: fix.text);
        if (fixed != null) (tags, gist) = fixed;
      } catch (e) {
        // Best effort: never fail tagging over its language repair.
        if (kDebugMode) debugPrint('[Tags] language repair failed: $e');
      }
    }
    return (
      tags: tags,
      gist: gist,
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      billedModel: result.billedModel,
      cacheWriteTokens: cacheWriteTokens,
      cacheReadTokens: cacheReadTokens,
    );
  }

  /// The tag request of a local text model for [text] (a whole recording or
  /// one part of a long one), from the frozen phone copies
  /// (assets/config/prompts/phone/tags/) as [pack] was trained or tuned:
  /// - The default prompt for the switch: the strict list-only one with new
  ///   tags off when [PhoneModelPack.strictListPrompt], else always the
  ///   prefer-list one (LFM2.5 1.2B's 1.1.8 workaround: the strict wording
  ///   makes it answer [] most of the time in phone benchmarks; its
  ///   reply is still kept to the list). A user's own prompt is sent as it is.
  /// - The new-tag line only with [PhoneModelPack.newTagLanguage].
  /// - The language hints are worked out on [text] itself.
  static String localTagRequest(
    String text, {
    required bool isSummary,
    required PhoneModelPack? pack,
    List<String>? allowedTags,
    String? customPrompt,
    required bool allowNew,
    required bool withGist,
    String? language,
  }) {
    final noun = isSummary ? 'summary' : 'transcript';
    final labelled = '${isSummary ? 'Summary' : 'Transcript'}:\n$text\n\n';
    final strict = pack?.strictListPrompt ?? false;
    final custom = customPrompt == null || _isDefaultLocalPrompt(customPrompt)
        ? (allowNew || !strict ? Prompts.phoneTagsDefaultSuggest.text : Prompts.phoneTagsDefault.text)
        : customPrompt;
    final hasList = allowedTags != null && allowedTags.isNotEmpty;
    String prompt;
    var listShown = false;
    if (!hasList && tagTokens.any(custom.contains)) {
      prompt = '$labelled${Prompts.phoneTagsNoList.fill({'source': noun})}';
    } else {
      var expanded = custom;
      if (hasList) {
        listShown = tagTokens.any(custom.contains);
        for (final token in tagTokens) {
          expanded = expanded.replaceAll(token, tagList(allowedTags));
        }
      }
      prompt = expanded.contains('{{transcript}}') ? expanded.replaceAll('{{transcript}}', text) : '$labelled$expanded';
    }
    if ((allowNew || !hasList) && (pack?.newTagLanguage ?? false)) {
      prompt = '$prompt\n\n${localNewTagRule(language, text, listShown: listShown)}';
    }
    if (withGist) prompt = '$prompt\n\n${localGistBlock(language, text)}';
    return prompt;
  }

  /// The default tag prompts, cloud and frozen local copies alike (the same
  /// text today; a local box that was reset gives the local one).
  static bool _isDefaultLocalPrompt(String prompt) =>
      SettingsState.isDefaultTagPrompt(prompt) ||
      prompt == Prompts.phoneTagsDefault.text ||
      prompt == Prompts.phoneTagsDefaultSuggest.text;

  /// True when a local model with [pack] must be asked for a gist although
  /// the caller wants none (the gist is then dropped): the fine-tuned model
  /// (learned merge) never saw a request with the gist off and a language
  /// picked (R12), nor a long no-list one without a gist (R9).
  static bool localAsksGist(PhoneModelPack? pack,
          {required bool withGist, required String? language, required bool long, required bool noList}) =>
      withGist || (pack?.longRecordings == LongRecordingMerge.learned && (language != null || (long && noList)));

  /// [generateTags] on a local text model: one request for a text that fits
  /// (`phoneAi.llm.inputTokens`; a summary is cut to its excerpt), else the
  /// transcript in parts ([splitLocalParts]), each tagged with the same
  /// request, then the merge request ([LongRecordingMerge.learned]) or the
  /// vote ([localVoteMerge]; also when the merge reply can't be read or the
  /// merge request fails; a Stop still ends the job). [onProgress] gets
  /// (parts done, parts); (parts, parts) while they are combined.
  /// [firstPartOnly]: a long transcript is sent as a short one is (one
  /// request on its excerpt, the same bytes), no parts.
  Future<TagReply> _generateLocal(
    String transcriptText, {
    required String model,
    List<String>? allowedTags,
    String? customPrompt,
    required bool allowNew,
    String? summary,
    required bool withGist,
    String? language,
    Duration? recordingLength,
    void Function(int done, int total)? onProgress,
    LocalJobStop? stop,
    bool firstPartOnly = false,
  }) async {
    final pack = localTextPackOrDefault(model);
    final src = input(transcriptText: transcriptText, summary: summary);
    final noList = allowedTags == null || allowedTags.isEmpty;
    final keepTo = allowNew ? null : allowedTags;
    final long = !src.isSummary && !firstPartOnly && needsLocalParts(src.text);
    final askGist = localAsksGist(pack, withGist: withGist, language: language, long: long, noList: noList);
    var inTokens = 0, outTokens = 0;
    var billed = model;

    Future<String> ask(String prompt) async {
      stop?.check();
      final r = await _localCall(
        TextRequest(model: model, system: Prompts.phoneTagsSystem.text, messages: [
          {'role': 'user', 'content': prompt},
        ], oneOff: true),
        stop,
      );
      stop?.check();
      inTokens += r.inputTokens;
      outTokens += r.outputTokens;
      billed = r.billedModel;
      return r.text;
    }

    String request(String text) => localTagRequest(text,
        isSummary: src.isSummary,
        pack: pack,
        allowedTags: allowedTags,
        customPrompt: customPrompt,
        allowNew: allowNew,
        withGist: askGist,
        language: language);

    TagReply done(List<String> tags, String? gist) => (
          tags: tags,
          gist: withGist ? gist : null,
          inputTokens: inTokens,
          outputTokens: outTokens,
          billedModel: billed,
          cacheWriteTokens: 0,
          cacheReadTokens: 0,
        );

    if (!long) {
      onProgress?.call(0, 1);
      final reply = parseTagReply(await ask(request(localExcerpt(src.text))), allowedTags: keepTo);
      onProgress?.call(1, 1);
      return done(reply.tags, reply.gist);
    }

    final parts = localPartsWithTimes(src.text, recordingLength?.inMilliseconds ?? 0);
    final learned = pack?.longRecordings == LongRecordingMerge.learned;
    // Progress counts the parts; once all are done (done == total) the
    // parts are being combined (the merge request, or the vote).
    final total = parts.length;
    onProgress?.call(0, total);
    final notes = <LocalPartNote>[];
    for (final p in parts) {
      final r = parseTagReply(await ask(request(p.text)), allowedTags: keepTo, cutGist: false);
      notes.add((startMs: p.startMs, endMs: p.endMs, tags: r.tags, gist: askGist ? r.gist : null));
      onProgress?.call(notes.length, total);
    }
    if (learned) {
      String? reply;
      try {
        reply = await ask(localMergeRequest(
          notes: notes,
          allowedTags: allowedTags,
          allowNew: allowNew,
          withGist: askGist,
          language: language,
          wholeText: src.text,
          newTagLanguage: pack?.newTagLanguage ?? false,
        ));
      } on LocalLlmCancelled {
        rethrow;
      } catch (e) {
        // A failed merge (say a request over the model's window with very
        // many parts) keeps the parts: they are voted below. A Stop that
        // ended it another way still ends the job.
        stop?.check();
        if (kDebugMode) debugPrint('[Tags] merge request failed, voting the parts: $e');
      }
      if (reply != null && localReplyReadable(reply, withGist: askGist)) {
        final r = parseTagReply(reply, allowedTags: keepTo);
        return done(r.tags, r.gist);
      }
    }
    final vote = localVoteMerge(
      [for (final n in notes) (tags: n.tags, gist: n.gist)],
      [for (final p in parts) localTokenEstimate(p.text)],
    );
    final gist = vote.gist;
    return done(vote.tags, gist == null ? null : LibraryAsk.cleanGist(gist));
  }

  /// True when [reply] reads as an answer: a JSON array (only when no gist
  /// was asked for) or an object with a tags array and, when [withGist], a
  /// gist (part_notes.py reply_parses, with the app's own reader).
  static bool localReplyReadable(String reply, {required bool withGist}) {
    final decoded = _decodeReply(_unfence(reply));
    if (decoded is List) return !withGist;
    if (decoded is! Map || decoded['tags'] is! List) return false;
    return !withGist || parseTagReply(reply).gist != null;
  }

  /// Same as [generateTags], as a [TagSuggestion].
  Future<TagSuggestion> suggestTags(
    String transcriptText, {
    required String model,
    ProviderKeys? keys,
    List<String>? allowedTags,
    String? customPrompt,
    bool allowAiSuggestedTags = false,
    String? summary,
    String? language,
  }) async {
    final r = await generateTags(
      transcriptText,
      model: model,
      keys: keys,
      allowedTags: allowedTags,
      customPrompt: customPrompt,
      allowAiSuggestedTags: allowAiSuggestedTags,
      summary: summary,
      language: language,
    );
    return TagSuggestion(
      tags: r.tags,
      inputTokens: r.inputTokens,
      outputTokens: r.outputTokens,
      billedModel: r.billedModel,
      cacheWriteTokens: r.cacheWriteTokens,
      cacheReadTokens: r.cacheReadTokens,
    );
  }

  /// Replaces a recording's AI-generated tags with [tags], keeping every tag
  /// the user added by hand ("your own tags always stay"). A suggested tag
  /// that already exists as a manual tag is left as manual, not duplicated.
  /// Use this for retag and auto-tag instead of `deleteTagsForRecording`.
  ///
  /// When nothing usable comes back (an empty reply, or only tags the user
  /// already added by hand) the recording keeps the tags it has, unless
  /// [clearWhenNone] (auto-tag after a new transcript, whose old AI tags
  /// came from the old text). Returns how many AI tags were added and removed.
  static Future<({int added, int removed})> applyAutoTags(
    AppDatabase db,
    String recordingId,
    List<String> tags, {
    bool clearWhenNone = false,
  }) async {
    final existing = await db.getTagsForRecording(recordingId);
    final manual = {for (final t in existing) if (!t.isAutoGenerated) t.tag};
    final fresh = tags.where((t) => !manual.contains(t)).toSet();
    if (fresh.isEmpty && !clearWhenNone) return (added: 0, removed: 0);
    final stale = existing.where((t) => t.isAutoGenerated && !fresh.contains(t.tag)).toList();
    for (final t in stale) {
      await db.deleteTag(t.id);
    }
    final oldAuto = {for (final t in existing) if (t.isAutoGenerated) t.tag};
    final added = fresh.difference(oldAuto);
    if (added.isNotEmpty) await db.insertTagsForRecording(recordingId, added.toList());
    return (added: added.length, removed: stale.length);
  }

  /// Parses the model's JSON array of tags. When [allowedTags] is given only
  /// tags from that list (case-insensitive) are kept.
  static List<String> parseTags(String response, {List<String>? allowedTags}) {
    final decoded = _decodeReply(_unfence(response));
    return decoded is List ? _cleanTags(decoded, allowedTags) : [];
  }

  /// The reply to a [gistInstruction] prompt: `{"tags": [...], "gist": "..."}`
  /// (also inside a code fence or a sentence), or a bare tag array when the
  /// model ignored the gist. A gist is one plain line that fits a Home row
  /// ([LibraryAsk.cleanGist]).
  ///
  /// [cutGist] false: the gist as the merge notes of a long recording list
  /// it ([localNoteGist]: never cut, as in training).
  static ({List<String> tags, String? gist}) parseTagReply(String response,
      {List<String>? allowedTags, bool cutGist = true}) {
    final decoded = _decodeReply(_unfence(response));
    if (decoded is List) return (tags: _cleanTags(decoded, allowedTags), gist: null);
    if (decoded is! Map) return (tags: const <String>[], gist: null);
    final tags = decoded['tags'];
    final gist = decoded['gist'];
    return (
      tags: tags is List ? _cleanTags(tags, allowedTags) : const <String>[],
      gist: gist is String ? (cutGist ? LibraryAsk.cleanGist(gist) : localNoteGist(gist)) : null,
    );
  }

  /// The reply as JSON: all of it, else its `{...}` object, else its first
  /// `[...]` array. The phone's model sometimes adds a note after a valid
  /// array ('["예산", "회의"]  # note: …', QA8h, 2026-11-25); null when there
  /// is no JSON at all.
  static Object? _decodeReply(String cleaned) {
    try {
      return jsonDecode(cleaned);
    } on FormatException {
      // Text around the JSON: look for it below.
    }
    final a = cleaned.indexOf('{');
    final b = cleaned.lastIndexOf('}');
    if (a >= 0 && b > a) {
      try {
        return jsonDecode(cleaned.substring(a, b + 1));
      } on FormatException {
        // Not an object: try an array.
      }
    }
    final start = cleaned.indexOf('[');
    if (start < 0) return null;
    for (var end = cleaned.indexOf(']', start); end > start; end = cleaned.indexOf(']', end + 1)) {
      try {
        final d = jsonDecode(cleaned.substring(start, end + 1));
        if (d is List) return d;
      } on FormatException {
        // A ']' inside a tag: try the next one.
      }
    }
    return null;
  }

  static String _unfence(String response) {
    final cleaned = response.trim();
    if (!cleaned.startsWith('```')) return cleaned;
    return cleaned.replaceAll(RegExp(r'^```\w*\n?'), '').replaceAll(RegExp(r'\n?```$'), '').trim();
  }

  static List<String> _cleanTags(List<dynamic> decoded, List<String>? allowedTags) {
    var tags = decoded
        .whereType<String>()
        .map((t) => t.toLowerCase().trim())
        .where((t) => t.isNotEmpty && t.length <= 40)
        .take(5)
        .toList();
    if (allowedTags != null && allowedTags.isNotEmpty) {
      final allowedLower = allowedTags.map((t) => t.toLowerCase()).toSet();
      tags = tags.where((t) => allowedLower.contains(t)).toList();
    }
    return tags;
  }
}

/// The cloud tagging reply's language check (QA 1.1.5: Groq tagged a Spanish
/// recording in English, and nothing noticed). Like [SummaryLanguageRepair],
/// the reply is checked on the phone, and when it is clearly in another
/// language than the one asked for, ONE more call rewrites just those values.
///
/// The target is Settings › Language for AI notes, else the language of the
/// text that was tagged (the summary or transcript, [mainLanguage]); null
/// there means no repair. What counts as off:
/// - the gist: [SummaryLanguageRepair.differsFrom] (a sentence, so the
///   function-word detectors can place it);
/// - new tags (not from the user's list, which stay as written): when the
///   gist is off (the same reply, so they almost always are too), or when
///   their script differs from the target's ("meeting" for Chinese,
///   "会议" for Spanish). Two English words against Spanish can't be told
///   apart on their own, so a reply without a gist is only checked by script.
class TagLanguageRepair {
  TagLanguageRepair._();

  static ({String language, List<int> tags, bool gist})? plan({
    required List<String> tags,
    required String? gist,
    required List<String> listTags,
    required String? language,
    required String source,
  }) {
    final target = language ?? mainLanguage(source);
    if (target == null) return null;
    final listed = {for (final t in listTags) t.toLowerCase().trim()};
    final fresh = [
      for (var i = 0; i < tags.length; i++)
        if (!listed.contains(tags[i].toLowerCase().trim())) i,
    ];
    final gistOff = gist != null && SummaryLanguageRepair.differsFrom(gist, target);
    final tagsOff = fresh.isNotEmpty && (gistOff || _scriptDiffers([for (final i in fresh) tags[i]].join(' '), target));
    if (!gistOff && !tagsOff) return null;
    return (language: target, tags: tagsOff ? fresh : const <int>[], gist: gistOff);
  }

  /// Script names the detectors give ([dominantScriptLanguage]).
  static const _scriptLanguages = {
    'Chinese',
    'Japanese',
    'Korean',
    'Arabic',
    'Hebrew',
    'Russian or another Cyrillic-script language',
    'Hindi or another Devanagari-script language',
    'Thai',
    'Greek',
  };

  /// [text]'s script names another language than [target]: a non-Latin
  /// target written in Latin letters (or another script), or a Latin-script
  /// target written in a non-Latin script.
  static bool _scriptDiffers(String text, String target) {
    final want = SummaryLanguageRepair.detectorName(target);
    final got = dominantScriptLanguage(text);
    if (_scriptLanguages.contains(want)) {
      return got == null ? latinShare(text) >= kScriptHintShare : !SummaryLanguageRepair.sameLanguage(got, want);
    }
    return got != null;
  }

  /// The rewrite request: only the values that are off, as JSON.
  static String prompt({
    required List<String> tags,
    required String? gist,
    required ({String language, List<int> tags, bool gist}) plan,
    required String source,
  }) {
    final items = {
      if (plan.tags.isNotEmpty) 'tags': [for (final i in plan.tags) tags[i]],
      if (plan.gist) 'gist': gist,
    };
    final extra = StringBuffer();
    if (plan.language.contains(' or another ')) {
      // The detector's name isn't exact: quote the text's own language.
      final excerpt = source.length > 300 ? source.substring(0, 300) : source;
      extra.writeln(Prompts.summaryLanguageRepairOverview.fill({'overview': excerpt}));
    }
    if (plan.gist) extra.writeln(Prompts.summaryLanguageRepairGist.fill({'gist_style': LibraryAsk.gistStyle}));
    return Prompts.tagsLanguageRepair.fill({
      'language': plan.language,
      'extra_lines': extra.toString(),
      'items': jsonEncode(items),
    });
  }

  /// The tags and gist with the rewritten values from [reply], or null when
  /// the reply isn't the JSON asked for (a missing key, a different number
  /// of tags, an empty value).
  static (List<String>, String?)? apply({
    required List<String> tags,
    required String? gist,
    required ({String language, List<int> tags, bool gist}) plan,
    required String reply,
  }) {
    final decoded = TagService._decodeReply(TagService._unfence(reply));
    if (decoded is! Map) return null;
    final out = [...tags];
    if (plan.tags.isNotEmpty) {
      final fixed = decoded['tags'];
      if (fixed is! List || fixed.length != plan.tags.length) return null;
      final cleaned = [for (final t in fixed) t is String ? t.toLowerCase().trim() : ''];
      if (cleaned.any((t) => t.isEmpty || t.length > 40)) return null;
      for (var k = 0; k < plan.tags.length; k++) {
        out[plan.tags[k]] = cleaned[k];
      }
    }
    var newGist = gist;
    if (plan.gist) {
      final g = decoded['gist'];
      if (g is! String || g.trim().isEmpty) return null;
      newGist = LibraryAsk.cleanGist(g);
    }
    // Two tags may now read the same.
    final seen = <String>{};
    return ([for (final t in out) if (seen.add(t)) t], newGist);
  }
}
