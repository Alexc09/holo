import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';

/// The block kinds an answer line can be (models answer in light markdown).
enum MdKind { paragraph, heading, bullet, numbered, rule, blank }

/// One answer line with its block marker taken off. Pure.
class MdLine {
  const MdLine(this.kind, this.text, {this.level = 0, this.marker = ''});

  final MdKind kind;

  /// The rest of the line, still holding inline markdown.
  final String text;

  /// Heading level (1–6) or list nesting depth (0 = top).
  final int level;

  /// "1." for a numbered item.
  final String marker;

  static final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$');
  static final _bullet = RegExp(r'^(\s*)[-*+•]\s+(.*)$');
  static final _numbered = RegExp(r'^(\s*)(\d{1,3})[.)]\s+(.*)$');
  static final _rule = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');

  static MdLine parse(String raw) {
    if (raw.trim().isEmpty) return const MdLine(MdKind.blank, '');
    if (_rule.hasMatch(raw)) return const MdLine(MdKind.rule, '');
    var m = _heading.firstMatch(raw);
    if (m != null) return MdLine(MdKind.heading, m.group(2)!, level: m.group(1)!.length);
    m = _bullet.firstMatch(raw);
    if (m != null) return MdLine(MdKind.bullet, m.group(2)!, level: _depth(m.group(1)!));
    m = _numbered.firstMatch(raw);
    if (m != null) return MdLine(MdKind.numbered, m.group(3)!, level: _depth(m.group(1)!), marker: '${m.group(2)}.');
    return MdLine(MdKind.paragraph, raw.trim());
  }

  static int _depth(String indent) => (indent.replaceAll('\t', '    ').length / 2).floor().clamp(0, 3);
}

// **bold**, __bold__, ***both***, *italic*, _italic_ (not inside words, so
// snake_case stays), `code`.
final _inline = RegExp(
  r'(\*\*\*|___)(?=\S)(.+?)(?<=\S)\1'
  r'|(\*\*|__)(?=\S)(.+?)(?<=\S)\3'
  r'|(?<![\w*])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![\w*])'
  r'|(?<![\w_])_(?=[^\s_])(.+?)(?<=[^\s_])_(?![\w_])'
  r'|`([^`]+)`',
);

/// Inline markdown → spans. Unclosed markers stay as typed (a streaming
/// answer may hold half of a pair). Pure apart from [style].
List<InlineSpan> inlineMarkdown(String text, TextStyle style, {TextStyle? code}) {
  final out = <InlineSpan>[];
  var at = 0;
  for (final m in _inline.allMatches(text)) {
    if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start), style: style));
    if (m.group(2) != null) {
      out.addAll(inlineMarkdown(m.group(2)!, style.copyWith(fontWeight: FontWeight.w700, fontStyle: FontStyle.italic)));
    } else if (m.group(4) != null) {
      out.addAll(inlineMarkdown(m.group(4)!, style.copyWith(fontWeight: FontWeight.w700), code: code));
    } else if (m.group(5) != null || m.group(6) != null) {
      out.addAll(inlineMarkdown((m.group(5) ?? m.group(6))!, style.copyWith(fontStyle: FontStyle.italic), code: code));
    } else {
      out.add(TextSpan(text: m.group(7), style: code ?? style));
    }
    at = m.end;
  }
  if (at < text.length) out.add(TextSpan(text: text.substring(at), style: style));
  return out;
}

/// An answer rendered from light markdown, one widget per line: headings,
/// bullet and numbered lists (hanging indent), rules, bold/italic/code.
/// [trailing] adds spans after a line (citation markers, the caret).
class AnswerMarkdown extends StatelessWidget {
  const AnswerMarkdown({super.key, required this.lines, required this.style, this.trailing});

  final List<String> lines;
  final TextStyle style;
  final List<InlineSpan> Function(int line)? trailing;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final code = style.copyWith(fontFamily: 'monospace', fontSize: (style.fontSize ?? 16) * .9, color: holo.textMuted);
    final children = <Widget>[];
    var lastBlank = true; // no gap before the first block
    for (var j = 0; j < lines.length; j++) {
      final line = MdLine.parse(lines[j]);
      final extra = trailing?.call(j) ?? const <InlineSpan>[];
      if (line.kind == MdKind.blank) {
        // Blank lines separate blocks; a run of them is one gap.
        if (!lastBlank) children.add(const SizedBox(height: HoloSpace.s2));
        lastBlank = true;
        if (extra.isNotEmpty) children.add(Text.rich(TextSpan(style: style, children: extra)));
        continue;
      }
      lastBlank = false;
      switch (line.kind) {
        case MdKind.rule:
          children.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
            child: Container(height: 1, color: holo.line),
          ));
        case MdKind.heading:
          final h = style.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: (style.fontSize ?? 16) + (line.level <= 1 ? 2 : (line.level == 2 ? 1 : 0)),
          );
          children.add(Padding(
            padding: EdgeInsets.only(top: j == 0 ? 0 : HoloSpace.s1),
            child: Text.rich(
              TextSpan(style: h, children: [...inlineMarkdown(line.text, h, code: code), ...extra]),
              textDirection: contentDirection(line.text),
            ),
          ));
        case MdKind.bullet:
        case MdKind.numbered:
          // An Arabic/Hebrew item puts its marker and indent on the right.
          children.add(Directionality(
            textDirection: contentDirection(line.text),
            child: Padding(
            padding: EdgeInsetsDirectional.only(start: line.level * HoloSpace.s4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: line.kind == MdKind.bullet ? HoloSpace.s5 : HoloSpace.s6,
                  child: Text(
                    line.kind == MdKind.bullet ? '•' : line.marker,
                    style: HoloType.tabular(style.copyWith(color: holo.textMuted)),
                  ),
                ),
                Expanded(
                  child: Text.rich(TextSpan(style: style, children: [...inlineMarkdown(line.text, style, code: code), ...extra])),
                ),
              ],
            ),
          )));
        case MdKind.paragraph:
          children.add(Text.rich(
            TextSpan(style: style, children: [...inlineMarkdown(line.text, style, code: code), ...extra]),
            textDirection: contentDirection(line.text),
          ));
        case MdKind.blank:
          break;
      }
    }
    // Stretch: each line spans the width, so a right-to-left line sits on
    // the right (Q3 #11).
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }
}
