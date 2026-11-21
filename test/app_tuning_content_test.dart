// assets/config/app.json: the shipped file reads with no problem, and a bad
// edit is named and falls back instead of stopping holo (an unknown key, a
// wrong type, a non-https link, an unknown placeholder, phone AI numbers
// that don't fit together).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/features/recording/services/audio_recorder_service.dart';

final _text = File(appAsset).readAsStringSync();

List<String> _problems(String json) {
  final out = <String>[];
  parseAppTuning(json, problem: out.add);
  return out;
}

String _edited(void Function(Map<String, dynamic> root) edit) {
  final root = jsonDecode(_text) as Map<String, dynamic>;
  edit(root);
  return jsonEncode(root);
}

void main() {
  group('the shipped file', () {
    test('reads with no problem', () => expect(_problems(_text), isEmpty));

    test('has a format for every recording quality, and no other', () {
      expect(parseAppTuning(_text).recordingQualities.keys.toSet(), {for (final q in RecordingQuality.values) q.id});
    });

    test('every link is https (the report address is an email)', () {
      final tuning = parseAppTuning(_text);
      for (final name in appLinkNames.where((n) => n != 'aiReportEmail')) {
        expect(tuning.link(name), startsWith('https://'), reason: name);
      }
      expect(tuning.link('aiReportEmail'), contains('@'));
    });

    test('the FFmpeg texts have every placeholder filled', () {
      final tuning = parseAppTuning(_text);
      for (final t in [tuning.ffmpegAboutNotice, tuning.ffmpegLicence]) {
        expect(t, isNot(contains('{{')));
        expect(t, contains('https://ffmpeg.org'));
      }
    });

    test('phone AI: Android 8 and up, and the calibrated voice match (P2a, debedf0)', () {
      final phone = parseAppTuning(_text).phoneAi;
      expect(phone.minAndroidApi, 26);
      expect(phone.voiceMatch, (acceptCosine: 0.62, lookAlikeMargin: 0.1, minSpeakerSeconds: 4.0));
      expect(phone.downloads.quietRetries, 3);
      expect(phone.llm.inputTokens + phone.llm.outputTokens, lessThanOrEqualTo(phone.llm.contextTokens));
    });

    test('an app.json without phoneAi gets the same numbers as the shipped one', () {
      final json = _edited((r) => r.remove('phoneAi'));
      final bare = parseAppTuning(json).phoneAi;
      final shipped = parseAppTuning(_text).phoneAi;
      expect(bare.voiceMatch, shipped.voiceMatch);
      expect(bare.progressWithSpeakers, shipped.progressWithSpeakers);
      expect(bare.progressWithoutSpeakers, shipped.progressWithoutSpeakers);
      expect(bare.roughNotes, shipped.roughNotes);
      expect(bare.llm, shipped.llm);
      expect(bare.downloads, shipped.downloads);
    });
  });

  group('a bad edit is named and falls back', () {
    test('an unknown key', () {
      final json = _edited((r) {
        r['theme'] = 'dark';
        (r['storage'] as Map)['lowGB'] = 1;
      });
      expect(_problems(json), ['app.json: unknown key "theme"', 'app.json.storage: unknown key "lowGB"']);
    });

    test('a wrong type or a value out of range', () {
      final json = _edited((r) {
        (r['transcription'] as Map)['jobsAtOnce'] = '2';
        (r['voiceMatching'] as Map)['nameShare'] = 1.5;
        ((r['recording'] as Map)['voiceTake'] as Map)['bitRate'] = 96.5;
      });
      expect(_problems(json), [
        'app.json.recording.voiceTake: "bitRate" must be a whole number of 8000 or more, not "96.5"',
        'app.json.transcription: "jobsAtOnce" must be a whole number of 1 or more, not "2"',
        'app.json.voiceMatching: "nameShare" must be a number from 0.0 to 1.0, not "1.5"',
      ]);
      final tuning = parseAppTuning(json);
      expect(tuning.transcriptionJobsAtOnce, 1);
      expect(tuning.voiceTake.bitRate, 64000);
    });

    test('a non-https link, a bad email and an unknown placeholder', () {
      final json = _edited((r) {
        (r['links'] as Map)['ffmpegHome'] = 'http://ffmpeg.org';
        (r['links'] as Map)['aiReportEmail'] = 'report at useholo';
        (r['ffmpeg'] as Map)['aboutNotice'] = 'Includes FFmpeg ({{ffmpegHomepage}}).';
      });
      expect(_problems(json), [
        'app.json.links: "aiReportEmail" must be an email address, not "report at useholo"',
        'app.json.links: "ffmpegHome" must be an https:// address, not "http://ffmpeg.org"',
        'app.json.ffmpeg: unknown placeholder "{{ffmpegHomepage}}" in "aboutNotice"',
      ]);
    });

    test('phone AI numbers that don\'t fit together', () {
      final json = _edited((r) {
        final phone = r['phoneAi'] as Map;
        phone['gpu'] = true;
        ((phone['progressStages'] as Map)['withSpeakers'] as Map)['speech'] = 0.5;
        (phone['llm'] as Map)['inputTokens'] = 4000;
        (phone['roughNotes'] as Map)['minPoints'] = 12;
        (phone['voiceMatch'] as Map)['acceptCosine'] = 1.2;
      });
      expect(_problems(json), [
        'app.json.phoneAi: unknown key "gpu"',
        'app.json.phoneAi.roughNotes: "maxPoints" must be at least "minPoints"',
        'app.json.phoneAi.llm: "inputTokens" + "outputTokens" must fit in "contextTokens"',
        'app.json.phoneAi.progressStages.withSpeakers: the shares must add up to 1, not 1.1',
        'app.json.phoneAi.voiceMatch: "acceptCosine" must be a number from 0.0 to 1.0, not "1.2"',
      ]);
      final phone = parseAppTuning(json).phoneAi;
      expect(phone.progressWithSpeakers.speech, 0.4);
      expect(phone.voiceMatch.acceptCosine, 0.62);
    });

    test('a file that is not a JSON object keeps the values as they were', () {
      final before = appTuning;
      readAppTuning('"text"');
      readAppTuning('{');
      expect(identical(appTuning, before), isTrue);
      expect(appTuning.link('aiReportEmail'), 'report@useholo.app');
    });
  });
}
