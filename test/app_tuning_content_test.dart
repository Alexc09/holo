// assets/config/app.json: the shipped file reads with no problem, and a bad
// edit is named and falls back instead of stopping holo (an unknown key, a
// wrong type, a non-https link, an unknown placeholder).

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

    test('Ask across recordings leaves room for a transcript in the default input limit', () {
      final ask = parseAppTuning(_text).ask;
      expect(ask.defaultMaxInputTokens, greaterThan(ask.promptReserveTokens + ask.answerReserveTokens));
      expect(ask.answerReserveTokens, greaterThanOrEqualTo(parseAppTuning(_text).anthropicStreamMaxTokens),
          reason: 'a streamed Claude answer shares the window');
    });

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

    test('Ask across recordings: a wrong type, or a default input limit inside the reserves, falls back', () {
      final json = _edited((r) {
        final ask = r['askAcrossRecordings'] as Map;
        ask['maxPicks'] = 0;
        ask['defaultMaxInputTokens'] = 50000;
        ask['maxPickTokens'] = 60000;
      });
      expect(_problems(json), [
        'app.json.askAcrossRecordings: "defaultMaxInputTokens" must be more than "promptReserveTokens" + "answerReserveTokens"',
        'app.json.askAcrossRecordings: "readAllUnderTokens" must be at most "maxPickTokens"',
        'app.json.askAcrossRecordings: "maxPicks" must be a whole number of 1 or more, not "0"',
      ]);
      final ask = parseAppTuning(json).ask;
      expect((ask.maxPicks, ask.defaultMaxInputTokens, ask.promptReserveTokens, ask.answerReserveTokens), (5, 128000, 20000, 65536));
      expect((ask.readAllUnderTokens, ask.maxPickTokens), (80000, 200000));
      expect(parseAppTuning(_edited((r) => r.remove('askAcrossRecordings'))).ask, parseAppTuning(_text).ask,
          reason: 'without the object: the shipped numbers');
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

    test('a file that is not a JSON object keeps the values as they were', () {
      final before = appTuning;
      readAppTuning('"text"');
      readAppTuning('{');
      expect(identical(appTuning, before), isTrue);
      expect(appTuning.link('aiReportEmail'), 'report@useholo.app');
    });
  });
}
