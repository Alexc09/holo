// Settings › Language for AI notes with local (phone) models: the phone's
// summary, tags and gist model writes only its pack's outputLanguages
// (assets/config/phone_models.json). A picked language it can write goes
// last in each phone summary prompt instead of the transcript's language
// hint; "Same as the recording" or one it can't write (Hindi) keeps the
// hint, and the local tag model gets no language. Cloud models get every
// language. The settings menu is in phone_settings_menus_test.dart.
// Names: common American first names only (user rule).
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/phone_model_facts.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/database/app_database.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/core/utils/summary_language.dart';
import 'package:holo/features/local_ai/services/local_ai.dart';
import 'package:holo/features/local_ai/services/rough_notes.dart';
import 'package:holo/features/settings/providers/settings_provider.dart';
import 'package:holo/features/transcription/services/tag_service.dart';
import 'package:holo/features/transcription/services/tagging_action.dart';

import 'support/app_harness.dart' show memoryDb;

/// Tags without a model call; keeps the language each call was given.
class _LanguageSpy extends TagService {
  final languages = <String?>[];

  @override
  Future<TagReply> generateTags(String transcriptText,
      {required String model,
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
      bool localFirstPartOnly = false}) async {
    languages.add(language);
    return (tags: <String>['budget'], gist: null, inputTokens: 1, outputTokens: 1, billedModel: model,
        cacheWriteTokens: 0, cacheReadTokens: 0);
  }
}

TranscriptSegment _seg(int i, String speaker, String text) => TranscriptSegment(
      id: i,
      transcriptId: 't',
      speakerId: speaker,
      speakerLabel: speaker,
      segmentText: text,
      startMs: i * 30000,
      endMs: i * 30000 + 29000,
      orderIndex: i,
    );

void main() {
  test('phone_models.json: LFM2.5 writes its eight languages, Qwen its six, each a menu label', () {
    final langs = phoneModelFacts.textPackForPick(AppConstants.tagModelLocal)!.outputLanguages;
    expect(langs, ['English', 'Arabic', 'Chinese (Simplified)', 'French', 'German', 'Japanese', 'Korean', 'Spanish']);
    expect(langs.every(kSummaryLanguages.contains), isTrue);
    final qwen = phoneModelFacts.textPackForPick(AppConstants.tagModelQwen)!.outputLanguages;
    expect(qwen, ['English', 'Chinese (Simplified)', 'Korean', 'Japanese', 'Spanish', 'French']);
    expect(qwen.every(kSummaryLanguages.contains), isTrue);
  });

  test('a label the menu does not have is named and left out', () {
    final problems = <String>[];
    final facts = parsePhoneModelFacts('''
{"packs": [{"id": "lfm", "name": "LFM", "group": "tags", "creature": "hummingbird", "purpose": "p", "credit": "c",
  "licence": {"name": "MIT", "url": "https://example.com/l"}, "modelPage": "https://example.com/m",
  "outputLanguages": ["Korean", "Klingon"],
  "files": [{"name": "m.bin", "url": "https://example.com/m.bin", "bytes": 1, "sha256": "${'a' * 64}"}]}],
 "speechModels": [], "textModels": [{"id": "lfm", "pack": "lfm"}], "socNames": {}}''', problem: problems.add);
    expect(facts.defaultTextPack!.outputLanguages, ['Korean']);
    expect(problems, contains(contains('"Klingon"')));
  });

  test('aiNotesLanguageFor follows each job\'s picked local model (1.1.9)', () {
    // German: LFM2.5 writes it, Qwen doesn't.
    expect(aiNotesLanguageFor('German', model: AppConstants.tagModelLocal), 'German');
    expect(aiNotesLanguageFor('German', model: AppConstants.roughNotesModelLocal), 'German');
    expect(aiNotesLanguageFor('German', model: AppConstants.tagModelQwen), isNull);
    expect(aiNotesLanguageFor('German', model: AppConstants.roughNotesModelQwen), isNull);
    expect(aiNotesLanguageFor('Korean', model: AppConstants.roughNotesModelQwen), 'Korean');
    // A cloud model writes every language.
    expect(aiNotesLanguageFor('German', model: AppConstants.defaultTagModel), 'German');
    expect(phoneModelWrites('Arabic', model: AppConstants.tagModelLocal), isTrue);
    expect(phoneModelWrites('Arabic', model: AppConstants.tagModelQwen), isFalse);
    // No pick: the default local text model (Qwen).
    expect(phoneModelWrites('Arabic'), isFalse);
  });

  test('aiNotesLanguageFor: the phone gets only its languages, the cloud every one; the setting never changes', () {
    expect(aiNotesLanguageFor('Korean', onPhone: true), 'Korean');
    expect(aiNotesLanguageFor('Chinese (Simplified)', onPhone: true), 'Simplified Chinese');
    expect(aiNotesLanguageFor('Hindi', onPhone: true), isNull);
    expect(aiNotesLanguageFor('', onPhone: true), isNull);
    expect(aiNotesLanguageFor('Hindi', onPhone: false), 'Hindi');
    expect(aiNotesLanguageFor('', onPhone: false), isNull);
  });

  group('phone summary prompts', () {
    final part = roughNotesParts(roughNotesLines([
      _seg(0, 'Mike', '我们下周三发布测试版，Emily负责文档。'),
      _seg(1, 'Emily', '好的，我周一之前写完。'),
    ])).single;
    const points = [
      (label: 'Part 1', points: ['迈克下周三发布测试版', '艾米丽周一之前写完文档']),
    ];
    const hintPart = 'The transcript is mainly in Chinese; write the points in that language.';
    const hintOverview = 'The transcript is mainly in Chinese; write both lines in that language.';

    test('Korean (the phone writes it): the language line last, no transcript hint', () {
      final language = aiNotesLanguageFor('Korean', onPhone: true);
      final p = roughPartPrompt(part, 1, 1, language: language);
      expect(p, endsWith('\nWrite the points in Korean.'));
      expect(p, isNot(contains('The transcript is mainly')));
      final o = roughOverviewPrompt(points, const ['Mike', 'Emily'], language: language);
      expect(o, endsWith('\nWrite both lines in Korean.'));
      expect(o, isNot(contains('The transcript is mainly')));
    });

    test('Same as the recording and Hindi (the phone can\'t write it): today\'s transcript hint', () {
      for (final stored in ['', 'Hindi']) {
        final language = aiNotesLanguageFor(stored, onPhone: true);
        expect(roughPartPrompt(part, 1, 1, language: language), endsWith('\n$hintPart'), reason: stored);
        expect(roughPartPrompt(part, 1, 1, language: language), roughPartPrompt(part, 1, 1), reason: stored);
        expect(roughOverviewPrompt(points, const ['Mike'], language: language), endsWith('\n$hintOverview'),
            reason: stored);
      }
    });
  });

  group('tagging', () {
    late AppDatabase db;

    setUp(() async {
      db = memoryDb();
      await db.insertRecording(const RecordingsCompanion(
        id: Value('a'),
        title: Value('Kickoff with Sarah'),
        audioFilePath: Value('/nowhere/a.m4a'),
        durationMs: Value(11000),
        isTranscribed: Value(true),
      ));
      await db.insertTranscript(const TranscriptsCompanion(
        id: Value('t'),
        recordingId: Value('a'),
        fullText: Value('Sarah: The budget is due on Monday.'),
      ));
    });
    tearDown(() => db.close());

    Future<List<String?>> languagesSent(String model, String language) async {
      final spy = _LanguageSpy();
      final settings = SettingsState(
          autoTag: true, defaultTagModel: model, configuredTags: const ['budget'], summaryLanguage: language);
      await TaggingAction(db, spy).run('a', settings: settings, keys: ProviderKeys.none, withGist: true);
      await TaggingAction(db, spy).run('a', settings: settings, keys: ProviderKeys.none);
      return spy.languages;
    }

    test('the local tag model with Hindi: no language (same as the recording)', () async {
      expect(await languagesSent(AppConstants.tagModelLocal, 'Hindi'), [null, null]);
    });

    test('the local tag model with Korean: Korean', () async {
      expect(await languagesSent(AppConstants.tagModelLocal, 'Korean'), ['Korean', 'Korean']);
    });

    test('a cloud tag model with Hindi: Hindi', () async {
      expect(await languagesSent('gpt-6-luna', 'Hindi'), ['Hindi', 'Hindi']);
    });
  });
}
