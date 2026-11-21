import '../../../core/database/app_database.dart';

/// The tags on the recordings a tag tray is for: each tag once, in the order
/// it was first added, with how many of those recordings carry it.
class TagsOnRecordings {
  const TagsOnRecordings({required this.recordingCount, required this.counts});

  final int recordingCount;

  /// tag → how many of the recordings carry it (insertion order).
  final Map<String, int> counts;

  Iterable<String> get tags => counts.keys;
  bool get isEmpty => counts.isEmpty;
  int countOf(String tag) => counts[tag] ?? 0;
  bool isOnAll(String tag) => countOf(tag) == recordingCount;
}

/// What the tag tray opens with: the tags already on the recordings, and
/// the tags the user can pick (the allowed tags plus every tag in the
/// library, minus those already on every recording).
typedef TagTrayStart = ({TagsOnRecordings on, List<String> pickable});

/// What the user chose in the tag tray.
class TagTrayChoice {
  const TagTrayChoice({this.picked = const [], this.typed = const [], this.remove = const {}});

  /// Existing tags tapped in "Tap to pick".
  final List<String> picked;

  /// New tags typed in the field, as typed.
  final List<String> typed;

  /// Tags to take off every recording.
  final Set<String> remove;

  /// Typed tags are saved lowercase, as the recording page always did.
  List<String> get typedNames => {for (final t in typed) t.toLowerCase()}.toList();

  /// Every tag to add, once; a tag marked for removal is never added.
  List<String> get add => {...picked, ...typedNames}.where((t) => !remove.contains(t)).toList();

  bool get isEmpty => add.isEmpty && remove.isEmpty;
}

/// What a tag tray change did, for the toast and its Undo.
class TagChange {
  const TagChange({required this.added, required this.removed, required this.addedRowIds, required this.removedRows});

  /// Tags that went onto at least one recording.
  final List<String> added;

  /// Tags taken off at least one recording.
  final List<String> removed;

  final List<int> addedRowIds;
  final List<RecordingTag> removedRows;

  bool get isEmpty => added.isEmpty && removed.isEmpty;
}

/// The tag tray's toast message for [change].
String tagChangeMessage(TagChange change) {
  String tags(int n) => '$n tag${n == 1 ? '' : 's'}';
  final (added, removed) = (change.added, change.removed);
  if (removed.isEmpty) return added.length == 1 ? 'Tagged “${added.single}”' : 'Added ${tags(added.length)}';
  if (added.isEmpty) return removed.length == 1 ? 'Removed “${removed.single}”' : 'Removed ${tags(removed.length)}';
  return 'Added ${tags(added.length)}, removed ${removed.length}';
}

/// The tag tray's work (recording page "Add tag", Home select mode › Tag,
/// hold a row › Tags): what it opens with, applying the user's choice to
/// one or more recordings, and Undo.
class TagTrayActions {
  TagTrayActions(this.db, {required this.saveAllowedTags});

  final AppDatabase db;

  /// Saves Settings › Tags' allowed list (hand-typed tags join it).
  final Future<void> Function(List<String> allowedTags) saveAllowedTags;

  Future<TagTrayStart> start(List<String> recordingIds, {required List<String> allowedTags}) async {
    final rows = await db.getTagsForRecordings(recordingIds);
    final carriers = <String, Set<String>>{};
    for (final row in rows) {
      carriers.putIfAbsent(row.tag, () => {}).add(row.recordingId);
    }
    final on = TagsOnRecordings(
      recordingCount: recordingIds.toSet().length,
      counts: {for (final e in carriers.entries) e.key: e.value.length},
    );
    final library = await db.getAllDistinctTags();
    final pickable = {...allowedTags, ...library}.where((t) => !on.isOnAll(t)).toList();
    return (on: on, pickable: pickable);
  }

  /// Adds the chosen tags to every recording that doesn't have them and
  /// removes the chosen ones from every recording that has them.
  Future<TagChange> apply(List<String> recordingIds, TagTrayChoice choice, {required List<String> allowedTags}) async {
    final newAllowed = choice.typedNames.where((t) => !allowedTags.contains(t) && !choice.remove.contains(t)).toList();
    if (newAllowed.isNotEmpty) await saveAllowedTags([...allowedTags, ...newAllowed]);

    final rows = await db.getTagsForRecordings(recordingIds);
    final have = <String, Set<String>>{};
    for (final row in rows) {
      have.putIfAbsent(row.recordingId, () => {}).add(row.tag);
    }
    final toAdd = choice.add;
    final add = <String, List<String>>{
      for (final id in recordingIds.toSet()) id: toAdd.where((t) => !(have[id]?.contains(t) ?? false)).toList(),
    }..removeWhere((_, tags) => tags.isEmpty);
    final removedRows = rows.where((r) => choice.remove.contains(r.tag)).toList();
    final addedRowIds = await db.changeTags(add: add, removeIds: removedRows.map((r) => r.id));
    final addedNames = {for (final tags in add.values) ...tags};
    return TagChange(
      added: toAdd.where(addedNames.contains).toList(),
      removed: {for (final r in removedRows) r.tag}.toList(),
      addedRowIds: addedRowIds,
      removedRows: removedRows,
    );
  }

  Future<void> undo(TagChange change) => db.undoTagChange(addedIds: change.addedRowIds, removed: change.removedRows);
}
