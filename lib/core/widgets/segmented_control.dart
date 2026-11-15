import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';

/// One option of a [SegmentedControl].
class Segment<T> {
  const Segment({required this.value, required this.label, this.semanticLabel});

  final T value;
  final String label;

  /// Spoken instead of [label] when the visible text is terse.
  final String? semanticLabel;
}

/// How the selected option is marked.
enum SegmentedStyle {
  /// `.seg` (Usage "By provider / By task"): the selected option is a white
  /// (`background`) pill with a soft shadow and `text` label.
  standard,

  /// `#tray .cm-prov` (custom-model Provider): as [standard], plus an inset
  /// 2 dp `accentText` ring and the label in `accentText` 600.
  accentRing,
}

/// The design's segmented control: a `surface` track (no
/// border) with 4 dp padding and 2 dp gaps; each option is a 44 dp pill
/// (16 dp side padding, 14/500 `textMuted`), so the control is 52 dp tall.
/// The selected option's background and colour change over 220 ms ease-out.
/// Options size to their labels and the control to its options (place it
/// with `Align`); [expand] stretches it to the available width with equal
/// options (custom-model tray).
///
/// Semantics: a radio group (each option is checked / in a mutually exclusive
/// group). Keyboard: ← → move the selection. Selection haptic on change.
class SegmentedControl<T> extends StatelessWidget {
  const SegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.expand = false,
    this.style = SegmentedStyle.standard,
    this.wrapLabels = false,
  }) : assert(segments.length >= 2);

  final List<Segment<T>> segments;
  final T value;
  final ValueChanged<T>? onChanged;

  /// Name of the whole group, e.g. "Time period".
  final String? semanticLabel;

  /// Full available width, equal options (`flex: 1 1 0`).
  final bool expand;
  final SegmentedStyle style;

  /// Labels may take two lines ("OpenAI-" / "compatible") with tighter side
  /// padding, for three long options in a narrow tray; at large text the
  /// options stack, one per row, so no label is cut off.
  final bool wrapLabels;

  int get _index => segments.indexWhere((s) => s.value == value);

  void _select(int i) {
    if (onChanged == null || i < 0 || i >= segments.length) return;
    if (segments[i].value == value) return;
    HoloHaptics.selection();
    onChanged!(segments[i].value);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final i = _index;
    final n = segments.length;
    final reduce = context.reduceMotion;
    final ring = style == SegmentedStyle.accentRing;
    final dur = reduce ? Duration.zero : HoloMotion.s;
    final stack = wrapLabels && MediaQuery.textScalerOf(context).scale(14) > 20;

    Widget option(int k) {
      final on = k == i;
      return Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        button: true,
        enabled: onChanged != null,
        label: segments[k].semanticLabel ?? segments[k].label,
        onTap: onChanged == null ? null : () => _select(k),
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _select(k),
            child: AnimatedContainer(
              duration: dur,
              curve: HoloMotion.out,
              constraints: const BoxConstraints(minHeight: 44),
              padding: EdgeInsets.symmetric(
                horizontal: wrapLabels ? HoloSpace.s2 : HoloSpace.s4,
                vertical: wrapLabels ? HoloSpace.s1 : 0,
              ),
              alignment: expand || stack ? Alignment.center : null,
              decoration: BoxDecoration(
                color: on ? h.background : h.background.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(HoloRadius.pill),
                boxShadow: [HoloTheme.cssShadow(0, 1, 3, 0, Colors.black.withValues(alpha: on ? 0.12 : 0))],
              ),
              foregroundDecoration: ring && on
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(HoloRadius.pill),
                      border: Border.all(color: h.accentText, width: 2),
                    )
                  : null,
              child: Center(
                widthFactor: expand ? null : 1,
                heightFactor: 1,
                child: AnimatedDefaultTextStyle(
                  duration: dur,
                  curve: HoloMotion.out,
                  style: type.secondary.copyWith(
                    height: 1.2,
                    color: on ? (ring ? h.accentText : h.text) : h.textMuted,
                    fontWeight: on && ring ? FontWeight.w600 : FontWeight.w500,
                  ),
                  child: Text(
                    segments[k].label,
                    maxLines: wrapLabels && !stack ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: wrapLabels,
                    textAlign: wrapLabels ? TextAlign.center : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final Widget options = stack
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var k = 0; k < n; k++) ...[
                if (k > 0) const SizedBox(height: 2),
                option(k),
              ],
            ],
          )
        : Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            // Two-line and one-line labels: every option as tall as the
            // tallest (IntrinsicHeight below).
            crossAxisAlignment: wrapLabels ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
            children: [
              for (var k = 0; k < n; k++) ...[
                if (k > 0) const SizedBox(width: 2),
                expand ? Expanded(child: option(k)) : Flexible(child: option(k)),
              ],
            ],
          );

    return Semantics(
      container: true,
      label: semanticLabel,
      child: Focus(
        canRequestFocus: onChanged != null,
        onKeyEvent: (node, e) {
          if (e is! KeyDownEvent) return KeyEventResult.ignored;
          if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
            _select(i + 1);
            return KeyEventResult.handled;
          }
          if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _select(i - 1);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Builder(
          builder: (context) {
            final focused = Focus.of(context).hasFocus && FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
            return Opacity(
              opacity: onChanged == null ? 0.45 : 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: h.surface,
                  borderRadius: BorderRadius.circular(HoloRadius.pill),
                  boxShadow: focused ? [BoxShadow(color: h.background, spreadRadius: 2), BoxShadow(color: h.focus, spreadRadius: 4)] : null,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: wrapLabels && !stack ? IntrinsicHeight(child: options) : options,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
