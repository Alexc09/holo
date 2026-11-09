import 'package:flutter/widgets.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Runs a looping effect only while it can be seen:
/// at least one pixel on screen AND the app in the foreground.
///
/// The child sits under a [TickerMode] that follows that state, so any
/// `AnimationController.repeat()` inside it pauses and resumes by itself with
/// no extra code. [onActiveChanged] is there for work that is not a ticker
/// (timers, a 5 s auto-advance, image streams).
///
/// Only the app's few looping effects need this: the onboarding bold intro,
/// the empty-state glass mic, creatures inside an open model menu. Routes covered
/// by another opaque route are already muted by the Navigator.
///
/// Visibility is reported by `visibility_detector`, which batches updates
/// (500 ms by default), so a loop may run for up to that long after it scrolls
/// away. Lifecycle changes apply immediately.
class WhenVisible extends StatefulWidget {
  const WhenVisible({super.key, required this.child, this.onActiveChanged});

  final Widget child;

  /// Called with the new state whenever it changes (not on first build;
  /// the initial state is active).
  final ValueChanged<bool>? onActiveChanged;

  @override
  State<WhenVisible> createState() => _WhenVisibleState();
}

class _WhenVisibleState extends State<WhenVisible> {
  final Key _detectorKey = UniqueKey();
  late final AppLifecycleListener _lifecycle;
  bool _onScreen = true;
  bool _foreground = true;

  bool get _active => _onScreen && _foreground;

  @override
  void initState() {
    super.initState();
    _foreground = _isForeground(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) => _update(foreground: _isForeground(state)),
    );
  }

  static bool _isForeground(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  void _update({bool? onScreen, bool? foreground}) {
    if (!mounted) return;
    final was = _active;
    _onScreen = onScreen ?? _onScreen;
    _foreground = foreground ?? _foreground;
    if (_active == was) return;
    setState(() {});
    widget.onActiveChanged?.call(_active);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return VisibilityDetector(
      key: _detectorKey,
      onVisibilityChanged: (info) => _update(onScreen: info.visibleFraction > 0),
      child: TickerMode(enabled: _active, child: widget.child),
    );
  }
}
