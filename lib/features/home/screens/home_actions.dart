part of 'home_screen.dart';

/// Home's row and folder actions (R9): a drop on a folder chip or on another
/// row, the row quick menu, the swipe / quick-menu / TalkBack delete with
/// Undo, the "+ New folder" chip and the select-mode Delete. A part of
/// home_screen.dart, so the screen's private state stays private.
mixin _HomeActions on ConsumerState<HomeScreen> {
  // From the screen.
  List<RecordingRow> get _rows;
  Map<String, GlobalKey> get _rowKeys;
  Map<String, GlobalKey> get _chipKeys;
  GlobalKey get _newFolderKey;
  bool get _selectionMode;
  void _enterSelection([String? id]);
  void _exitSelection();
  Map<String, Rect> _rects(Map<String, GlobalKey> keys);

  final Map<String, DustDissolveController> _dust = {};
  final Set<String> _collapsed = {};
  /// Swiped-away recordings waiting for their Undo toast to leave (still in
  /// the DB, shown collapsed, left out of counts) → their commit.
  final Map<String, Recording> _pendingDeletes = {};
  final Map<String, VoidCallback> _pendingCommits = {};
  /// Bumped by an Undo so the row comes back with a fresh dust + swipe state.
  final Map<String, int> _rowGen = {};
  /// Rows deleted by a swipe to the left: their dust sweeps leftward too.
  final Set<String> _dustMirror = {};

  void _commitPendingDeletes() {
    for (final c in _pendingCommits.values.toList()) {
      c();
    }
  }

  Future<void> _dropOnFolder(List<String> ids, String folder) async {
    final recs = _rows.where((r) => ids.contains(r.recording.id)).map((r) => r.recording).toList();
    final prev = await ref.read(folderProvider.notifier).moveRecordings(recs, folder);
    if (!mounted) return;
    if (_selectionMode) _exitSelection();
    if (prev.isEmpty) {
      showHoloToast(context, 'Already in $folder', kind: ToastKind.info);
      return;
    }
    showHoloToast(
      context,
      recs.length == 1 ? 'Moved to $folder' : 'Moved ${plural(prev.length, 'recording')} to $folder',
      kind: ToastKind.success,
      origin: _chipKeys[folder],
      undo: () => ref.read(folderProvider.notifier).restoreFolders(prev),
    );
  }

  Future<void> _dropOnRow(List<String> ids, String otherId) async {
    final folders = ref.read(folderProvider.notifier);
    final name = uniqueFolderName(ref.read(folderProvider).folders);
    final recs = _rows
        .where((r) => ids.contains(r.recording.id) || r.recording.id == otherId)
        .map((r) => r.recording)
        .toList();
    await folders.create(name);
    final prev = await folders.moveRecordings(recs, name);
    if (!mounted) return;
    if (_selectionMode) _exitSelection();
    showHoloToast(
      context,
      'New folder with ${plural(recs.length, 'recording')}',
      sub: '“$name”: rename it from the folder chip',
      kind: ToastKind.success,
      undo: () async {
        await folders.restoreFolders(prev);
        await folders.delete(name, moveToDefault: true);
      },
    );
  }

  /// Runs a quick-menu item on the row (looked up again: it may have changed
  /// while the menu was open). Trays grow out of the row.
  void _quickPick(String id, QuickMenuItem item) {
    if (!mounted) return;
    final row = _rows.where((r) => r.recording.id == id).firstOrNull;
    if (row == null || _pendingDeletes.containsKey(id)) return;
    final origin = _rowKeys[id]?.currentContext;
    switch (item) {
      case QuickMenuItem.select:
        _enterSelection(id);
      case QuickMenuItem.rename:
        _renameRow(row);
      case QuickMenuItem.move:
        showMoveTray(context, ref, recordings: [row.recording], origin: origin);
      case QuickMenuItem.tags:
        showTagTray(context, ref, recordings: [row.recording], origin: origin);
      case QuickMenuItem.share:
        shareRecordingAsText(context, ref, row.recording, row.transcript);
      case QuickMenuItem.delete:
        // D35: like the swipe, dust + Undo, no confirm.
        _swipeDelete(row.recording);
    }
  }

  /// Swipe right / quick menu / TalkBack: the rename tray, title selected.
  void _renameRow(RecordingRow row) =>
      showRenameRecordingTray(context, ref, row.recording, origin: _rowKeys[row.recording.id]?.currentContext);

  // ---------------------------------------------------------------------------
  // Swipe left / quick-menu Delete / TalkBack Delete: dust, then "Deleted 1
  // recording" with Undo and no confirm (D34, D35). The row
  // stays in the DB until the toast leaves (or the app goes to the
  // background). [mirror]: the row went off to the left, so the dust sweeps
  // leftward after it.
  // ---------------------------------------------------------------------------

  Future<void> _swipeDelete(Recording recording, {bool mirror = false}) async {
    final id = recording.id;
    if (_pendingDeletes.containsKey(id)) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final toasts = GlassToasts.of(context);
    // Outlives Home, so an import under way doesn't transcribe it.
    final waiting = container.read(deletesWaitingForUndoProvider)..add(id);
    setState(() {
      _pendingDeletes[id] = recording;
      if (mirror) _dustMirror.add(id);
    });
    // Out of the upload line now (the row stays in the DB until the toast
    // leaves); Undo puts it back.
    final transcription = container.read(backgroundTranscriptionProvider.notifier);
    final wasQueued = transcription.cancelQueued(id);
    final dust = _dust[id];
    if (dust != null && dust.isAttached) {
      await dust.dissolve(onGap: () {
        if (mounted) setState(() => _collapsed.add(id));
      });
    }
    if (!mounted) {
      await _deleteForever(container, [recording]);
      waiting.remove(id);
      return;
    }
    setState(() => _collapsed.add(id));

    var settled = false;
    late final ToastHandle handle;
    late final VoidCallback onToasts;
    Future<void> commit() async {
      if (settled) return;
      settled = true;
      toasts.removeListener(onToasts);
      _pendingCommits.remove(id);
      await _deleteForever(container, [recording]);
      waiting.remove(id);
    }

    onToasts = () {
      if (handle.isShowing) return;
      toasts.removeListener(onToasts);
      Future.delayed(const Duration(milliseconds: 100), commit);
    };
    handle = showHoloToast(
      context,
      'Deleted 1 recording',
      kind: ToastKind.delete,
      undo: () {
        if (settled) return;
        settled = true;
        toasts.removeListener(onToasts);
        _pendingCommits.remove(id);
        waiting.remove(id);
        unawaited(wasQueued.then((queued) {
          if (queued) return transcription.startTranscription(id);
        }));
        if (!mounted) return;
        setState(() {
          _pendingDeletes.remove(id);
          _collapsed.remove(id);
          _dustMirror.remove(id);
          _dust[id] = DustDissolveController();
          _rowGen[id] = (_rowGen[id] ?? 0) + 1;
        });
      },
    );
    _pendingCommits[id] = () {
      unawaited(commit());
      if (handle.isShowing) handle.dismiss();
    };
    toasts.addListener(onToasts);
  }

  /// Removes recordings and their audio for good (no `ref`: this also runs
  /// after Home is gone).
  static Future<void> _deleteForever(ProviderContainer container, List<Recording> recordings) async {
    final db = container.read(databaseProvider);
    for (final r in recordings) {
      await db.deleteRecording(r.id);
      try {
        final f = File(r.audioFilePath);
        if (await f.exists()) await f.delete();
      } on FileSystemException catch (e) {
        // The recording is gone either way; a file that won't delete only stays on disk.
        if (kDebugMode) debugPrint('[Delete] audio file left behind: ${e.osError?.message ?? e.message}');
      }
    }
    container.invalidate(recordingsProvider);
    container.invalidate(storageStatsProvider);
    container.invalidate(deviceStorageProvider); // the "Storage almost full" figure
  }

  // ---------------------------------------------------------------------------
  // "+ New folder" chip: the New folder tray; the new chip lands
  // just before "+", is selected and scrolled into view; Undo removes the
  // folder (anything moved in goes to Default) and restores the filter.
  // ---------------------------------------------------------------------------

  Future<void> _newFolderFromChip() async {
    final before = ref.read(libraryFilterProvider);
    final name = await askNewFolder(context, origin: _newFolderKey.currentContext, markUsed: false);
    if (name == null || !mounted) return;
    final filter = ref.read(libraryFilterProvider.notifier);
    filter.setFolder(name);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _chipKeys[name]?.currentContext;
      if (chip == null || !chip.mounted) return;
      Scrollable.ensureVisible(
        chip,
        duration: context.motionDuration(HoloMotion.m),
        curve: HoloMotion.out,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
    final folders = ref.read(folderProvider.notifier);
    showHoloToast(
      context,
      'Created folder “$name”',
      kind: ToastKind.success,
      origin: _chipKeys[name],
      undo: () async {
        if (!folders.exists(name)) return;
        final wasOn = ref.read(libraryFilterProvider).folder == name;
        await folders.delete(name, moveToDefault: true);
        if (!mounted || !wasOn) return;
        final back = before.folder;
        filter.restore(back == null || folders.exists(back) ? before : before.copyWith(folder: null));
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Delete: confirm, dust, then forever (D8)
  // ---------------------------------------------------------------------------

  Future<void> _deleteRecordings(List<Recording> recordings) async {
    recordings = recordings.where((r) => !_pendingDeletes.containsKey(r.id)).toList();
    if (recordings.isEmpty) return;
    final ok = await confirmDeleteRecordings(context, recordings);
    if (!ok || !mounted) return;
    final visibleRects = _rects(_rowKeys);
    final toDust = recordings.where((r) => visibleRects.containsKey(r.id) && _dust[r.id]?.isAttached == true).take(5).toList();
    final reduce = context.reduceMotion;
    final futures = <Future<void>>[];
    for (var i = 0; i < toDust.length; i++) {
      final id = toDust[i].id;
      futures.add(Future.delayed(Duration(milliseconds: reduce ? 0 : i * 60), () {
        final c = _dust[id];
        if (c == null || !c.isAttached) return Future<void>.value();
        return c.dissolve(onGap: () => setState(() => _collapsed.add(id)));
      }));
    }
    for (final r in recordings) {
      if (!toDust.contains(r)) _collapsed.add(r.id);
    }
    setState(() {});
    await Future.wait(futures);
    if (!mounted) return;
    await _deleteForever(ProviderScope.containerOf(context, listen: false), recordings);
    if (!mounted) return;
    if (_selectionMode) _exitSelection();
    showHoloToast(context, 'Deleted ${plural(recordings.length, 'recording')}', kind: ToastKind.delete);
  }
}
