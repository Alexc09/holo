// One phone AI job at a time. Speech to text (sherpa-onnx) and the language
// model (LiteRT-LM) each want most of the phone's memory and fast cores, so
// they never run together: every phone job waits its turn in this one line,
// oldest first. Phone LLM calls go through it too: main.dart hands
// [LocalAiLane.run] of [LocalAiLane.instance] to the core LocalLlm (core
// can't import features).
import 'dart:async';

/// The line phone jobs wait in ([run]).
class LocalAiLane {
  LocalAiLane();

  /// The one line the app uses. A swappable default for tests
  /// (CODING_BEST_PRACTICES §6): `LocalAiLane.instance = LocalAiLane()`.
  static LocalAiLane instance = LocalAiLane();

  final _zoneKey = Object();
  Future<void> _tail = Future.value();
  int _waiting = 0;

  /// Jobs running or waiting.
  int get pending => _waiting;

  /// Runs [body] once every job queued before it has finished. A job asked
  /// for from inside a running job (a transcription on the phone that then
  /// tags on the phone) runs at once, as part of it: waiting would deadlock.
  Future<T> run<T>(Future<T> Function() body) {
    final hold = Zone.current[_zoneKey];
    if (hold is _Hold && hold.isActive) return body();
    final before = _tail;
    final done = Completer<void>();
    _tail = done.future;
    _waiting++;
    return () async {
      try {
        await before;
        final hold = _Hold();
        try {
          return await runZoned(body, zoneValues: {_zoneKey: hold});
        } finally {
          // Work the job left behind (a timer, an unawaited future) carries
          // its zone; once the job is over it waits in line like any other.
          hold.isActive = false;
        }
      } finally {
        _waiting--;
        done.complete();
      }
    }();
  }
}

class _Hold {
  bool isActive = true;
}
