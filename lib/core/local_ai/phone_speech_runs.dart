// The phone speech runs of this process that a Stop left behind. The speech
// engine can't always be interrupted (speaker detection is one native call),
// so a stopped job ends for the user at once and its run winds down unseen.
// Meanwhile it still takes memory and the fast cores, and needs its files:
// this keeps count of both.
import 'dart:async';

import '../config/app_tuning.dart';

class PhoneSpeechRuns {
  /// The one the app uses. A swappable default for tests.
  static PhoneSpeechRuns instance = PhoneSpeechRuns();

  /// Stopped runs that may still wind down when a new transcription starts:
  /// Transcribe right after a Stop starts at once, and Stop and Transcribe
  /// tapped over and over never pile up more runs than this.
  static const maxBesideNewRun = 1;

  final _filePrefixes = <String>{};

  /// The stopped runs, each with its recording's length (null: not known).
  final _windingDown = <Future<void>, Duration?>{};

  /// A run's files (names starting with [prefix]) are in use, from its start
  /// until [releaseFiles]: also after a Stop, when its engine still reads
  /// them and must see its stop flag.
  void holdFiles(String prefix) => _filePrefixes.add(prefix);
  void releaseFiles(String prefix) => _filePrefixes.remove(prefix);
  bool holdsFile(String name) => _filePrefixes.any(name.startsWith);

  /// A Stop left [run], of a recording [length] long, behind; it counts
  /// until it ends, however it ends.
  void windDown(Future<void> run, {Duration? length}) {
    late final Future<void> ended;
    ended = run
        .then<void>((_) {}, onError: (Object _) {
          // Nobody waits for a stopped run's outcome, a failure included.
        })
        .whenComplete(() => _windingDown.remove(ended));
    _windingDown[ended] = length;
  }

  bool get isWindingDown => _windingDown.isNotEmpty;

  /// Waits until no stopped run is left.
  Future<void> waitForWindDown() => _waitWhile(() => isWindingDown);

  /// Whether a new run of a recording [length] long must wait for a stopped
  /// one: more than [maxBesideNewRun] are left, or the recordings together
  /// are too long to keep both in memory (app.json
  /// `phoneAi.besideStoppedRunMaxMinutes`; a length not known counts as too
  /// long).
  bool mustWait(Duration? length) {
    if (!isWindingDown) return false;
    if (_windingDown.length > maxBesideNewRun || length == null) return true;
    var together = length;
    for (final stopped in _windingDown.values) {
      if (stopped == null) return true;
      together += stopped;
    }
    return together > appTuning.phoneAi.besideStoppedRunMax;
  }

  /// Waits until a run of a recording [length] long may start.
  Future<void> waitForRoom(Duration? length) => _waitWhile(() => mustWait(length));

  Future<void> _waitWhile(bool Function() isBusy) async {
    while (isBusy()) {
      await Future.any(_windingDown.keys);
    }
  }
}
