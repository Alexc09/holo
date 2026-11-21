import 'package:flutter/material.dart';

/// A [SelectionArea] that Back, or a tap outside its text, only clears
/// (FEATURES.md: "Back button / tap-outside deselects text without
/// navigating away"); with nothing selected Back goes on as usual.
///
/// Why: a plain SelectionArea keeps its word and toolbar on an outside tap
/// (Flutter drops them on the web only), and the system Back went straight
/// to the page's PopScope, which closed the recording page (QA T8).
class ClearableSelectionArea extends StatefulWidget {
  const ClearableSelectionArea({super.key, required this.child});
  final Widget child;

  @override
  State<ClearableSelectionArea> createState() => _ClearableSelectionAreaState();
}

class _ClearableSelectionAreaState extends State<ClearableSelectionArea> {
  final _area = GlobalKey<SelectionAreaState>();
  bool _hasSelection = false;

  /// True when there was a selection to clear.
  bool _clear() {
    if (!_hasSelection) return false;
    final region = _area.currentState?.selectableRegion;
    region?.clearSelection();
    region?.hideToolbar();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final Widget area = TapRegion(
      // The toolbar and handles are in this group, so tapping Copy isn't
      // "outside".
      groupId: SelectableRegion,
      onTapOutside: (_) => _clear(),
      child: SelectionArea(
        key: _area,
        onSelectionChanged: (content) => _hasSelection = content != null && content.plainText.isNotEmpty,
        child: widget.child,
      ),
    );
    // A BackButtonListener is asked before the route's PopScope. It needs the
    // app's Router, which demos and widget tests without one don't have.
    if (Router.maybeOf(context)?.backButtonDispatcher == null) return area;
    return BackButtonListener(onBackButtonPressed: () async => _clear(), child: area);
  }
}
