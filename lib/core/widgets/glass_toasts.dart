import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/holo_motion.dart';

/// Glass toasts: the app's only notification surface.
/// Replaces every `ScaffoldMessenger` snackbar.
///
/// ```dart
/// showHoloToast(context, 'Settings saved');
/// showHoloToast(context, 'Couldn’t reach OpenAI', sub: 'Check your connection');
/// showHoloToast(context, 'Moved to Study', undo: () => moveBack());
/// showHoloToast(context, 'Summary ready', onTap: () => context.push(...));
/// ref.read(glassToastsProvider).show('Exported 3 files');   // from a notifier
/// ```
///
/// The toasts are drawn by a single [ToastHost] (toast_host.dart) installed
/// once in `MaterialApp.builder`.

/// What the toast is about; picks the icon tile, its colour and the default
/// visible time. Inferred from the wording when not given ([inferToastKind]).
enum ToastKind { success, delete, ai, error, info }

/// A button on the toast (≥ 44 dp). Pressing it runs [onPressed] and closes
/// the toast.
@immutable
class ToastAction {
  const ToastAction(this.label, this.onPressed);
  final String label;
  final VoidCallback onPressed;
}

/// One toast's content. [id] is the capsule (stable when a newer toast
/// replaces its content in place); [contentId] changes with every content.
@immutable
class HoloToast {
  const HoloToast({
    required this.id,
    required this.contentId,
    required this.message,
    required this.kind,
    required this.duration,
    this.sub,
    this.action,
    this.undo,
    this.undoLabel = 'Undo',
    this.onTap,
    this.origin,
    this.solid = false,
  });

  final int id;
  final int contentId;
  final String message;
  final String? sub;
  final ToastKind kind;
  final ToastAction? action;

  /// When set, the toast shows an [undoLabel] pill with a countdown ring.
  final VoidCallback? undo;
  final String undoLabel;
  final VoidCallback? onTap;

  /// The control the toast grows out of (and shrinks back into). Null → the
  /// host's default origin (Home's Record pill, via `ToastAnchor(origin:)`).
  final GlobalKey? origin;

  /// Always draw the solid capsule (e.g. shown over a sheet the host can't
  /// see). The host also goes solid by itself over solid anchors and under
  /// reduce transparency.
  final bool solid;

  /// Visible time; the Undo ring drains over it.
  final Duration duration;

  /// True when the toast has something to act on (an action or Undo); such a
  /// toast is never replaced in place and survives a tap elsewhere.
  bool get hasAction => action != null || undo != null;

  /// Text read by TalkBack.
  String get announcement {
    final b = StringBuffer(message);
    if (sub != null && sub!.isNotEmpty) b.write('. $sub');
    if (undo != null) {
      b.write('. $undoLabel available');
    } else if (action != null) {
      b.write('. ${action!.label} available');
    }
    return b.toString();
  }
}

/// Returned by [GlassToasts.show]; closes that toast later (e.g. a
/// "Exporting…" info toast when the export finishes).
class ToastHandle {
  ToastHandle._(this._controller, this._id);
  final GlassToasts _controller;
  int _id;

  /// The capsule id. If a newer toast replaced this one in place, the handle
  /// refers to the same capsule (now showing the newer content). A toast
  /// waiting behind an Undo gets its capsule id when it shows.
  int get id => _id;

  /// False while the toast waits behind an Undo toast ([GlassToasts.queued]).
  bool get isShowing => _controller.toasts.any((t) => t.id == _id);

  void dismiss() => _controller.dismiss(id);
}

/// Wording rules: "Summary ready…" /
/// "… is ready" → ai; "Couldn't / Can't / Failed / Error…" → error;
/// "Deleted / Removed…" or "… deleted / discarded" → delete; "… first",
/// "Opening… / Sharing…", "… cancelled" → info; everything else → success.
ToastKind inferToastKind(String message) {
  final m = message.trim();
  if (RegExp(r'^summary ready|["”] is (ready|transcribed)$', caseSensitive: false).hasMatch(m)) {
    return ToastKind.ai;
  }
  if (RegExp(r"^(couldn|can[’']t|failed|error)", caseSensitive: false).hasMatch(m)) return ToastKind.error;
  if (RegExp(r'^(deleted|removed)|(deleted|discarded)$', caseSensitive: false).hasMatch(m)) {
    return ToastKind.delete;
  }
  if (RegExp(r'first$|^put the cursor|^opening|^sharing|cancelled$', caseSensitive: false).hasMatch(m)) {
    return ToastKind.info;
  }
  return ToastKind.success;
}

/// Visible time: success 3.2 s · info 4 s · ai 5 s ·
/// delete 5 s · error 6 s; with an action at least 4.5 s; with Undo 5 s.
Duration toastDurationFor(ToastKind kind, {bool hasAction = false, bool hasUndo = false}) {
  if (hasUndo) return const Duration(milliseconds: 5000);
  final base = switch (kind) {
    ToastKind.success => HoloMotion.toastVisibleSuccess,
    ToastKind.info => HoloMotion.toastVisibleInfo,
    ToastKind.ai => HoloMotion.toastVisibleAi,
    ToastKind.delete => HoloMotion.toastVisibleDelete,
    ToastKind.error => HoloMotion.toastVisibleError,
  };
  const minWithAction = Duration(milliseconds: 4500);
  return hasAction && base < minWithAction ? minWithAction : base;
}

/// The toast queue. Pure state: the [ToastHost] animates it.
///
/// Rules:
/// - A new toast **replaces** the front one in place when the front has
///   nothing to act on (and the stack isn't expanded or being dragged).
/// - Otherwise it **stacks** in front; at most [maxVisible] are kept, and the
///   oldest toast *without* Undo goes first, so a background "Summary ready"
///   never evicts a pending Undo.
/// - While an Undo toast is live, a newer toast **without** Undo waits in a
///   queue instead of covering it. However the last Undo
///   leaves (its time runs out, Undo, a swipe), the waiting toasts show
///   [queueDelay] later, oldest first, by the two rules above. A toast shown
///   in that gap (the "Restored…" an Undo causes) stays up for
///   [readableFor] first. A newer Undo toast never waits.
class GlassToasts extends ChangeNotifier {
  GlassToasts();

  /// Looks up the controller of the [ToastHost] above [context]; falls back to
  /// [glassToastsProvider] in the nearest `ProviderScope`.
  static GlassToasts of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<GlassToastsScope>();
    if (scope != null) return scope.controller;
    return ProviderScope.containerOf(context, listen: false).read(glassToastsProvider);
  }

  static const int maxVisible = 3;

  /// Waiting toasts show this long after the last Undo toast leaves (its
  /// 180 ms exit).
  static const Duration queueDelay = Duration(milliseconds: 200);

  /// A toast shown while others wait is readable this long before a waiting
  /// one replaces it.
  static const Duration readableFor = Duration(milliseconds: 1200);

  final List<HoloToast> _toasts = [];
  final List<(HoloToast, ToastHandle)> _queue = [];
  int _seq = 0;
  bool _expanded = false;
  int? _draggingId;
  Timer? _flushTimer;
  Timer? _readTimer;
  int? _readContentId;

  /// Live toasts, newest (front) first.
  List<HoloToast> get toasts => List.unmodifiable(_toasts);

  /// Toasts waiting for the live Undo toast(s) to leave, oldest first.
  List<HoloToast> get queued => [for (final q in _queue) q.$1];

  bool get _undoLive => _toasts.any((t) => t.undo != null);

  /// The stack is spread into a list (timers paused).
  bool get expanded => _expanded;

  /// Shows a toast. [kind] is inferred from [message] when null. [undo] adds
  /// an [undoLabel] pill with a 5 s countdown ring (and makes the toast an
  /// action toast). [duration] overrides the visible time.
  ToastHandle show(
    String message, {
    ToastKind? kind,
    String? sub,
    ToastAction? action,
    VoidCallback? undo,
    String undoLabel = 'Undo',
    VoidCallback? onTap,
    GlobalKey? origin,
    Duration? duration,
    bool solid = false,
  }) {
    final k = kind ?? inferToastKind(message);
    final hasUndo = undo != null;
    final next = HoloToast(
      id: 0,
      contentId: ++_seq,
      message: message,
      sub: (sub == null || sub.isEmpty) ? null : sub,
      kind: k,
      action: hasUndo ? null : action,
      undo: undo,
      undoLabel: undoLabel,
      onTap: onTap,
      origin: origin,
      solid: solid,
      duration: duration ?? toastDurationFor(k, hasAction: action != null, hasUndo: hasUndo),
    );

    if (!hasUndo && _undoLive) {
      final handle = ToastHandle._(this, ++_seq);
      _queue.add((next, handle));
      return handle;
    }
    final id = _place(next);
    if (_queue.isNotEmpty && !hasUndo) {
      _readContentId = next.contentId;
      _readTimer?.cancel();
      _readTimer = Timer(readableFor, () {
        _readContentId = null;
        _flush();
      });
    }
    notifyListeners();
    return ToastHandle._(this, id);
  }

  /// Puts [next] on screen (replace in place or stack); returns its capsule id.
  int _place(HoloToast next) {
    final front = _toasts.isEmpty ? null : _toasts.first;
    if (front != null && !front.hasAction && !_expanded && _draggingId != front.id) {
      _toasts[0] = _withId(next, front.id);
      return front.id;
    }

    final t = _withId(next, ++_seq);
    _toasts.insert(0, t);
    while (_toasts.length > maxVisible) {
      final older = _toasts.sublist(1).reversed;
      final drop = older.firstWhere((x) => x.undo == null, orElse: () => _toasts.last);
      _toasts.remove(drop);
    }
    return t.id;
  }

  /// After the last Undo toast left: show the waiting toasts [queueDelay] later.
  void _scheduleFlush() {
    if (_queue.isEmpty || _undoLive || (_flushTimer?.isActive ?? false)) return;
    _flushTimer = Timer(queueDelay, _flush);
  }

  void _flush() {
    if (_queue.isEmpty || _undoLive) return;
    // The front was shown while these waited: the read timer flushes later.
    if (_readContentId != null && _toasts.isNotEmpty && _toasts.first.contentId == _readContentId) return;
    while (_queue.isNotEmpty && !_undoLive) {
      final (t, handle) = _queue.removeAt(0);
      handle._id = _place(t);
    }
    if (_queue.isEmpty) _clearQueueTimers();
    notifyListeners();
  }

  void _clearQueueTimers() {
    _flushTimer?.cancel();
    _readTimer?.cancel();
    _flushTimer = _readTimer = null;
    _readContentId = null;
  }

  /// [show] with an Undo pill (5 s ring).
  ToastHandle undo(
    String message,
    VoidCallback onUndo, {
    ToastKind? kind,
    String? sub,
    String label = 'Undo',
    GlobalKey? origin,
  }) =>
      show(message, kind: kind, sub: sub, undo: onUndo, undoLabel: label, origin: origin);

  /// Closes toast [id] (no-op if it is gone). A toast still waiting behind
  /// an Undo (its handle's id) is taken out of the queue: it never shows.
  void dismiss(int id) {
    final waiting = _queue.indexWhere((q) => q.$2.id == id);
    if (waiting >= 0) {
      _queue.removeAt(waiting);
      if (_queue.isEmpty) _clearQueueTimers();
      return;
    }
    final before = _toasts.length;
    _toasts.removeWhere((t) => t.id == id);
    if (_toasts.length == before) return;
    if (_toasts.length < 2) _expanded = false;
    if (_draggingId == id) _draggingId = null;
    _scheduleFlush();
    notifyListeners();
  }

  /// Closes every toast (exit animation) and empties the queue.
  void hideAll() {
    _queue.clear();
    _clearQueueTimers();
    if (_toasts.isEmpty) return;
    _toasts.clear();
    _expanded = false;
    _draggingId = null;
    notifyListeners();
  }

  /// Closes the toasts that have nothing to act on (a tap elsewhere).
  void dismissPassive() {
    final before = _toasts.length;
    _toasts.removeWhere((t) => !t.hasAction);
    if (_toasts.length == before) return;
    if (_toasts.length < 2) _expanded = false;
    _scheduleFlush();
    notifyListeners();
  }

  @override
  void dispose() {
    _clearQueueTimers();
    super.dispose();
  }

  /// Spreads / collapses the stack. Only spreads with 2+ toasts.
  void setExpanded(bool value) {
    final v = value && _toasts.length > 1;
    if (v == _expanded) return;
    _expanded = v;
    notifyListeners();
  }

  /// Runs the Undo of toast [id] and closes it.
  void runUndo(int id) {
    final t = _find(id);
    if (t?.undo == null) return;
    dismiss(id);
    t!.undo!();
  }

  /// Runs the action of toast [id] and closes it.
  void runAction(int id) {
    final t = _find(id);
    if (t?.action == null) return;
    dismiss(id);
    t!.action!.onPressed();
  }

  /// Runs the onTap of toast [id] and closes it.
  void runTap(int id) {
    final t = _find(id);
    if (t?.onTap == null) return;
    dismiss(id);
    t!.onTap!();
  }

  /// The host reports a finger dragging toast [id] (null when released), so
  /// a toast arriving mid-swipe stacks instead of replacing it.
  void setDragging(int? id) => _draggingId = id;

  HoloToast? _find(int id) {
    for (final t in _toasts) {
      if (t.id == id) return t;
    }
    return null;
  }

  static HoloToast _withId(HoloToast t, int id) => HoloToast(
        id: id,
        contentId: t.contentId,
        message: t.message,
        sub: t.sub,
        kind: t.kind,
        action: t.action,
        undo: t.undo,
        undoLabel: t.undoLabel,
        onTap: t.onTap,
        origin: t.origin,
        solid: t.solid,
        duration: t.duration,
      );
}

/// The app-wide toast queue, for code without a [BuildContext] (notifiers,
/// services). The [ToastHost] draws this controller unless given another.
final glassToastsProvider = Provider<GlassToasts>((ref) {
  final c = GlassToasts();
  ref.onDispose(c.dispose);
  return c;
});

/// Exposes the host's controller to [GlassToasts.of]. Inserted by
/// [ToastHost]; not needed elsewhere.
class GlassToastsScope extends InheritedWidget {
  const GlassToastsScope({super.key, required this.controller, required super.child});
  final GlassToasts controller;

  @override
  bool updateShouldNotify(GlassToastsScope oldWidget) => oldWidget.controller != controller;
}

/// Shows a glass toast from any widget. See [GlassToasts.show].
ToastHandle showHoloToast(
  BuildContext context,
  String message, {
  ToastKind? kind,
  String? sub,
  ToastAction? action,
  VoidCallback? undo,
  String undoLabel = 'Undo',
  VoidCallback? onTap,
  GlobalKey? origin,
  Duration? duration,
  bool solid = false,
}) =>
    GlassToasts.of(context).show(
      message,
      kind: kind,
      sub: sub,
      action: action,
      undo: undo,
      undoLabel: undoLabel,
      onTap: onTap,
      origin: origin,
      duration: duration,
      solid: solid,
    );
