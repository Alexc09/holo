// Solid confirm dialog: a solid panel (page
// background, never glass — it can sit over a glass tray or overlay, and
// glass on glass is not allowed) over the scrim, centred (a modal isn't
// anchored to a trigger, so it scales from the centre).
//
// - Destructive: Cancel gets the initial focus (FOUNDATION p2), the confirm
//   button is `dangerStrong`, and confirming fires a medium haptic.
// - The app keeps confirm-then-delete-forever (no undo), so delete flows call
//   this before deleting.
// - Motion: opacity + scale .96 → 1, 220 ms ease-out in, 160 ms out with the
//   curve flipped (so the exit is still ease-out). Reduced motion: fade only.
//
// Also here:
// - [showChoiceDialog]: the same panel with several actions stacked full
//   width (`.dialog-actions.is-stacked`), e.g. deleting a folder that still
//   has recordings ("Move recordings to Default" / "Delete folder and
//   recordings" / Cancel).
// - [showConfirmTray] / [confirmTrayStep]: the confirm as a MorphingTray step

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' show Material, MaterialType;
import 'package:flutter/rendering.dart' show SemanticsRole;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion.dart';
import '../theme/holo_theme_ext.dart';
import 'full_screen_overlay.dart' show HoloPanelSurface, HoloPressable;
import 'holo_icon.dart';
import 'morphing_tray.dart';

/// Shows a confirm dialog. Completes with true only when [confirmLabel] was
/// pressed; Cancel, a scrim tap and Back give false.
///
/// ```dart
/// final ok = await showConfirmDialog(
///   context,
///   title: 'Delete this recording?',
///   message: '“Team sync” and its transcript will be deleted for good.',
///   confirmLabel: 'Delete',
///   destructive: true,
/// );
/// if (ok) await repo.delete(id);
/// ```
/// [liveMessage] replaces [message] when the text changes while it is open.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  ValueListenable<String>? liveMessage,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
  HoloIcons? icon,
  bool barrierDismissible = true,
}) async =>
    await showConfirmDialogAnswer(
      context,
      title: title,
      message: message,
      liveMessage: liveMessage,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      icon: icon,
      barrierDismissible: barrierDismissible,
    ) ??
    false;

/// [showConfirmDialog] for when the cancel button is an answer of its own:
/// true for [confirmLabel], false for [cancelLabel], null when the dialog
/// was closed without an answer (a scrim tap or Back). E.g. after a
/// voice save, "Same person?" closed unanswered renames nothing, while Keep
/// separate renames (D3.5).
Future<bool?> showConfirmDialogAnswer(
  BuildContext context, {
  required String title,
  String? message,
  ValueListenable<String>? liveMessage,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
  HoloIcons? icon,
  bool barrierDismissible = true,
}) =>
    _pushDialog<bool>(
      context,
      _DialogRoute<bool>(
        dismissible: barrierDismissible,
        scrim: context.holo.scrim,
        child: ConfirmDialog(
          title: title,
          message: message,
          liveMessage: liveMessage,
          confirmLabel: confirmLabel,
          cancelLabel: cancelLabel,
          destructive: destructive,
          icon: icon,
        ),
      ),
    );

/// Pushes [route] and completes once it is popped AND has faded to 10 %
/// (~45 ms into its exit), not at the pop itself. So what the answer does
/// next (a sheet dropping away, a row dissolving) starts as the dialog is
/// all but gone, instead of under a fading dialog (Q2 #13).
Future<T?> _pushDialog<T>(BuildContext context, _DialogRoute<T> route) async {
  final r = await Navigator.of(context).push<T>(route);
  final a = route.animation;
  if (a == null) return r;
  bool gone() => a.status == AnimationStatus.dismissed || _DialogRoute.exitCurve.transform(a.value) <= 0.1;
  if (gone()) return r;
  final done = Completer<void>();
  void check() {
    if (!gone()) return;
    a.removeListener(check);
    if (!done.isCompleted) done.complete();
  }

  a.addListener(check);
  // A route removed without an exit animation never ticks again.
  route.completed.whenComplete(check);
  await done.future;
  return r;
}

/// Button looks: 48 tall, pill, 14/600.
enum DialogButtonStyle {
  /// `.btn-text`: accent text, no fill (padding 0 12).
  text,

  /// `.btn-primary`: accent gradient.
  primary,

  /// `.btn-tonal`: `raised` (`--surface-2`) fill, `text` label.
  tonal,

  /// `.btn-danger`: `dangerStrong` fill; picking it fires a medium haptic.
  danger,
}

/// One action of [showChoiceDialog]: picking it completes the dialog with
/// [value].
class DialogChoice<T> {
  const DialogChoice({required this.label, required this.value, this.style = DialogButtonStyle.tonal, this.autofocus = false});

  final String label;
  final T value;
  final DialogButtonStyle style;

  /// Initial focus. When no choice sets it, the first non-danger choice
  /// gets it (Cancel when every choice is danger).
  final bool autofocus;
}

/// A dialog with several outcomes. The [choices] are stacked full width in
/// order, then a text [cancelLabel] button (`.dialog-actions.is-stacked`).
/// Completes with the picked choice's value, or null for Cancel, a scrim
/// tap and Back.
///
/// ```dart
/// enum FolderDelete { moveToDefault, deleteAll }
/// final r = await showChoiceDialog<FolderDelete>(
///   context,
///   icon: HoloIcons.folder,
///   title: 'Delete “Work”?',
///   message: 'This folder has 8 recordings. What should happen to them?',
///   choices: const [
///     DialogChoice(label: 'Move recordings to Default', value: FolderDelete.moveToDefault),
///     DialogChoice(label: 'Delete folder and recordings', value: FolderDelete.deleteAll, style: DialogButtonStyle.danger),
///   ],
/// );
/// ```
Future<T?> showChoiceDialog<T>(
  BuildContext context, {
  required String title,
  String? message,
  HoloIcons? icon,
  required List<DialogChoice<T>> choices,
  String cancelLabel = 'Cancel',
  bool barrierDismissible = true,
}) {
  return _pushDialog<T>(
    context,
    _DialogRoute<T>(
      dismissible: barrierDismissible,
      scrim: context.holo.scrim,
      child: ChoiceDialog<T>(
        title: title,
        message: message,
        icon: icon,
        choices: choices,
        cancelLabel: cancelLabel,
      ),
    ),
  );
}

/// Shows a confirm as a floating tray (MorphingTray: 16 from the edges, r32,
/// ✕ in the header). Completes with true only when [confirmLabel] was
/// pressed; Cancel, ✕, a scrim tap, a drag down and Back give false.
///
/// For deleting recordings use [deleteRecordingsTitle] and
/// [deleteRecordingsMessage] so every entry point says the same thing:
/// ```dart
/// final ok = await showConfirmTray(
///   context,
///   origin: rowContext,
///   title: deleteRecordingsTitle(ids.length),
///   message: deleteRecordingsMessage(ids.length, recordingTitle: single?.title),
/// );
/// if (ok) await repo.deleteMany(ids);
/// ```
Future<bool> showConfirmTray(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  String cancelLabel = 'Cancel',
  bool destructive = true,
  HoloIcons icon = HoloIcons.trash,
  bool iconInCircle = false,
  BuildContext? origin,
}) async {
  final r = await MorphingTray.show<bool>(
    context,
    origin: origin,
    step: confirmTrayStep(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      icon: icon,
      iconInCircle: iconInCircle,
    ),
  );
  return r ?? false;
}

/// "Delete 1 recording?" / "Delete 3 recordings?" (`HT_STEPS.del`).
String deleteRecordingsTitle(int count) => 'Delete $count recording${count == 1 ? '' : 's'}?';

/// The delete tray's body line. Names the recording when there is one
/// ([recordingTitle]). No undo (D8): it says so.
String deleteRecordingsMessage(int count, {String? recordingTitle}) {
  final what = count == 1 && recordingTitle != null && recordingTitle.isNotEmpty
      ? 'The audio, transcript, summary and chat of “$recordingTitle” are'
      : 'The audio, transcript, summary and chat are';
  return '$what removed from this phone. This can’t be undone.';
}

/// The confirm as a tray step, for [showConfirmTray] or to `go()` to from a
/// step of an open tray (the recording page's ⋮ tray → "Delete recording").
///
/// Body: [iconInCircle] false = `.ht-del` (Home / multi-select: bare 16 px
/// icon, 16 px text); true = `.tray-warn` (recording page: the icon in a
/// 40 px circle tinted danger @ 12 %, 14 px text).
///
/// Cancel steps back when the tray has history, otherwise closes with
/// false. Confirm closes with true, or, when [onConfirm] is given, closes
/// (no result) and then calls it — use that from inside a tray that was
/// opened for something else.
TrayStep confirmTrayStep({
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  String cancelLabel = 'Cancel',
  bool destructive = true,
  HoloIcons icon = HoloIcons.trash,
  bool iconInCircle = false,
  VoidCallback? onConfirm,
}) {
  return TrayStep(
    title: title,
    builder: (context) => _ConfirmTrayBody(
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      icon: icon,
      iconInCircle: iconInCircle,
      onConfirm: onConfirm,
    ),
  );
}

class _ConfirmTrayBody extends StatelessWidget {
  const _ConfirmTrayBody({
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.destructive,
    required this.icon,
    required this.iconInCircle,
    this.onConfirm,
  });

  final String message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final HoloIcons icon;
  final bool iconInCircle;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final tray = MorphingTray.of(context);
    void cancel() => tray.canGoBack ? tray.back() : tray.close(false);
    void confirm() {
      if (destructive) HoloHaptics.medium();
      if (onConfirm == null) {
        tray.close(true);
      } else {
        tray.close();
        onConfirm!();
      }
    }

    final tint = destructive ? h.danger : h.textMuted;
    // `.ht-del` / `.tray-warn`: icon + text (text-2), gap 12;
    // `.tray-actions`: two equal buttons, gap 8, 16 above.
    final Widget glyph = iconInCircle
        ? Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: tint.withValues(alpha: tint.a * .12), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: HoloIcon(icon, size: 16, color: tint),
          )
        : Padding(padding: const EdgeInsets.only(top: 4), child: HoloIcon(icon, size: 16, color: tint));
    final textStyle = iconInCircle
        ? h.textStyles.secondary.copyWith(color: h.textMuted)
        : h.textStyles.body.copyWith(color: h.textMuted);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: glyph),
            const SizedBox(width: HoloSpace.s3),
            Expanded(child: Text(message, style: textStyle)),
          ],
        ),
        const SizedBox(height: HoloSpace.s4),
        Row(
          children: [
            Expanded(
              child: _DialogButton(
                label: cancelLabel,
                style: DialogButtonStyle.tonal,
                autofocus: destructive,
                onTap: cancel,
              ),
            ),
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: _DialogButton(
                label: confirmLabel,
                style: destructive ? DialogButtonStyle.danger : DialogButtonStyle.primary,
                autofocus: !destructive,
                onTap: confirm,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DialogRoute<T> extends PopupRoute<T> {
  _DialogRoute({required this.child, required this.dismissible, required this.scrim});
  final Widget child;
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

  /// The exit (the entrance flipped, so it is still ease-out in time).
  static const exitCurve = FlippedCurve(HoloMotion.out);

  /// The scrim follows the panel's own curve in each direction, so the two
  /// finish together. A plain curve would run ease-out on the way in and,
  /// played backwards, ease-in on the way out: the panel gone in ~50 ms while
  /// the scrim lingers for another ~100 (Q2 #13).
  @override
  Curve get barrierCurve => _barrierCurve;
  late final Curve _barrierCurve = _DirectionalCurve(() => animation?.status, HoloMotion.out, exitCurve);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final mq = MediaQuery.of(context);
    return Material(
      type: MaterialType.transparency,
      child: CustomSingleChildLayout(
        delegate: _DialogPosition(mq.padding + mq.viewInsets),
        child: child,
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
      reverseCurve: exitCurve,
    );
    final rm = context.reduceMotion;
    return FadeTransition(
      opacity: curved,
      child: rm ? child : ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1).animate(curved), child: child),
    );
  }
}

/// `.dialog { position: absolute; inset: 0; margin: auto }` in a full-screen
/// layer: centred in the whole viewport (not inside the safe area, whose
/// top and bottom differ), then nudged only as far as needed to stay clear
/// of the system bars and the keyboard ([insets]).
class _DialogPosition extends SingleChildLayoutDelegate {
  const _DialogPosition(this.insets);
  final EdgeInsets insets;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => BoxConstraints.loose(insets.deflateSize(constraints.biggest));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = (size.width - childSize.width) / 2;
    final y = (size.height - childSize.height) / 2;
    final minY = insets.top;
    final maxY = math.max(minY, size.height - insets.bottom - childSize.height);
    return Offset(x, y.clamp(minY, maxY));
  }

  @override
  bool shouldRelayout(_DialogPosition old) => old.insets != insets;
}

/// The dialog panel itself (also usable inside a custom route).
/// Pops `true` on confirm, `false` on cancel.
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.liveMessage,
    required this.confirmLabel,
    this.cancelLabel = 'Cancel',
    this.destructive = false,
    this.icon,
  });

  final String title;
  final String? message;
  final ValueListenable<String>? liveMessage;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final HoloIcons? icon;

  @override
  Widget build(BuildContext context) {
    void cancel() => Navigator.of(context).pop(false);
    void confirm() {
      if (destructive) HoloHaptics.medium();
      Navigator.of(context).pop(true);
    }

    final live = liveMessage;
    if (live == null) return _panel(message, cancel, confirm);
    return ValueListenableBuilder(valueListenable: live, builder: (_, text, _) => _panel(text, cancel, confirm));
  }

  Widget _panel(String? message, VoidCallback cancel, VoidCallback confirm) {
    return _DialogPanel(
      title: title,
      message: message,
      icon: icon,
      stacked: false,
      actions: [
        _DialogButton(label: cancelLabel, style: DialogButtonStyle.text, onTap: cancel, autofocus: destructive),
        _DialogButton(
          label: confirmLabel,
          style: destructive ? DialogButtonStyle.danger : DialogButtonStyle.primary,
          onTap: confirm,
          autofocus: !destructive,
        ),
      ],
    );
  }
}

/// The panel of [showChoiceDialog]. Pops the picked value, or null on cancel.
class ChoiceDialog<T> extends StatelessWidget {
  const ChoiceDialog({
    super.key,
    required this.title,
    this.message,
    this.icon,
    required this.choices,
    this.cancelLabel = 'Cancel',
  });

  final String title;
  final String? message;
  final HoloIcons? icon;
  final List<DialogChoice<T>> choices;
  final String cancelLabel;

  @override
  Widget build(BuildContext context) {
    var focus = choices.indexWhere((c) => c.autofocus);
    if (focus < 0) focus = choices.indexWhere((c) => c.style != DialogButtonStyle.danger);
    return _DialogPanel(
      title: title,
      message: message,
      icon: icon,
      stacked: true,
      actions: [
        for (final (i, c) in choices.indexed)
          _DialogButton(
            label: c.label,
            style: c.style,
            autofocus: i == focus,
            onTap: () {
              if (c.style == DialogButtonStyle.danger) HoloHaptics.medium();
              Navigator.of(context).pop(c.value);
            },
          ),
        _DialogButton(
          label: cancelLabel,
          style: DialogButtonStyle.text,
          autofocus: focus < 0,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// `.dialog`: width min(340, screen − 48), padding 24, r24, page background;
/// icon circle 44 (`.dialog-icon`), title 22/600, text 14 `text-2` 12 below,
/// actions 24 below: a right-aligned wrapping row (gap 8), or [stacked]
/// full width (gap 8).
class _DialogPanel extends StatelessWidget {
  const _DialogPanel({
    required this.title,
    required this.message,
    required this.icon,
    required this.actions,
    required this.stacked,
  });

  final String title;
  final String? message;
  final HoloIcons? icon;
  final List<Widget> actions;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final width = MediaQuery.sizeOf(context).width;
    final radius = BorderRadius.circular(HoloRadius.sheet);

    final Widget actionArea = stacked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: HoloSpace.s2,
            children: actions,
          )
        : Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: actions,
            ),
          );

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      role: SemanticsRole.alertDialog,
      label: title,
      child: SizedBox(
        width: (width - 48).clamp(0.0, 340.0),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: HoloPanelSurface(
            borderRadius: radius,
            fill: h.background,
            shadow: h.shadow,
            ring: false,
            // The text scrolls; the buttons always stay in view.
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
                            child: HoloIcon(icon!, size: 22, color: h.text),
                          ),
                          const SizedBox(height: HoloSpace.s3),
                        ],
                        Semantics(header: true, child: Text(title, style: h.textStyles.dialogTitle)),
                        if (message != null) ...[
                          const SizedBox(height: HoloSpace.s3),
                          Text(message!, style: h.textStyles.secondary.copyWith(color: h.textMuted)),
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s6, HoloSpace.s6, HoloSpace.s6, HoloSpace.s6),
                  child: actionArea,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.label,
    required this.onTap,
    required this.style,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback onTap;
  final DialogButtonStyle style;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final (Color? background, Gradient? gradient, Color foreground) = switch (style) {
      DialogButtonStyle.text => (null, null, h.accentText),
      DialogButtonStyle.primary => (null, h.accentGradient, h.onGradient),
      DialogButtonStyle.tonal => (h.raised, null, h.text),
      DialogButtonStyle.danger => (h.dangerStrong, null, h.onDanger),
    };
    return HoloPressable(
      onTap: onTap,
      autofocus: autofocus,
      semanticLabel: label,
      focusRadius: 24,
      child: Container(
        constraints: const BoxConstraints(minHeight: HoloSpace.touchTarget, minWidth: 64),
        padding: EdgeInsets.symmetric(horizontal: style == DialogButtonStyle.text ? HoloSpace.s3 : HoloSpace.s5),
        decoration: BoxDecoration(
          color: background,
          gradient: gradient,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
        ),
        // Center with factors 1 (not `alignment`) so the button hugs its label
        // instead of filling the Wrap, keeping both actions on one row.
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            maxLines: 2,
            textAlign: TextAlign.center,
            style: h.textStyles.button.copyWith(fontSize: HoloFontSize.sm, color: foreground),
          ),
        ),
      ),
    );
  }
}

/// [forward] while [status] runs forward, [reverse] while it runs back: what
/// a `CurvedAnimation(curve:, reverseCurve:)` does, for a route's barrier
/// (which only takes one curve).
class _DirectionalCurve extends Curve {
  const _DirectionalCurve(this.status, this.forward, this.reverse);
  final AnimationStatus? Function() status;
  final Curve forward;
  final Curve reverse;

  @override
  double transformInternal(double t) =>
      (status() == AnimationStatus.reverse ? reverse : forward).transform(t);
}
