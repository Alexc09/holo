/// Light markdown → plain text, for one-line previews and snippets of model
/// output (Q3 #5): the Home row's summary line and search snippets. Drops
/// heading hashes, list markers, rules, links' URLs and the
/// bold/italic/code markers; keeps the words. Full renders use
/// `AnswerMarkdown` instead.
String stripMarkdown(String text) {
  final out = <String>[];
  for (final raw in text.split('\n')) {
    if (_rule.hasMatch(raw)) continue;
    var line = raw.replaceFirst(_heading, '').replaceFirst(_closingHashes, '').replaceFirst(_bullet, '');
    line = stripInlineMarkdown(line).trim();
    out.add(line);
  }
  return out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// The first line of [text] worth showing as a preview: plain text, skipping
/// blank lines, rules and a lone heading ("# Overview") when body text
/// follows it.
String firstPlainLine(String text) {
  String? heading;
  for (final raw in text.split('\n')) {
    if (raw.trim().isEmpty || _rule.hasMatch(raw)) continue;
    final plain = stripMarkdown(raw);
    if (plain.isEmpty) continue;
    if (_heading.hasMatch(raw)) {
      heading ??= plain;
      continue;
    }
    return plain;
  }
  return heading ?? '';
}

/// Only the inline markers: **bold**, __bold__, *it*, _it_ (not inside
/// words, so snake_case stays), `code`, [text](url).
String stripInlineMarkdown(String text) {
  var s = text.replaceAllMapped(_link, (m) => m[1]!);
  for (final re in _inline) {
    s = s.replaceAllMapped(re, (m) => m[2]!);
  }
  return s.replaceAllMapped(_code, (m) => m[1]!);
}

final _rule = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');
final _heading = RegExp(r'^\s{0,3}#{1,6}\s+');
final _closingHashes = RegExp(r'\s+#+\s*$');
final _bullet = RegExp(r'^\s*[-*+•]\s+');
final _link = RegExp(r'\[([^\]]+)\]\([^)\s]+\)');
final _code = RegExp(r'`([^`]+)`');
final _inline = [
  RegExp(r'(\*\*\*|___)(?=\S)(.+?)(?<=\S)\1'),
  RegExp(r'(\*\*|__)(?=\S)(.+?)(?<=\S)\1'),
  RegExp(r'(?<![\w*])(\*)(?=[^\s*])(.+?)(?<=[^\s*])\*(?![\w*])'),
  RegExp(r'(?<![\w_])(_)(?=[^\s_])(.+?)(?<=[^\s_])_(?![\w_])'),
];
