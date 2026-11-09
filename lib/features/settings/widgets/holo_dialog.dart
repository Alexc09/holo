// A dialog with a custom body (icon, title,
// text, body, actions). Same look and motion as C2's showConfirmDialog
// (solid page-colour panel, radius 24, 96 % → 100 % + fade over 220 ms,
// reduced motion = fade only), which only takes a title and a message.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsRole;

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPanelSurface;
import '../../../core/widgets/holo_icon.dart';

/// Opens a [HoloDialogPanel]. [builder] gets the dialog's own context (pop
/// it with `Navigator.of(ctx).pop(value)`).
Future<T?> showHoloDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) =>
    Navigator.of(context).push<T>(
      _HoloDialogRoute<T>(builder: builder, dismissible: dismissible, scrim: context.holo.scrim),
    );

class _HoloDialogRoute<T> extends PopupRoute<T> {
  _HoloDialogRoute({required this.builder, required this.dismissible, required this.scrim});
  final WidgetBuilder builder;
  final bool dismissible;
  final Color scrim;

  @override
  Color? get barrierColor => scrim;

  @override
  bool get barrierDismissible => dismissible;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration => HoloMotion.s;

  @override
  Duration get reverseTransitionDuration => HoloMotion.xs;

  /// The scrim follows the panel's own curve in each direction so both
  /// finish together (one curve both ways leaves the scrim lingering ~100 ms
  /// after the panel on close; Q2 #13, same as showConfirmDialog).
  @override
  Curve get barrierCurve => _barrierCurve;
  late final Curve _barrierCurve = _DirectionalCurve(() => animation?.status);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final mq = MediaQuery.of(context);
    return PopScope(
      canPop: dismissible,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: mq.padding + mq.viewInsets,
          child: Center(child: Builder(builder: builder)),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: HoloMotion.out,
      reverseCurve: const FlippedCurve(HoloMotion.out),
    );
    return FadeTransition(
      opacity: curved,
      child: context.reduceMotion
          ? child
          : ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1).animate(curved), child: child),
    );
  }
}

/// `.dialog`: 44 px icon disc, 22/600 title, 14 textMuted text, a body and
/// right-aligned actions that stay in view while the text scrolls.
class HoloDialogPanel extends StatelessWidget {
  const HoloDialogPanel({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.message,
    this.body,
    required this.actions,
    this.alert = false,
  });

  final String title;
  final HoloIcons? icon;
  final Color? iconColor;
  final String? message;
  final Widget? body;
  final List<Widget> actions;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final size = MediaQuery.sizeOf(context);
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      role: alert ? SemanticsRole.alertDialog : SemanticsRole.dialog,
      label: title,
      child: SizedBox(
        width: (size.width - 48).clamp(0.0, 360.0),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: size.height * 0.85),
          child: HoloPanelSurface(
            borderRadius: BorderRadius.circular(HoloRadius.sheet),
            fill: h.background,
            shadow: h.shadow,
            ring: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(HoloSpace.s6, HoloSpace.s6, HoloSpace.s6, 0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (icon != null) ...[
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: h.surface, shape: BoxShape.circle),
                            alignment: Alignment.center,
                            child: HoloIcon(icon!, size: 22, color: iconColor ?? h.text),
                          ),
                          const SizedBox(height: HoloSpace.s3),
                        ],
                        Semantics(header: true, child: Text(title, style: h.textStyles.dialogTitle)),
                        if (message != null) ...[
                          const SizedBox(height: HoloSpace.s3),
                          Text(message!, style: h.textStyles.secondary),
                        ],
                        if (body != null) ...[const SizedBox(height: HoloSpace.s4), body!],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(HoloSpace.s6),
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: HoloSpace.s2,
                      runSpacing: HoloSpace.s2,
                      children: actions,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Ease-out in, flipped ease-out out: the panel's `CurvedAnimation`, for the
/// route's barrier (which takes a single curve).
class _DirectionalCurve extends Curve {
  const _DirectionalCurve(this.status);
  final AnimationStatus? Function() status;

  @override
  double transformInternal(double t) =>
      (status() == AnimationStatus.reverse ? const FlippedCurve(HoloMotion.out) : HoloMotion.out).transform(t);
}
