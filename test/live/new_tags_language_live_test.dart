// Live check (2026-11-25): new tags follow Settings › Language for AI notes,
// tags from the user's list stay as written, and list-only mode adds no new
// tags. Through holo's own TagService with the user's example: the list
// [meeting, 待办, event planning], an English recording, Korean picked.
// Keys from .env (never printed):
//   flutter test --no-pub --tags live --dart-define=HOLO_LIVE=1 test/live/new_tags_language_live_test.dart
// Without HOLO_LIVE or a key it skips. Under a cent.
@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/provider_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/transcription/services/tag_service.dart';

import '../support/platform_mocks.dart';
import 'live_kit.dart';

final _env = readLiveEnv();

void _say(String s) {
  // ignore: avoid_print
  print('[live] ${redactKeys(s, _env)}');
}

String? _skip(String envName) {
  if (!liveEnabled) return 'live API tests are opt-in: --dart-define=HOLO_LIVE=1';
  if ((_env[envName] ?? '').isEmpty) return '$envName missing from .env';
  return null;
}

const _list = ['meeting', '待办', 'event planning'];
const _transcript = 'Sarah: So we are booking the venue for the company dinner.\n'
    'Mike: Yes, the Marina Bay Sands banquet hall is confirmed for June 15.\n'
    'Sarah: Great. I will send the deposit on Monday and share the seating plan.\n'
    'Mike: I will check the menu with the caterer this week.';

final _hangul = RegExp(r'[가-힣]');

void main() {
  setUp(mockStorage);

  test('suggestions on, Korean: list tags as written, new tags and the gist in Korean', () async {
    final r = await TagService().generateTags(_transcript,
        model: AppConstants.openAiTextModel,
        keys: ProviderKeys(openai: _env['OPENAI_API_KEY']),
        allowedTags: _list,
        allowAiSuggestedTags: true,
        withGist: true,
        language: 'Korean');
    _say('tags ${r.tags} · gist "${r.gist}"');
    final fromList = r.tags.where(_list.contains).toList();
    final newTags = r.tags.where((t) => !_list.contains(t)).toList();
    _say('from the list $fromList · new $newTags');
    expect(newTags.every(_hangul.hasMatch), isTrue, reason: 'every new tag in Korean');
    expect(r.gist, isNotNull);
    expect(_hangul.hasMatch(r.gist!), isTrue, reason: 'the gist in Korean');
  }, skip: _skip('OPENAI_API_KEY'), timeout: const Timeout(Duration(minutes: 2)));

  test('no tag list, Korean: every tag is new, so every tag in Korean', () async {
    final r = await TagService().generateTags(_transcript,
        model: AppConstants.openAiTextModel,
        keys: ProviderKeys(openai: _env['OPENAI_API_KEY']),
        withGist: true,
        language: 'Korean');
    _say('tags ${r.tags} · gist "${r.gist}"');
    expect(r.tags, isNotEmpty);
    expect(r.tags.every(_hangul.hasMatch), isTrue);
  }, skip: _skip('OPENAI_API_KEY'), timeout: const Timeout(Duration(minutes: 2)));

  test('suggestions on, a list that doesn\'t fit, Korean: the new tags in Korean', () async {
    final r = await TagService().generateTags(_transcript,
        model: AppConstants.openAiTextModel,
        keys: ProviderKeys(openai: _env['OPENAI_API_KEY']),
        allowedTags: const ['dentist', '健身'],
        allowAiSuggestedTags: true,
        withGist: true,
        language: 'Korean');
    _say('tags ${r.tags} · gist "${r.gist}"');
    final newTags = r.tags.where((t) => !const ['dentist', '健身'].contains(t)).toList();
    expect(newTags, isNotEmpty);
    expect(newTags.every(_hangul.hasMatch), isTrue);
  }, skip: _skip('OPENAI_API_KEY'), timeout: const Timeout(Duration(minutes: 2)));

  test('list only, Korean: only tags from the list, as written', () async {
    final r = await TagService().generateTags(_transcript,
        model: AppConstants.openAiTextModel,
        keys: ProviderKeys(openai: _env['OPENAI_API_KEY']),
        allowedTags: _list,
        withGist: true,
        language: 'Korean');
    _say('tags ${r.tags} · gist "${r.gist}"');
    expect(r.tags.every(_list.contains), isTrue);
  }, skip: _skip('OPENAI_API_KEY'), timeout: const Timeout(Duration(minutes: 2)));
}
