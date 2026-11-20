// ToastQueue (R9): how the host mirrors the GlassToasts list into the
// capsules it draws. New toasts go in front, a replace in place keeps the
// capsule and announces the new content once, a toast that leaves the list
// stays (leaving) until its exit ends.
import 'package:flutter_test/flutter_test.dart';
import 'package:holo/core/widgets/glass_toasts.dart';
import 'package:holo/core/widgets/toast_queue.dart';

HoloToast _t(int id, int contentId, String message) => HoloToast(
      id: id,
      contentId: contentId,
      message: message,
      kind: ToastKind.info,
      duration: const Duration(seconds: 3),
    );

void main() {
  test('new toasts become entries, newest painted in front, each announced once', () {
    final q = ToastQueue();
    final seen = <String>[];
    q.sync([_t(1, 10, 'A')], onNewContent: (t) => seen.add(t.message));
    q.sync([_t(2, 11, 'B'), _t(1, 10, 'A')], onNewContent: (t) => seen.add(t.message));

    expect(q.z, [2, 1]);
    expect(q.entries[2]!.index, 0);
    expect(q.entries[1]!.index, 1, reason: 'the older toast moved one back in the stack');
    expect(seen, ['A', 'B'], reason: 'A was not announced again');
    expect(q.entries.values.any((e) => e.leaving), isFalse);
  });

  test('a replace in place keeps the capsule and announces the new content', () {
    final q = ToastQueue();
    final seen = <String>[];
    q.sync([_t(1, 10, 'Saving…')], onNewContent: (t) => seen.add(t.message));
    final entry = q.entries[1];
    q.sync([_t(1, 12, 'Saved')], onNewContent: (t) => seen.add(t.message));

    expect(q.z, [1]);
    expect(identical(q.entries[1], entry), isTrue, reason: 'same capsule, new content');
    expect(q.entries[1]!.toast.message, 'Saved');
    expect(seen, ['Saving…', 'Saved']);
  });

  test('a toast that left the list stays, leaving, until removed', () {
    final q = ToastQueue();
    q.sync([_t(1, 10, 'A')], onNewContent: (_) {});
    q.sync([_t(2, 11, 'B'), _t(1, 10, 'A')], onNewContent: (_) {});
    q.sync([_t(1, 10, 'A')], onNewContent: (_) {});

    expect(q.entries[2]!.leaving, isTrue);
    expect(q.entries[1]!.leaving, isFalse);
    expect(q.entries[1]!.index, 0);
    expect(q.z, [2, 1], reason: 'paint order is kept while it animates out');

    q.remove(2);
    expect(q.entries.keys, [1]);
    expect(q.z, [1]);
  });

  test('a leaving toast that comes back to the list stops leaving', () {
    final q = ToastQueue();
    final seen = <int>[];
    q.sync([_t(1, 10, 'A')], onNewContent: (t) => seen.add(t.contentId));
    q.sync(const [], onNewContent: (t) => seen.add(t.contentId));
    expect(q.entries[1]!.leaving, isTrue);

    q.sync([_t(1, 10, 'A')], onNewContent: (t) => seen.add(t.contentId));
    expect(q.entries[1]!.leaving, isFalse);
    expect(seen, [10], reason: 'content already announced is not announced again');
  });

  test('with GlassToasts: a plain toast replaces the front in place, one after an action toast stacks', () {
    final c = GlassToasts();
    final q = ToastQueue();
    final seen = <String>[];
    void sync() => q.sync(c.toasts, onNewContent: (t) => seen.add(t.message));

    c.show('Copied');
    sync();
    final firstId = q.z.single;
    c.show('No OpenAI key yet', action: ToastAction('Add key', () {}));
    sync();
    expect(q.z, [firstId], reason: 'no action on the front: replaced in place');
    expect(q.entries[firstId]!.toast.message, 'No OpenAI key yet');

    c.show('Exported 3 files');
    sync();
    expect(q.z.length, 2, reason: 'the front has an action: the new toast stacks in front of it');
    expect(q.entries[q.z.first]!.toast.message, 'Exported 3 files');
    expect(q.entries[firstId]!.index, 1);
    expect(seen, ['Copied', 'No OpenAI key yet', 'Exported 3 files']);
    c.dispose();
  });
}
