import 'glass_toasts.dart';

/// One capsule the host draws: a live toast, or one still animating out
/// ([leaving]) after the controller dropped it.
class ToastEntry {
  ToastEntry(this.toast, this.index);
  HoloToast toast;
  int index;
  bool leaving = false;
}

/// The [GlassToasts] list mirrored into the capsules `ToastHost` draws.
///
/// A toast stays an entry after it leaves the list (marked [ToastEntry.leaving])
/// until its exit animation ends and [remove] drops it. A toast replaced in
/// place keeps its entry (same id) and gets the new content; an entry that
/// comes back to the list stops leaving.
class ToastQueue {
  final Map<int, ToastEntry> entries = {};

  /// Ids in paint order, front (newest) first.
  final List<int> z = [];
  final Set<int> _announced = {};

  /// Mirrors [live] (front first). [onNewContent] runs once per content id
  /// the first time it is seen (a new toast or a replace in place).
  void sync(List<HoloToast> live, {required void Function(HoloToast) onNewContent}) {
    final ids = <int>{};
    for (var i = 0; i < live.length; i++) {
      final t = live[i];
      ids.add(t.id);
      final e = entries[t.id];
      if (e == null) {
        entries[t.id] = ToastEntry(t, i);
        z.insert(0, t.id);
      } else {
        e
          ..toast = t
          ..index = i
          ..leaving = false;
      }
      if (_announced.add(t.contentId)) {
        onNewContent(t);
      }
    }
    for (final e in entries.values) {
      if (!ids.contains(e.toast.id)) e.leaving = true;
    }
  }

  /// Drops [id] once its exit animation ended.
  void remove(int id) {
    entries.remove(id);
    z.remove(id);
  }
}
