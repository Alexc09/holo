// A restored settings file's local Tags and gists and Summaries picks
// (Qwen's and LFM's) restore as saved, then follow this phone's Where AI
// runs: Both keeps them (no question was asked, so nothing moves), On this
// phone keeps them, In the cloud moves them back to the cloud picks (the
// mode never widens by itself).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/utils/constants.dart';
import 'package:holo/features/backup/services/settings_transfer.dart';
import 'package:holo/features/local_ai/services/local_ai.dart';

import 'support/phone_ai_fakes.dart';
import 'support/platform_mocks.dart';

const _picks = [
  (tags: AppConstants.tagModelQwen, summary: AppConstants.roughNotesModelQwen),
  (tags: AppConstants.tagModelLocal, summary: AppConstants.roughNotesModelLocal),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  PhoneAi.use();

  for (final pick in _picks) {
    group('a file with ${pick.tags} / ${pick.summary}', () {
      Future<SharedPreferences> restore(String place) async {
        mockStorage(prefs: {
          PrefKeys.aiPlace: place,
          PrefKeys.defaultTagModel: AppConstants.defaultTagModel,
          PrefKeys.defaultSummaryModel: AppConstants.defaultSummaryModel,
        });
        await SettingsTransfer().applySettingsMap({
          'version': 1,
          'default_tag_model': pick.tags,
          'default_summary_model': pick.summary,
        });
        return SharedPreferences.getInstance();
      }

      test('Both: both local picks restore as saved', () async {
        final prefs = await restore('both');
        expect(prefs.getString(PrefKeys.defaultTagModel), pick.tags);
        expect(prefs.getString(PrefKeys.defaultSummaryModel), pick.summary);
        expect(prefs.getString(PrefKeys.aiPlace), 'both');
      });

      test('On this phone: both local picks restore as saved', () async {
        final prefs = await restore('phone');
        expect(prefs.getString(PrefKeys.defaultTagModel), pick.tags);
        expect(prefs.getString(PrefKeys.defaultSummaryModel), pick.summary);
        expect(prefs.getString(PrefKeys.aiPlace), 'phone');
      });

      test('In the cloud: the picks go back to cloud models, the mode stays', () async {
        final prefs = await restore('cloud');
        expect(isLocalTagModel(prefs.getString(PrefKeys.defaultTagModel)), isFalse);
        expect(isLocalSummaryModel(prefs.getString(PrefKeys.defaultSummaryModel)), isFalse);
        expect(prefs.getString(PrefKeys.aiPlace), 'cloud');
      });
    });
  }

  test('a local tags id in the Summaries pick is not a summary model: it is remapped', () async {
    mockStorage(prefs: {PrefKeys.aiPlace: 'both'});
    await SettingsTransfer().applySettingsMap({'version': 1, 'default_summary_model': AppConstants.tagModelQwen});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PrefKeys.defaultSummaryModel), isNot(AppConstants.tagModelQwen));
  });
}
