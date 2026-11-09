import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart' as intl;

/// The reading direction of one piece of user content (Q3 #11): titles,
/// folder and speaker names, tags, transcript lines, summaries, chat. App
/// chrome stays LTR; only these strings follow their own script, so an
/// Arabic or Hebrew title reads right-to-left with its ellipsis on the left.
///
/// Pass it as `textDirection:` (keep the default `TextAlign.start`). For a
/// short line to sit on the right, the Text also needs the full width
/// (`CrossAxisAlignment.stretch` or `SizedBox(width: double.infinity)`).
TextDirection contentDirection(String text) =>
    intl.Bidi.detectRtlDirectionality(text) ? TextDirection.rtl : TextDirection.ltr;
