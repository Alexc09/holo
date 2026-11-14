// Demo data for the landing page's emulator recordings (useholo.app): the
// store shots' week (test/screens/fixtures.dart) as a real holo.sqlite, to
// push into the app on an emulator. Every row is finished (no job the app
// would pick up and run), audio paths point at the app's own folder as
// `landing-<id>.m4a`, and the first recording's chat is empty (the questions
// are asked for real on the emulator). Writes `$HOLO_SEED_OUT/holo.sqlite`
// and `$HOLO_SEED_OUT/durations.txt` (`<id> <seconds>`, one per line, for the
// silent audio files). Render-only; skipped unless HOLO_SCREENS is set.
//
// Run in the emulator's time zone (dates are relative to today):
//   TZ=Asia/Singapore flutter test --tags screens --dart-define=HOLO_SCREENS=1 \
//     --dart-define=HOLO_SEED_OUT=/abs/dir test/store/landing_emulator_seed_test.dart
// Add --dart-define=HOLO_SEED_BUDGET=true to write only the three #budget
// recordings of the Ask-across reel (landing_reels_test `_budget`) instead,
// to copy into the week's database for the Ask-across clip.
@Tags(['screens'])
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/database/app_database.dart';

import '../screens/fixtures.dart';
import '../screens/harness.dart';

const _out = String.fromEnvironment('HOLO_SEED_OUT');
const _budgetOnly = bool.fromEnvironment('HOLO_SEED_BUDGET');

/// The app's audio folder (getApplicationDocumentsDirectory()/holo).
const _audioDir = '/data/user/0/com.holo.assistant/app_flutter/holo';

/// Rows the store's Home leaves out (see store_shots_test `_calmWeek`), and
/// the one still transcribing there.
const _dropped = {'r-transcribing', 'r6', 'r8', 'r3'};

void main() {
  test('landing emulator seed', skip: !screensEnabled || _out.isEmpty, () async {
    final week = demoScenario('week');
    final set = _budgetOnly
        ? DemoSet(recordings: _budget(), usage: const [], folders: const ['Default', 'Work'])
        : DemoSet(
            recordings: week.recordings.where((r) => !_dropped.contains(r.id)).toList(),
            usage: week.usage,
            folders: week.folders,
          );
    final file = File('$_out/holo.sqlite');
    await file.parent.create(recursive: true);
    if (file.existsSync()) throw StateError('${file.path} exists; move it away first');
    final db = AppDatabase.forTesting(NativeDatabase(file));
    await seedDatabase(db, set);
    await db.customStatement("UPDATE recordings SET audio_file_path = '$_audioDir/landing-' || id || '.m4a'");
    await db.customStatement("DELETE FROM chat_messages WHERE recording_id = 'r1'");
    await db.close();
    await File('$_out/durations.txt').writeAsString([for (final r in set.recordings) '${r.id} ${r.duration}'].join('\n'));
  });
}

/// The three #budget recordings of the store's "09-ask-across" scene (as in
/// landing_reels_test `_budget`), with no summary: the clip makes them live.
List<DemoRec> _budget() => [
      DemoRec(
        id: 'b1',
        title: 'Q1 budget review',
        folder: 'Work',
        createdAt: at(2, 10, 0),
        duration: 1080,
        status: 'transcribed',
        tags: ['budget', 'meeting'],
        speakers: const [DemoSpeaker('s1', 'Jake'), DemoSpeaker('s2', 'Megan')],
        segments: [
          DemoSeg('s1', 0, 6, "Let's lock the Q1 budget today, so nobody has to guess."),
          DemoSeg('s2', 42, 50, "I'd keep the total at forty-eight thousand dollars."),
          DemoSeg('s1', 70, 78, 'Fine, as long as six thousand moves from events to paid ads.'),
          DemoSeg('s2', 91, 97, 'Deal. Forty-eight thousand in total, and six thousand moves to ads.'),
        ],
      ),
      DemoRec(
        id: 'b2',
        title: 'Marketing plan sync',
        folder: 'Work',
        createdAt: at(1, 14, 30),
        duration: 900,
        status: 'transcribed',
        tags: ['budget'],
        speakers: const [DemoSpeaker('s1', 'Chris'), DemoSpeaker('s2', 'Megan')],
        segments: [
          DemoSeg('s1', 0, 6, 'Paid ads brought in more sign-ups than the trade shows did.'),
          DemoSeg('s2', 8, 15, 'Then we skip the spring trade show and keep that money for ads.'),
        ],
      ),
      DemoRec(
        id: 'b3',
        title: 'Call with Brightline Studio',
        folder: 'Work',
        createdAt: at(4, 16, 0),
        duration: 1500,
        status: 'transcribed',
        tags: ['budget'],
        speakers: const [DemoSpeaker('s1', 'Lisa'), DemoSpeaker('s2', 'Jake')],
        segments: [
          DemoSeg('s1', 0, 5, 'Our retainer would be three thousand dollars a month.'),
          DemoSeg('s2', 245, 252, 'We can do twenty-five hundred a month, capped, for the first quarter.'),
          DemoSeg('s1', 254, 257, 'Twenty-five hundred works for us.'),
        ],
      ),
    ];
