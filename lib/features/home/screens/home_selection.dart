import 'package:flutter/widgets.dart';

import '../../../core/motion/motion.dart';

/// Home's selection (R9): select mode, the picked rows, and v1's
/// long-press-and-drag in select mode that picks the rows under the finger.
/// Home rebuilds on every change.
class HomeSelection extends ChangeNotifier {
  bool _active = false;
  bool _dragSelecting = false;
  bool _dragSelectAdd = true;
  final Set<String> _ids = {};

  /// Select mode is on (the top bar and the dock show the selection).
  bool get active => _active;

  /// A hold in select mode is picking the rows it slides over.
  bool get dragSelecting => _dragSelecting;

  int get count => _ids.length;
  bool contains(String id) => _ids.contains(id);
  List<String> toList() => _ids.toList();

  /// Select mode, with [id] picked when given.
  void enter([String? id]) {
    _active = true;
    if (id != null) _ids.add(id);
    notifyListeners();
  }

  void exit() {
    _active = false;
    _ids.clear();
    notifyListeners();
  }

  void toggle(String id) {
    if (!_ids.remove(id)) _ids.add(id);
    notifyListeners();
  }

  /// Select mode with [ids] picked too (folder sheet "Select all in folder").
  void selectAll(Iterable<String> ids) {
    _active = true;
    _ids.addAll(ids);
    notifyListeners();
  }

  /// The top bar's "Select all": picks [all], or clears the picks when every
  /// one of [all] is picked already ("Deselect all").
  void toggleAll(Set<String> all) {
    if (_ids.containsAll(all)) {
      _ids.clear();
    } else {
      _ids.addAll(all);
    }
    notifyListeners();
  }

  /// A hold on a row that isn't picked (select mode): picks it, and the
  /// finger's slide picks more ([dragSelectAt]).
  void startDragSelect(String id) {
    _dragSelecting = true;
    _dragSelectAdd = true;
    _ids.add(id);
    notifyListeners();
  }

  /// The finger is at [pos]: picks the row under it ([rowRects], global).
  void dragSelectAt(Offset pos, Map<String, Rect> rowRects) {
    for (final e in rowRects.entries) {
      if (!e.value.contains(pos)) continue;
      final has = _ids.contains(e.key);
      if (_dragSelectAdd && !has) {
        HoloHaptics.selection();
        _ids.add(e.key);
        notifyListeners();
      }
      break;
    }
  }

  void endDragSelect() {
    _dragSelecting = false;
    notifyListeners();
  }

  /// Forgets picks of rows that are gone. No rebuild: Home calls this while
  /// it builds.
  void retainOnly(Set<String> ids) => _ids.removeWhere((k) => !ids.contains(k));
}
