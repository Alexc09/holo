/// Text that already ends a sentence: `.` `!` `?` `…` or their full-width
/// forms, also inside closing quotes or brackets ("Really?”").
final _endsSentence = RegExp('[.!?…。．！？]["\'”’»)\\]）」』】]*\$');

/// [text] as a sentence of its own, for joining it to the next one in a
/// screen-reader label: a full stop is added only when it doesn't already
/// end with sentence punctuation, so a label never reads "nothing.. Open".
String asSentence(String text) {
  final t = text.trimRight();
  return t.isEmpty || _endsSentence.hasMatch(t) ? t : '$t.';
}
