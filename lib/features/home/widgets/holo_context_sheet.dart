import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/content_column.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloGrabHandle, HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';

/// One row of a [showHoloContextSheet]: icon · label (+ sub) · optional ✓.
class ContextSheetItem {
  const ContextSheetItem({
    required this.label,
    required this.onTap,
    this.icon,
    this.sub,
    this.danger = false,
    this.selected = false,
    this.enabled = true,
  });

  final String label;
  final String? sub;
  final HoloIcons? icon;
  final bool danger;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
}

/// Context menu: a glass sheet that rises from the bottom
/// edge (260 ms in, 200 ms out, never out of the button), grab handle, a small
/// uppercase title, then 52 dp rows. Used by the list ⋮, the folder chips'
/// hold menu, the sort control and the Library folder rows.
Future<void> showHoloContextSheet(
  BuildContext context, {
  String? title,
  required List<ContextSheetItem> items,
  Widget? body,
}) {
  final reduce = context.reduceMotion;
  final nav = Navigator.of(context);
  final l10n = MaterialLocalizations.of(context);
  return nav.push<void>(_ContextSheetRoute<void>(
    builder: (ctx) => HoloContextSheetCard(title: title, items: items, body: body),
    capturedThemes: InheritedTheme.capture(from: context, to: nav.context),
    backgroundColor: Colors.transparent,
    modalBarrierColor: context.holo.scrimStrong,
    barrierLabel: l10n.scrimLabel,
    barrierOnTapHint: l10n.scrimOnTapHint(l10n.bottomSheetLabel),
    isScrollControlled: true,
    useSafeArea: false,
    // Wide screens: as wide as the pages' content column.
    constraints: const BoxConstraints(maxWidth: HoloLayout.maxContentWidth),
    sheetAnimationStyle: AnimationStyle(
      duration: reduce ? HoloMotion.reducedMotionFade : HoloMotion.navIn,
      reverseDuration: reduce ? const Duration(milliseconds: 120) : HoloMotion.navBack,
      curve: HoloMotion.drawer,
      reverseCurve: const FlippedCurve(HoloMotion.out),
    ),
  ));
}

/// `showModalBottomSheet`, except the scrim runs on the sheet's own curve in
/// each direction, so both finish together. The stock barrier uses one curve
/// both ways: on the way out the sheet was gone in ~65 ms while the scrim
/// faded for another ~130 (Q2 #13).
class _ContextSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _ContextSheetRoute({
    required super.builder,
    super.capturedThemes,
    super.backgroundColor,
    super.modalBarrierColor,
    super.barrierLabel,
    super.barrierOnTapHint,
    required super.isScrollControlled,
    super.useSafeArea,
    super.sheetAnimationStyle,
    super.constraints,
  });

  @override
  Curve get barrierCurve => _barrierCurve;
  late final Curve _barrierCurve = _SheetCurve(
    () => animation?.status,
    sheetAnimationStyle?.curve ?? Curves.linear,
    sheetAnimationStyle?.reverseCurve ?? Curves.linear,
  );
}

/// [forward] while the route opens, [reverse] while it closes (what the
/// sheet's own `CurvedAnimation` does).
class _SheetCurve extends Curve {
  const _SheetCurve(this.status, this.forward, this.reverse);
  final AnimationStatus? Function() status;
  final Curve forward;
  final Curve reverse;

  @override
  double transformInternal(double t) => (status() == AnimationStatus.reverse ? reverse : forward).transform(t);
}

/// The sheet [showHoloContextSheet] shows: the glass card, its grab handle,
/// title and rows. Public so the Help demo shows the same card.
class HoloContextSheetCard extends StatelessWidget {
  const HoloContextSheetCard({super.key, required this.title, required this.items, this.body, this.rowWrap});

  final String? title;
  final List<ContextSheetItem> items;
  final Widget? body;

  /// Wraps row [index] (the Help demo keys a row and shows its press).
  final Widget Function(int index, Widget row)? rowWrap;

  static Widget _asIs(int _, Widget row) => row;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * .8;
    // A floating card: 8 px from the sides, 8 px above
    // the safe area, r28 on every corner.
    return Padding(
      padding: EdgeInsets.fromLTRB(HoloSpace.s2, 0, HoloSpace.s2, bottom + HoloSpace.s2),
      child: Semantics(
      container: true,
      label: title == null ? 'Actions' : '$title, actions',
      child: GlassSurface(
        strong: true,
        borderRadius: BorderRadius.circular(28),
        shadow: h.shadowFloating,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s2, 0, HoloSpace.s2, HoloSpace.s2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const HoloGrabHandle(top: HoloSpace.s3),
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s3, HoloSpace.s3, HoloSpace.s1),
                    child: Text(
                      title!.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.sectionLabel.copyWith(letterSpacing: 12 * .06),
                    ),
                  )
                else
                  const SizedBox(height: HoloSpace.s2),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ?body,
                        for (var i = 0; i < items.length; i++)
                          (rowWrap ?? _asIs)(i, _ContextRow(item: items[i], index: i, count: items.length)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _ContextRow extends StatelessWidget {
  const _ContextRow({required this.item, required this.index, required this.count});

  final ContextSheetItem item;
  final int index;
  final int count;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final ink = item.danger ? h.danger : h.text;
    final iconInk = item.danger ? h.danger : h.textMuted;
    return Opacity(
      opacity: item.enabled ? 1 : .45,
      child: HoloPressable(
        semanticLabel: item.sub == null ? item.label : '${item.label}, ${item.sub}',
        semanticValue: '${index + 1} of $count',
        selected: item.selected ? true : null,
        scale: HoloMotionFixes.rowPressScale,
        focusRadius: 14,
        onTap: item.enabled
            ? () {
                Navigator.of(context).pop();
                item.onTap();
              }
            : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 55),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
          decoration: BoxDecoration(
            color: item.selected ? h.accentSoft : null,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              if (item.icon != null) ...[
                HoloIcon(item.icon!, size: 20, color: iconInk),
                const SizedBox(width: HoloSpace.s3),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(item.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.secondary.copyWith(color: ink, fontWeight: FontWeight.w500)),
                    if (item.sub != null)
                      Text(item.sub!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: type.caption.copyWith(fontWeight: FontWeight.w400)),
                  ],
                ),
              ),
              if (item.selected) ...[
                const SizedBox(width: HoloSpace.s2),
                HoloIcon(HoloIcons.check, size: 20, color: h.accentText),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
