// Notes on a recording about phone AI (1.1.8, from holo v2): tags skipped
// for a missing tags model, little or no speech heard (also a language the
// phone's models don't know, written as made-up English), kept per
// recording across a restart; which phone speech model made a transcript.
// No model runs.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:holo/core/config/pref_keys.dart';
import 'package:holo/core/local_ai/local_ai_settings.dart' show LocalAsrModel;
import 'package:holo/features/local_ai/providers/local_notes.dart';

// Real X-ASR output on the emulator for public text-to-speech clips (macOS
// `say`): a Mandarin-English call between two voices, the same call read by
// two Mandarin voices, and a French clip X-ASR writes as made-up English.
const _clipEnZh = [
      "Hi Emily, thanks for joining the call this morning. Do you have a few minutes to plan the team outside? Jake, I looked at three places last week and the one near the lake was my favorite.",
      "How many people can it hold and what does it cost per night? Hold about twenty people. The price is two hundred dollars per room, including breakfast. 好的， 那我们下个月十五号出发， 怎么样？所以， 不过我们要先问一下要交的时间。 Right. Can you send a short survey to the whole team today? Yes, I will send it after lunch and ask everyone to reply by Friday. 还有交通的问题， 我们是开车去还是坐火车？我觉得坐火车比较方便， 就各两个小时就到了。 That sounds good to me. The train also lets people work on the way. Exactly. I will check the schedule and book a group ticket if the price is fair. For the agenda, I would like one morning for planning and one afternoon for something fun.",
      "We could do a short hike on the first day of the cooking class on the second. 这个声音不错， 大家应该会喜欢。那我今天下午就把计划写好， 发给你看看。 Perfect. One more thing. Please ask Ryan if he can help with the budget. We'll do. I think the total will be around five thousand dollars. Okay, let us meet again on Thursday attend to make the final decision. Sounds good. On thursday, jay.",
    ];
const _clipMandarinVoices = [
      "So you have a mess talk like I was.",
      "Sure, Jake, I looked at three places last week and the one near the lake was my favorite.",
      "Oh myster.",
      "It holds about twenty people. The price is two hundred dollars per room, including breakfast.",
      "好的， 那我们下个月十五号出发， 怎么样？",
      "可以， 不过我们要先问一下大家的时间。",
      "I use the show, I'm sorry.",
      "Yes, I will send it after lunch and ask everyone to reply by Friday.",
      "还有交通的问题， 我们是开车去还是坐火车？",
      "我觉得坐火车比较方便，大概两个",
      "小时就到了。",
      "Talk man.",
      "Exactly, I will check the schedule and book a group ticket if the price is fair.",
      "For a warning for planning on the afternoon for so much.",
      "We could do a short hike on the first day and the cooking class on the second.",
      "这个录音不错， 大家应该会喜欢。",
      "那我今天下午就把计划写好， 发给你看看。",
      "我的我三不。",
      "We'll do. I think the total will be around five thousand dollars.",
      "我靠， 我的。",
      "Sounds good. Talk to you on Thursday, Jake.",
    ];
const _clipFrench = [
      "Bonjourse, enjour duis nouse lens parle du proge de lauvell bibliote, du boujail du queland driller de travell La premier fas que monsau prainton, no de von joisiere lantre price a vent lens du moi e pres leument pour le Merci de monvoyevou question parcorielle von von rodu je vous souret tune trebon Journe",
    ];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('little or no speech: empty, or under a character per 2 s of 10 s or more', () {
    expect(localSpeechSparse(const [], 60000), isTrue);
    expect(localSpeechSparse(const ['  ', ''], 3000), isTrue);
    expect(localSpeechSparse(const ['嗯'], 60000), isTrue); // 1 char in a minute
    expect(localSpeechSparse(const ['好的'], 4000), isFalse); // short clip, some text
    expect(localSpeechSparse(['我们下周一开会讨论预算和发布时间'], 20000), isFalse);
    expect(localSpeechSparse(['Okay, let us move the launch to March.'], 30000), isFalse);
  });

  test('notes are kept per recording and survive a restart', () async {
    final a = LocalNotesNotifier();
    await a.set('r1', LocalNote.tagsSkipped, true);
    await a.set('r1', LocalNote.littleSpeech, true);
    await a.set('r2', LocalNote.littleSpeech, true);
    await a.set('r2', LocalNote.littleSpeech, false);
    expect(a.state, {
      'r1': {LocalNote.tagsSkipped, LocalNote.littleSpeech},
    });
    final raw = (await SharedPreferences.getInstance()).getString(PrefKeys.localRecordingNotes)!;
    expect(jsonDecode(raw), {
      'r1': ['tagsSkipped', 'littleSpeech'],
    });
    final b = LocalNotesNotifier();
    await b.set('r3', LocalNote.tagsSkipped, false); // waits for the load
    expect(b.state['r1'], {LocalNote.tagsSkipped, LocalNote.littleSpeech});
    await b.clear('r1');
    expect(b.state, isEmpty);
    a.dispose();
    b.dispose();
  });

  test('Re-tag all skips recordings whose speech the phone missed', () async {
    final n = LocalNotesNotifier();
    await n.set('heard', LocalNote.tagsSkipped, true);
    await n.set('missed', LocalNote.littleSpeech, true);
    expect(await n.missedSpeechIds(), {'missed'});
    n.dispose();
  });

  test('which phone speech model made a transcript: kept across a restart, cleared with null', () async {
    final a = LocalSpeechModelsNotifier();
    await a.set('r1', LocalAsrModel.values.first);
    await a.set('r2', LocalAsrModel.values.last);
    await a.set('r2', null);
    expect(a.state, {'r1': LocalAsrModel.values.first});
    final b = LocalSpeechModelsNotifier();
    await b.set('r3', null); // waits for the load
    expect(b.state, {'r1': LocalAsrModel.values.first});
    a.dispose();
    b.dispose();
  });

  group('a language the phone doesn\'t know', () {
    test('French written as made-up English: the card shows', () {
      expect(localSpeechSparse(_clipFrench, 21838), isFalse, reason: 'plenty of text: the old rule missed it');
      expect(localSpeechMissed(_clipFrench, 21838), isTrue);
    });

    test('the Mandarin-English clips: no card', () {
      expect(localSpeechMissed(_clipEnZh, 110879), isFalse);
      expect(localSpeechMissed(_clipMandarinVoices, 118420), isFalse);
    });

    test('Mandarin with a few English names and terms: no card', () {
      expect(
        localSpeechMissed(const [
          '我们下周跟 Emily 和 Jake 开会，讨论 Q3 的 budget，然后 Ryan 会把 roadmap 发给大家。',
          '那个 Kubernetes cluster 的问题，Tyler 说周五之前可以搞定，我们再看一下 Grafana 的 dashboard。',
        ], 30000),
        isFalse,
      );
    });

    test('English full of names and jargon still counts as English', () {
      expect(
        localSpeechMissed(const [
          'Okay so Brittany and Tyler pushed the Kubernetes config to staging, and the Grafana dashboard shows '
              'the p99 latency at 450 ms. Can you ping Jake about the Terraform plan before the 3 pm standup?',
        ], 30000),
        isFalse,
      );
    });

    test('short clips and short garble never show it; the old empty rule still does', () {
      expect(localSpeechMissed([_clipFrench.first], 9000), isFalse, reason: 'under 10 s');
      expect(localSpeechMissed(const ['Bonjourse enjour duis nouse lens parle du proge'], 30000), isFalse,
          reason: 'under 20 words');
      expect(localSpeechMissed(const [], 60000), isTrue);
      expect(localSpeechMissed(const ['嗯'], 60000), isTrue);
    });

    test('word share: numbers, one- and two-letter words and possessives count as known', () {
      expect(commonEnglishShare(const ['42', 'OK', 'team\'s', 'house', 'zzyzx']), 0.8);
      expect(commonEnglishShare(const []), 1);
    });
  });
}
