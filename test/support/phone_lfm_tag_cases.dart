// The LFM2.5 1.2B tag requests pinned by test/phone_lfm_tag_requests_test.dart:
// every tag mode, gist on and off, a language picked or not, a summary
// input and the default or the user's own prompt. Short texts only: a long
// transcript is cut into parts since 1.1.9 (local_long_tags.dart).
import 'package:holo/features/settings/providers/settings_state.dart';

typedef LfmTagCase = ({
  String id,
  String text,
  String? summary,
  List<String>? allowedTags,
  bool allowNew,
  bool withGist,
  String? language,
  String? customPrompt,
});

const _english =
    'Sarah: The beta launch moves to March. Mike: Then we need the budget by Friday. '
    'Sarah: I will send the numbers to Emily today, and we can review them in the meeting.';
const _chinese = 'Daniel：我们下周一开会讨论预算。Lucy：好的，我会准备报告，然后发给大家。我们还要确认新产品的发布时间。';
const _korean = 'Megan: 다음 주 회의에서 예산을 정리합시다. Ben: 네, 제가 보고서를 준비하고 모두에게 보내겠습니다. 출시 날짜도 확인해야 해요.';
const _japanese = 'Emma：来週の会議で予算を決めましょう。Jake：はい、報告書を準備して、みんなに送ります。発売日も確認しないといけません。';
const _summary =
    'Sarah and Mike agree to move the beta launch to March. Action items: Sarah sends the budget to Emily by Friday.';
String _longSummary() =>
    List.generate(400, (i) => 'Point $i: Sarah and Mike review the launch budget again.').join('\n');

const _own = 'Tag this {{transcript}} using only [{{allowed_tags}}]. Reply with a JSON array.';

/// Every case: id → inputs.
List<LfmTagCase> lfmTagCases() {
  final out = <LfmTagCase>[];
  final texts = {'en': _english, 'zh': _chinese, 'ko': _korean, 'ja': _japanese};
  final modes = <String, (List<String>?, bool)>{
    'no_list': (null, true),
    'list_suggest': (const ['meeting', 'budget', 'launch', '预算'], true),
    'list_only': (const ['meeting', 'budget', 'launch', '预算'], false),
  };
  for (final t in texts.entries) {
    for (final m in modes.entries) {
      for (final gist in [false, true]) {
        for (final lang in [null, 'French']) {
          final (allowed, allowNew) = m.value;
          final prompt = allowNew ? SettingsState.defaultTagPromptWithSuggestions : SettingsState.defaultTagPrompt;
          out.add((
            id: '${t.key}/${m.key}/gist ${gist ? 'on' : 'off'}/${lang ?? 'unset'}',
            text: t.value,
            summary: null,
            allowedTags: allowed,
            allowNew: allowNew,
            withGist: gist,
            language: lang,
            customPrompt: prompt,
          ));
        }
      }
    }
  }
  for (final m in modes.entries) {
    final (allowed, allowNew) = m.value;
    out.add((
      id: 'summary/${m.key}/gist on/unset',
      text: _english,
      summary: _summary,
      allowedTags: allowed,
      allowNew: allowNew,
      withGist: true,
      language: null,
      customPrompt: SettingsState.defaultTagPrompt,
    ));
    out.add((
      id: 'long summary/${m.key}/gist on/unset',
      text: _english,
      summary: _longSummary(),
      allowedTags: allowed,
      allowNew: allowNew,
      withGist: true,
      language: null,
      customPrompt: SettingsState.defaultTagPromptWithSuggestions,
    ));
    out.add((
      id: 'own prompt/${m.key}/gist off/unset',
      text: _english,
      summary: null,
      allowedTags: allowed,
      allowNew: allowNew,
      withGist: false,
      language: null,
      customPrompt: _own,
    ));
  }
  return out;
}
