// assets/config/app.json: the shipped file reads with no problem, and a bad
// edit is named and falls back instead of stopping holo (an unknown key, a
// wrong type, a non-https link, an unknown placeholder, phone AI numbers
// that don't fit together).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/config/phone_ai_tuning.dart';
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

    test('phone AI: Android 8 and up, and the calibrated voice match', () {
      final phone = parseAppTuning(_text).phoneAi;
      expect(phone.minAndroidApi, 26);
      expect(phone.besideStoppedRunMax, const Duration(hours: 2));
      expect(phone.voiceMatch, (acceptCosine: 0.62, lookAlikeMargin: 0.1, minSpeakerSeconds: 4.0));
      expect(phone.downloads.quietRetries, 3);
      expect(phone.llm.inputTokens + phone.llm.outputTokens, lessThanOrEqualTo(phone.llm.contextTokens));
    });

    test('an app.json without phoneAi gets the same numbers as the shipped one', () {
      final json = _edited((r) => r.remove('phoneAi'));
      final bare = parseAppTuning(json).phoneAi;
      final shipped = parseAppTuning(_text).phoneAi;
      expect(bare.voiceMatch, shipped.voiceMatch);
      expect(bare.besideStoppedRunMax, shipped.besideStoppedRunMax);
      expect(bare.progressWithSpeakers, shipped.progressWithSpeakers);
      expect(bare.progressWithoutSpeakers, shipped.progressWithoutSpeakers);
      expect(bare.roughNotes, shipped.roughNotes);
      // The per-script token factors (R14) live only in app.json: without
      // the file every script counts the bench's way.
      expect(bare.llm.scriptTokenFactors, isEmpty);
      expect(shipped.llm.scriptTokenFactors, isNotEmpty);
      expect(
        (bare.llm.contextTokens, bare.llm.inputTokens, bare.llm.outputTokens, bare.llm.retagSecondsPerRecording),
        (shipped.llm.contextTokens, shipped.llm.inputTokens, shipped.llm.outputTokens, shipped.llm.retagSecondsPerRecording),
      );
      expect(bare.downloads, shipped.downloads);
      expect(_sliders(bare.advancedSliders), _sliders(shipped.advancedSliders));
    });

    test('phone AI Advanced sliders: each range holds its default, steps divide it, captions rise inside it', () {
      final phone = parseAppTuning(_text).phoneAi;
      final s = phone.advancedSliders;
      for (final (name, r, setting) in [
        ('vadThreshold', s.vadThreshold, phone.voiceDetection.threshold),
        ('minSilenceSeconds', s.minSilenceSeconds, phone.voiceDetection.minSilenceSeconds),
        ('minSpeechSeconds', s.minSpeechSeconds, phone.voiceDetection.minSpeechSeconds),
        ('clusterThreshold', s.clusterThreshold, phone.speakers.clusterThreshold),
      ]) {
        expect(r.min, lessThan(r.max), reason: name);
        expect(r.step, greaterThan(0), reason: name);
        final steps = (r.max - r.min) / r.step;
        expect((steps - steps.round()).abs(), lessThan(1e-6), reason: '$name: step divides the range');
        expect(setting, inInclusiveRange(r.min, r.max), reason: '$name: default inside');
        for (var i = 0; i < r.captionsUpTo.length; i++) {
          expect(r.captionsUpTo[i], inInclusiveRange(r.min, r.max), reason: '$name caption $i');
          if (i > 0) expect(r.captionsUpTo[i], greaterThan(r.captionsUpTo[i - 1]), reason: '$name caption $i');
        }
      }
      // The app has this many caption texts per slider (local_speed_section.dart).
      expect([for (final r in [s.vadThreshold, s.minSilenceSeconds, s.minSpeechSeconds, s.clusterThreshold]) r.captionsUpTo.length],
          [6, 4, 4, 5]);
      expect(_sliders(s), _sliders(defaultAdvancedSliders), reason: 'the shipped file is holo v2\'s sliders');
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

    test('phone AI numbers that don\'t fit together', () {
      final json = _edited((r) {
        final phone = r['phoneAi'] as Map;
        phone['gpu'] = true;
        phone['besideStoppedRunMaxMinutes'] = 'two hours';
        ((phone['progressStages'] as Map)['withSpeakers'] as Map)['speech'] = 0.5;
        (phone['llm'] as Map)['inputTokens'] = 4000;
        (phone['roughNotes'] as Map)['minPoints'] = 12;
        (phone['voiceMatch'] as Map)['acceptCosine'] = 1.2;
      });
      expect(_problems(json), [
        'app.json.phoneAi: unknown key "gpu"',
        'app.json.phoneAi.roughNotes: "maxPoints" must be at least "minPoints"',
        'app.json.phoneAi.llm: "inputTokens" + "outputTokens" must fit in "contextTokens"',
        'app.json.phoneAi: "besideStoppedRunMaxMinutes" must be a whole number of 0 or more, not "two hours"',
        'app.json.phoneAi.progressStages.withSpeakers: the shares must add up to 1, not 1.1',
        'app.json.phoneAi.voiceMatch: "acceptCosine" must be a number from 0.0 to 1.0, not "1.2"',
      ]);
      final phone = parseAppTuning(json).phoneAi;
      expect(phone.progressWithSpeakers.speech, 0.4);
      expect(phone.voiceMatch.acceptCosine, 0.62);
      expect(phone.besideStoppedRunMax, const Duration(hours: 2));
    });

    test('Advanced sliders that don\'t fit fall back, one slider at a time', () {
      final json = _edited((r) {
        final sliders = (r['phoneAi'] as Map)['advancedSliders'] as Map;
        (sliders['vadThreshold'] as Map)['min'] = 0.9;
        (sliders['minSilenceSeconds'] as Map)['step'] = 0.3;
        (sliders['minSpeechSeconds'] as Map)['max'] = 0.2;
        (sliders['clusterThreshold'] as Map)['captionsUpTo'] = [0.5, 0.7, 0.6, 0.8, 0.9];
        sliders['cores'] = {};
      });
      expect(_problems(json), [
        'app.json.phoneAi.advancedSliders: unknown key "cores"',
        'app.json.phoneAi.advancedSliders.vadThreshold: "min" must be under "max"',
        'app.json.phoneAi.advancedSliders.minSilenceSeconds: "step" must be above 0 and divide "max" - "min"',
        'app.json.phoneAi.advancedSliders.minSpeechSeconds: the default 0.25 (voiceDetection.minSpeechSeconds) must be from "min" to "max"',
        'app.json.phoneAi.advancedSliders.clusterThreshold: "captionsUpTo" must rise from "min" to "max"',
      ]);
      expect(_sliders(parseAppTuning(json).phoneAi.advancedSliders), _sliders(defaultAdvancedSliders));

      final fewer = _edited((r) {
        final sliders = (r['phoneAi'] as Map)['advancedSliders'] as Map;
        (sliders['vadThreshold'] as Map)['captionsUpTo'] = [0.4, 0.8];
        (sliders['minSilenceSeconds'] as Map)['captionsUpTo'] = 'short, long';
      });
      expect(_problems(fewer), [
        'app.json.phoneAi.advancedSliders.vadThreshold: "captionsUpTo" must have 6 values, one per caption',
        'app.json.phoneAi.advancedSliders.minSilenceSeconds: "captionsUpTo" must be a list of numbers',
      ]);

      final wider = _edited((r) {
        final sliders = (r['phoneAi'] as Map)['advancedSliders'] as Map;
        sliders['minSilenceSeconds'] = {'min': 0.1, 'max': 2.0, 'step': 0.1, 'captionsUpTo': [0.3, 0.6, 1.0, 2.0]};
      });
      expect(_problems(wider), isEmpty);
      expect(parseAppTuning(wider).phoneAi.advancedSliders.minSilenceSeconds.max, 2.0);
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

/// [s] as plain values, to compare two readings.
List<Object> _sliders(PhoneAdvancedSliders s) => [
      for (final r in [s.vadThreshold, s.minSilenceSeconds, s.minSpeechSeconds, s.clusterThreshold])
        [r.min, r.max, r.step, ...r.captionsUpTo],
    ];
