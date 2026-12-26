import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/config/app_text.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../services/answer_wait.dart';

/// "Thinking · 24 s", counting for as long as it is on screen. Screen readers
/// hear only "Thinking", once. [wait] null (a Help demo) stands at 0 s.
class ThinkingTime extends StatefulWidget {
  const ThinkingTime({super.key, required this.wait, required this.style, required this.trailing});

  final AnswerWait? wait;
  final TextStyle style;

  /// After the time: the caret.
  final InlineSpan trailing;

  @override
  State<ThinkingTime> createState() => _ThinkingTimeState();
}

class _ThinkingTimeState extends State<ThinkingTime> {
  Timer? _nextSecond;

  Duration get _elapsed => widget.wait?.elapsed ?? Duration.zero;

  @override
  void initState() {
    super.initState();
    if (widget.wait != null) _tickAtNextSecond();
  }

  /// One timer per second, aimed at the next full one: a periodic timer
  /// drifts and would skip a number now and then.
  void _tickAtNextSecond() {
    final untilNext = Duration(milliseconds: 1000 - _elapsed.inMilliseconds % 1000);
    _nextSecond = Timer(untilNext, () {
      setState(() {});
      _tickAtNextSecond();
    });
  }

  @override
  void dispose() {
    _nextSecond?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: AppText.thinking,
        child: ExcludeSemantics(
          child: Text.rich(TextSpan(children: [
            HoloType.tabularDigits(AppText.thinkingFor(_elapsed), widget.style),
            widget.trailing,
          ])),
        ),
      );
}

/// The newest lines of what the model is thinking, under [ThinkingTime]:
/// at most [maxLines], small and muted. It takes no space until there is
/// some, and closes up when the answer starts ([isShown] false).
///
/// A change of its height sends a [SizeChangedLayoutNotification], so the
/// list can stay at its end.
class ThinkingText extends StatelessWidget {
  const ThinkingText({super.key, required this.wait, required this.isShown});

  final AnswerWait wait;
  final bool isShown;

  static const maxLines = 4;

  static final _blankLines = RegExp(r'\n\s*\n');
  static final _heading = RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true);
  static final _bullet = RegExp(r'^([ \t]*)[*+-][ \t]+', multiLine: true);
  static final _pairedMarks = RegExp(r'\*{2,}|_{2,}|`+');
  // Next to a word on one side only, so "2 * 3", "a*b" and snake_case stay.
  static final _singleMarks = RegExp(r'(?<![\w*])[*_](?=\S)|(?<=\S)[*_](?![\w*])', unicode: true);
  static final _lastMark = RegExp(r'\s*[*_]+$|(?<=^|\n)#{1,6}$');

  /// [thinking] without its Markdown marks, also a pair still half arrived,
  /// and without blank lines, which would take up the few lines shown.
  static String plain(String thinking) => thinking
      .replaceAll(_blankLines, '\n')
      .replaceAll(_heading, '')
      .replaceAllMapped(_bullet, (m) => '${m[1]}• ')
      .replaceAll(_pairedMarks, '')
      .replaceAll(_singleMarks, '')
      .replaceFirst(_lastMark, '')
      .trim();

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final style = holo.textStyles.caption.copyWith(color: holo.textMuted);
    final lineHeight = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    const nothing = SizedBox(width: double.infinity);
    return SizeChangedLayoutNotifier(
      child: AnimatedSize(
        // Never Duration.zero, which asserts when the size changes in layout.
        duration: context.reduceMotion ? const Duration(milliseconds: 1) : HoloMotion.m,
        curve: HoloMotion.out,
        // The newest line stays in view while the box still grows.
        alignment: Alignment.bottomCenter,
        child: !isShown
            ? nothing
            : ValueListenableBuilder(
                valueListenable: wait.thinking,
                builder: (context, thinking, _) {
                  final text = plain(thinking);
                  if (text.isEmpty) return nothing;
                  return Padding(
                    padding: const EdgeInsets.only(top: HoloSpace.s1),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: lineHeight * maxLines),
                      // Reversed: it rests at the end of the text.
                      child: SingleChildScrollView(
                        reverse: true,
                        primary: false,
                        physics: const NeverScrollableScrollPhysics(),
                        child: SizedBox(
                          width: double.infinity,
                          child: Text(text, textDirection: contentDirection(text), style: style),
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
