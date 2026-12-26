import 'package:flutter/foundation.dart';

/// A question waiting for its answer: how long, and the newest of what the
/// model is thinking. It lives only while the answer is on its way and is
/// only shown: never saved, copied, searched or sent.
///
/// The bubble listens to [thinking] itself, so a new piece (many a second)
/// changes neither the chat's state nor the page.
class AnswerWait {
  /// The question goes out now, by [clock].
  AnswerWait(this._clock) : _askedAt = _clock();

  final DateTime Function() _clock;
  final DateTime _askedAt;
  final _thinking = ValueNotifier<String>('');

  /// How much of the end of the thinking stays: far more than the few lines
  /// shown, on a tablet too.
  static const keptChars = 2000;

  /// The end of the thinking so far, as the model wrote it (its Markdown
  /// marks included); '' while there is none.
  ValueListenable<String> get thinking => _thinking;

  /// Read from the clock, so it is right after a while in another app.
  Duration get elapsed {
    final sinceAsked = _clock().difference(_askedAt);
    return sinceAsked.isNegative ? Duration.zero : sinceAsked; // the clock was set back
  }

  /// Appends a new piece.
  void add(String delta) => _thinking.value = _newest(_thinking.value + delta);

  /// Cuts only once twice [keptChars] are there: a start that moved with
  /// every piece would wrap the shown lines anew each time.
  static String _newest(String text) {
    if (text.length <= 2 * keptChars) return text;
    final from = text.length - keptChars;
    final space = text.indexOf(RegExp(r'\s'), from);
    // Chinese has no spaces: cut between two characters, never inside one.
    final isInWords = space >= 0 && space < from + keptChars ~/ 10;
    final isInsideCharacter = (text.codeUnitAt(from) & 0xFC00) == 0xDC00;
    return text.substring(isInWords ? space + 1 : from + (isInsideCharacter ? 1 : 0));
  }
}
