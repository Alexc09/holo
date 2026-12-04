// Speech to text on the phone: the pure parts (turns, speakers, settings,
// thread count), ported from holo v2. Nothing here loads a model.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/features/transcription/services/transcript_turns.dart';
import 'package:holo/core/config/app_tuning.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart';
import 'package:holo/core/local_ai/local_pipeline.dart';

const TurnLimits limits = (
  maxGapSeconds: TranscriptTurns.maxGapSeconds,
  maxTurnSeconds: TranscriptTurns.maxTurnSeconds,
  maxTurnChars: TranscriptTurns.maxTurnChars,
);

AsrSeg seg(double start, double end, String text, {List<String> tokens = const [], List<double> ts = const []}) =>
    AsrSeg(start: start, end: end, text: text, tokens: tokens, timestamps: ts);

void main() {
  group('text joining', () {
    test('no space inside Chinese, a space between English words, none before punctuation', () {
      expect(joinText('我们', '开会'), '我们开会');
      expect(joinText('hello', 'world'), 'hello world');
      expect(joinText('hello', ','), 'hello,');
      expect(joinText('预算', 'OK'), '预算 OK');
      expect(joinAll(['今天', '天气', '很好']), '今天天气很好');
    });

    test('SenseVoice tags are stripped', () {
      expect(cleanAsrText('<|zh|><|NEUTRAL|><|Speech|><|withitn|>你好。'), '你好。');
    });
  });

  group('speaker letters', () {
    test('A to Z, then S27; unknown is A', () {
      expect(speakerLetter(-1), 'A');
      expect(speakerLetter(0), 'A');
      expect(speakerLetter(1), 'B');
      expect(speakerLetter(25), 'Z');
      expect(speakerLetter(26), 'S27');
    });
  });

  group('turns', () {
    test('one speaker\'s pieces join into one turn, CJK without spaces', () {
      final turns = buildTurns(const [
        Piece(0, 0, 2, '我们今天'),
        Piece(0, 2.2, 4, '开会。'),
        Piece(1, 4.1, 6, 'Sounds good.'),
      ], limits);
      expect(turns.map((t) => t.speaker), ['A', 'B']);
      expect(turns.first.text, '我们今天开会。');
      expect(turns.first.start, 0);
      expect(turns.first.end, 4);
    });

    test('a long pause starts a new turn of the same speaker', () {
      final gap = TranscriptTurns.maxGapSeconds + 1;
      final turns = buildTurns([const Piece(0, 0, 1, 'one'), Piece(0, 1 + gap, 2 + gap, 'two')], limits);
      expect(turns, hasLength(2));
    });

    test('a turn never grows past the character limit', () {
      final long = 'x' * (TranscriptTurns.maxTurnChars - 2);
      final turns = buildTurns([Piece(0, 0, 1, long), const Piece(0, 1, 2, 'more words')], limits);
      expect(turns, hasLength(2));
    });
  });

  group('speaker pieces', () {
    test('a VAD piece one speaker covers stays whole', () {
      final pieces = speakerPieces([seg(0, 4, 'Hello there, 42.')], const [DiarSeg(0, 4, 3)]);
      expect(pieces, hasLength(1));
      expect(pieces.single.speaker, 3);
      expect(pieces.single.text, 'Hello there, 42.');
    });

    test('a piece two speakers share is split on token times', () {
      final pieces = speakerPieces(
        [seg(0, 4, 'hi yes', tokens: const ['▁hi', '▁yes'], ts: const [0.5, 3.0])],
        const [DiarSeg(0, 2, 0), DiarSeg(2, 4, 1)],
      );
      expect(pieces.map((p) => p.speaker), [0, 1]);
      expect(pieces.map((p) => p.text.trim()), ['hi', 'yes']);
    });

    // Token times from a real two-speaker clip (X-ASR on the phone). The
    // diarizer's turn change lands inside or just before a sentence's last
    // word; that word used to start the next speaker's turn.
    test("a sentence's last word stays with its speaker before the pause", () {
      final pieces = speakerPieces(
        [
          seg(12, 15, 'the sharing feature. That makes sense.',
              tokens: const [' the', ' sha', 'ring', ' f', 'e', 'at', 'ure', ' .', ' That', ' makes', ' sense', ' .'],
              ts: const [0.3, 0.86, 1.02, 1.22, 1.34, 1.42, 1.54, 1.66, 1.98, 2.26, 2.54, 2.78]),
        ],
        const [DiarSeg(6.6, 13.5, 0), DiarSeg(13.5, 20.75, 1)],
      );
      expect(pieces.map((p) => (p.speaker, p.text)), [
        (0, 'the'),
        (0, 'sharing'),
        (0, 'feature.'),
        (1, 'That makes sense.'),
      ]);
    });

    test('a sentence one speaker covers stays whole, even past the turn change', () {
      final pieces = speakerPieces(
        [
          seg(18.9, 21.5, 'Are we still at four ninety nine a month? Yes.',
              tokens: const [' Are', ' we', ' still', ' at', ' four', ' nine', 'ty', ' nine', ' a', ' mo', 'n', 'th', ' ?', ' Yes', ' .'],
              ts: const [0.1, 0.3, 0.5, 0.76, 0.96, 1.16, 1.32, 1.48, 1.68, 1.8, 1.92, 1.96, 2.04, 2.28, 2.48]),
        ],
        const [DiarSeg(13.5, 20.75, 1), DiarSeg(20.82, 28.82, 0)],
      );
      expect(pieces.map((p) => (p.speaker, p.text)), [
        (1, 'Are we still at four ninety nine a month?'),
        (0, 'Yes.'),
      ]);
    });

    test('without speaker detection every piece is speaker -1 (A)', () {
      final pieces = speakerPieces([seg(0, 1, '你好')], const []);
      expect(pieces.single.speaker, -1);
    });
  });

  group('speaker merge', () {
    test('a speaker with a second of speech joins the main one', () {
      final map = mergeSpeakersTiered(
        seconds: {0: 120, 1: 1},
        centroids: {
          0: [1, 0],
          1: [0, 1],
        },
      );
      expect(map[1], 0);
      expect(map[0], 0);
    });

    test('two speakers who talk a lot with different voices stay apart', () {
      final map = mergeSpeakersTiered(
        seconds: {0: 120, 1: 100},
        centroids: {
          0: [1, 0],
          1: [0, 1],
        },
      );
      expect(map[1], 1);
    });

    test('labels are renumbered in order of first speech', () {
      final out = relabel(const [DiarSeg(5, 6, 7), DiarSeg(0, 1, 4)]);
      expect(out.map((d) => d.speaker), [0, 1]);
      expect(out.first.start, 0);
    });
  });

  group('localTranscript', () {
    test('speakers on: turns get letters, full text joins them', () {
      final r = localTranscript(
        [seg(0, 2, '你好。'), seg(2.5, 4, 'Hi.')],
        limits: limits,
        diar: const [DiarSeg(0, 2, 0), DiarSeg(2.5, 4, 1)],
        mergeSpeakers: false,
      );
      expect(r.segments.map((s) => s.speaker), ['A', 'B']);
      expect(r.fullText, '你好。 Hi.');
    });

    test('speakers off or failed (no diar): one speaker, transcript kept', () {
      final r = localTranscript([seg(0, 2, '你好。'), seg(2.5, 4, '再见。')], limits: limits);
      expect(r.segments.map((s) => s.speaker).toSet(), {'A'});
      expect(r.fullText, '你好。再见。');
    });
  });

  group('LocalAiSettings', () {
    test('defaults are the bench\'s', () {
      const s = LocalAiSettings();
      expect(s.threads, LocalAiSettings.autoThreads);
      expect(s.asrModel, LocalAsrModel.xasr);
      expect(s.speakersOn, isTrue);
      expect(s.vadThreshold, 0.5);
      expect(s.minSilence, 0.5);
      expect(s.minSpeech, 0.25);
      expect(s.clusterThreshold, 0.8);
      expect(s.speakerShift, 0.5);
    });

    test('JSON round trip; bad fields fall back one by one', () {
      final s = const LocalAiSettings().copyWith(threads: 3, asrModel: LocalAsrModel.senseVoice, speakersOn: false);
      expect(LocalAiSettings.fromJson(s.toJson()), s);
      final bad = LocalAiSettings.fromJson({'threads': 'many', 'asrModel': 'whisper', 'minSpeech': 0.4});
      expect(bad.threads, 0);
      expect(bad.asrModel, LocalAsrModel.xasr);
      expect(bad.minSpeech, 0.4);
    });

    test('Advanced: back to the defaults keeps the rest; an untouched value is read from app.json', () {
      final moved = const LocalAiSettings(threads: 3).copyWith(
          vadThreshold: 0.7, minSilence: 1.2, minSpeech: 0.4, clusterThreshold: 0.6, speakerShift: 0.1);
      expect(moved.advancedAtDefaults, isFalse);
      final reset = moved.withAdvancedDefaults();
      expect((reset.vadThreshold, reset.minSilence, reset.minSpeech, reset.clusterThreshold, reset.speakerShift),
          (0.5, 0.5, 0.25, 0.8, 0.5));
      expect(reset.threads, 3, reason: 'only Advanced resets');
      expect(reset.advancedAtDefaults, isTrue);
      // Saved without the Advanced values, so a new app.json default reaches this phone.
      expect(reset.toJson().keys, isNot(contains('vadThreshold')));
      expect(moved.toJson()['vadThreshold'], 0.7);
      expect(LocalAiSettings.speakerShiftThorough, appTuning.phoneAi.speakers.shiftThorough);
    });

    test('saved and loaded through SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      await const LocalAiSettings(speakersOn: false).save();
      expect((await LocalAiSettings.load()).speakersOn, isFalse);
      SharedPreferences.setMockInitialValues({PrefKeys.localAiSettings: 'not json'});
      expect(await LocalAiSettings.load(), const LocalAiSettings());
    });
  });

  group('threads', () {
    test('fast cores: those above the slowest cluster', () {
      // S23 Ultra: 3 × 2.0 GHz, 4 × 2.8 GHz, 1 × 3.36 GHz.
      expect(fastCoreCount([2016000, 2016000, 2016000, 2803200, 2803200, 2803200, 2803200, 3360000]), 5);
      expect(fastCoreCount([1800000, 1800000, 1800000, 1800000]), 4);
      expect(fastCoreCount([]), isNull);
    });

    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('cpu'));
    tearDown(() => root.deleteSync(recursive: true));

    void core(int i, int khz) {
      final f = File('${root.path}/cpu$i/cpufreq/cpuinfo_max_freq')..createSync(recursive: true);
      f.writeAsStringSync('$khz\n');
    }

    test('Auto = min(4, fast cores) read from cpufreq', () async {
      for (var i = 0; i < 6; i++) {
        core(i, 1800000);
      }
      core(6, 2400000);
      core(7, 3000000);
      expect(await const LocalAiSettings().resolveThreads(cpuRoot: root.path, cores: 8), 2);
    });

    test('Auto with unreadable frequencies = min(4, all cores)', () async {
      expect(await const LocalAiSettings().resolveThreads(cpuRoot: root.path, cores: 8), 4);
      expect(await const LocalAiSettings().resolveThreads(cpuRoot: root.path, cores: 2), 2);
    });

    test('a fixed count is kept, at most the core count', () async {
      expect(await const LocalAiSettings(threads: 6).resolveThreads(cpuRoot: root.path, cores: 8), 6);
      expect(await const LocalAiSettings(threads: 12).resolveThreads(cpuRoot: root.path, cores: 8), 8);
    });
  });
}
