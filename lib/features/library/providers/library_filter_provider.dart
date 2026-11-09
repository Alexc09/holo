import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' show SmartList;

/// What Home shows: a folder (null = All), an optional smart list and a set of
/// tags a recording must ALL carry. Shared between Home (chips, Tags ▾) and
/// the Library page (folder rows, smart lists, tag chips), so tapping a
/// folder on the Library page filters Home when you come back.
class LibraryFilter {
  final String? folder;
  final SmartList? smartList;
  final Set<String> tags;

  const LibraryFilter({this.folder, this.smartList, this.tags = const {}});

  bool get isAll => folder == null && smartList == null && tags.isEmpty;

  LibraryFilter copyWith({
    Object? folder = _keep,
    Object? smartList = _keep,
    Set<String>? tags,
  }) =>
      LibraryFilter(
        folder: folder == _keep ? this.folder : folder as String?,
        smartList: smartList == _keep ? this.smartList : smartList as SmartList?,
        tags: tags ?? this.tags,
      );

  static const _keep = Object();
}

class LibraryFilterNotifier extends Notifier<LibraryFilter> {
  @override
  LibraryFilter build() => const LibraryFilter();

  /// Folder chips / Library folder rows (clears the smart list, keeps tags).
  void setFolder(String? folder) => state = state.copyWith(folder: folder, smartList: null);

  /// Library smart lists (shows all folders, clears tags).
  void setSmartList(SmartList? list) =>
      state = LibraryFilter(folder: null, smartList: list, tags: const {});

  void toggleTag(String tag) {
    final next = Set<String>.from(state.tags);
    if (!next.remove(tag)) next.add(tag);
    state = state.copyWith(tags: next);
  }

  void setTags(Set<String> tags) => state = state.copyWith(tags: Set<String>.from(tags));
  void clearTags() => state = state.copyWith(tags: const {});
  void clearSmartList() => state = state.copyWith(smartList: null);
  void clearAll() => state = const LibraryFilter();

  /// Puts back an earlier filter (an Undo).
  void restore(LibraryFilter filter) => state = filter;

  /// A renamed/deleted folder stops being the filter.
  void folderRenamed(String from, String to) {
    if (state.folder == from) state = state.copyWith(folder: to);
  }

  void folderRemoved(String folder) {
    if (state.folder == folder) state = state.copyWith(folder: null);
  }
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilter>(LibraryFilterNotifier.new);

/// "Select all in folder" picked in the folder sheet of the Library page or
/// All folders: Home, under those pages, opens
/// the folder and starts select mode with its recordings ticked. Each request
/// is a new record ([seq]), so asking twice for the same folder still fires.
class FolderSelectAllRequest extends Notifier<({String folder, int seq})?> {
  @override
  ({String folder, int seq})? build() => null;

  void request(String folder) => state = (folder: folder, seq: (state?.seq ?? 0) + 1);
}

final folderSelectAllRequestProvider =
    NotifierProvider<FolderSelectAllRequest, ({String folder, int seq})?>(FolderSelectAllRequest.new);

extension SmartListLabel on SmartList {
  String get label => switch (this) {
        SmartList.needsSummary => 'Needs a summary',
        SmartList.inProgress => 'Transcribing',
        SmartList.failed => 'Didn’t finish',
        SmartList.notTranscribed => 'Not transcribed',
        SmartList.thisWeek => 'This week',
      };
}
