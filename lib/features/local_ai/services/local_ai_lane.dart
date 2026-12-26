// One phone AI job at a time. Speech to text (sherpa-onnx) and the language
// model (LiteRT-LM) each want most of the phone's memory and fast cores, so
// they never run together: every phone job waits its turn in this one line,
// oldest first. Phone LLM calls go through it too: main.dart hands
// [LocalAiLane.run] of [LocalAiLane.instance] to the core LocalLlm (core
// can't import features). A stopped transcription leaves the line at once
// while its engine winds down: PhoneSpeechRuns says who waits for that.
import 'dart:async';

/// The line phone jobs wait in ([run]).
class LocalAiLane {
  LocalAiLane();

  /// The one line the app uses. A swappable default for tests:
  /// `LocalAiLane.instance = LocalAiLane()`.
  static LocalAiLane instance = LocalAiLane();

  final _zoneKey = Object();
  Future<void> _tail = Future.value();
  int _waiting = 0;

  /// Jobs running or waiting.
  int get pending => _waiting;

  /// Runs [body] once every job queued before it has finished. A job asked
  /// for from inside a running job (a transcription on the phone that then
  /// tags on the phone) runs at once, as part of it: waiting would deadlock.
  /// The line moves on once that part has ended too, also when a Stop made
  /// [body] return before it (the language model winding down).
  Future<T> run<T>(Future<T> Function() body) {
    final hold = Zone.current[_zoneKey];
    if (hold is _Hold && hold.isActive) return hold.track(body());
    final before = _tail;
    final done = Completer<void>();
    _tail = done.future;
    _waiting++;
    return () async {
      await before;
      final hold = _Hold();
      void next() {
        _waiting--;
        done.complete();
      }

      try {
        return await runZoned(body, zoneValues: {_zoneKey: hold});
      } finally {
        // Work the job left behind (a timer, an unawaited future) carries
        // its zone; once the job is over it waits in line like any other.
        hold.isActive = false;
        final parts = hold.parts;
        parts.isEmpty ? next() : unawaited(Future.wait(parts).whenComplete(next));
      }
    }();
  }
}

class _Hold {
  bool isActive = true;

  /// The jobs still running as part of this one.
  final parts = <Future<void>>{};

  Future<T> track<T>(Future<T> job) {
    late final Future<void> ended;
    ended = job.then<void>((_) {}, onError: (Object _) {
      // Its caller hears the failure; the line only waits for the end.
    }).whenComplete(() => parts.remove(ended));
    parts.add(ended);
    return job;
  }
}
