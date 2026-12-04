import 'dart:ui' show FlutterView;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config/app_text.dart';
import '../widgets/glass_toasts.dart';

/// The on-screen rectangle the system share sheet is anchored to, in
/// logical pixels: the box of [context]'s widget (the tapped button, tray or
/// dialog), cut to the screen. iOS refuses to open the sheet when this is
/// empty or off screen; Android ignores it. When the widget is gone (a
/// closed dialog) or has no size, a small rectangle at the screen's centre.
Rect shareOrigin(BuildContext? context) {
  final mounted = context != null && context.mounted;
  final screen = _screenRect(mounted ? View.maybeOf(context) : null);
  final box = mounted ? context.findRenderObject() : null;
  if (box is RenderBox && box.attached && box.hasSize) {
    final rect = (box.localToGlobal(Offset.zero) & box.size).intersect(screen);
    if (rect.width > 0 && rect.height > 0) return rect;
  }
  return Rect.fromCenter(center: screen.center, width: 1, height: 1);
}

Rect _screenRect(FlutterView? view) {
  final v = view ?? WidgetsBinding.instance.platformDispatcher.implicitView;
  if (v == null || v.devicePixelRatio == 0) return Rect.zero;
  return Offset.zero & (v.physicalSize / v.devicePixelRatio);
}

/// Opens a share sheet through [share], given the anchor from [shareOrigin].
/// When it throws, an error toast says so (never silent) and the result is
/// null; the toast controller is looked up first, so it still shows when
/// [context] has gone by then.
Future<T?> openShareSheet<T>(BuildContext context, Future<T> Function(Rect origin) share) async {
  final origin = shareOrigin(context);
  final toasts = GlassToasts.of(context);
  try {
    return await share(origin);
  } catch (e) {
    final reason = e is PlatformException ? (e.message ?? e.code) : '$e';
    toasts.show(AppText.shareFailed, kind: ToastKind.error, sub: reason);
    return null;
  }
}
