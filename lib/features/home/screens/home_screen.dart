import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/dust_dissolve.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/scroll_blur_header.dart';
import '../../../core/widgets/toast_host.dart' show ToastRoom;
import '../../library/providers/library_filter_provider.dart';
import '../../library/services/folder_service.dart';
import '../../recording/providers/recorder_sheet_provider.dart';
import '../../recording/screens/open_recorder.dart' show openRecorderSheet;
import '../../recording/services/headless_recording_controller.dart';
import '../../recording/services/recording_host.dart';
import '../../settings/providers/settings_provider.dart' show settingsProvider;
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../transcription/providers/tag_provider.dart';
import '../../transcription/services/background_transcription_manager.dart';
import '../../voices/widgets/who_is_in.dart' show askWhoIsIn, currentSpeechModel;
import '../providers/recordings_provider.dart';
import '../../../core/services/device_storage.dart';
import '../providers/sort_order_provider.dart';
import '../widgets/date_sections.dart';
import '../widgets/folder_chip_rail.dart';
import '../widgets/holo_context_sheet.dart';
import '../widgets/home_banners.dart';
import '../widgets/home_drag.dart';
import '../widgets/home_empty_state.dart';
import '../widgets/home_formatting.dart';
import '../widgets/home_greeting.dart';
import '../widgets/home_search.dart';
import '../widgets/home_top_bar.dart';
import '../widgets/home_trays.dart';
import '../widgets/import_flow.dart';
import '../widgets/list_header.dart';
import '../widgets/pull_search_cue.dart';
import '../widgets/record_dock.dart';
import '../widgets/recording_bar.dart';
import '../widgets/recording_list_tile.dart';
import '../widgets/row_actions.dart';
import '../widgets/row_quick_menu.dart';
import '../widgets/row_swipe.dart';

export '../widgets/home_formatting.dart' show SortOrder;

/// Home: top bar · greeting · banners · folder chips · list
/// header · rows · docked Record pill. Search, selection and the long-hold
/// drag live here; every piece is its own widget under `widgets/`.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with TickerProviderStateMixin, WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _greeting = HomeGreetingController();
  final _tagsButtonKey = GlobalKey();
  bool _tagsOpen = false;
  /// The docked chrome's height (Record pill or selection bar, with the
  /// gesture inset); the list is clipped at its top edge.
  final _dockHeight = ValueNotifier<double>(0);
  final _listTopKey = GlobalKey();
  final Map<String, GlobalKey> _rowKeys = {};
  final Map<String, GlobalKey> _chipKeys = {};
  final Map<String, DustDissolveController> _dust = {};
  final Set<String> _collapsed = {};
  final Set<String> _selectedIds = {};
  final Set<String> _lifted = {};
  /// Row swipes: one row open at a time.
  final _swipes = RowSwipeGroup();
  /// Swiped-away recordings waiting for their Undo toast to leave (still in
  /// the DB, shown collapsed, left out of counts) → their commit.
  final Map<String, Recording> _pendingDeletes = {};
  final Map<String, VoidCallback> _pendingCommits = {};
  /// Bumped by an Undo so the row comes back with a fresh dust + swipe state.
  final Map<String, int> _rowGen = {};
  final _newFolderKey = GlobalKey();

  static const _renameAction = CustomSemanticsAction(label: 'Rename');
  static const _deleteAction = CustomSemanticsAction(label: 'Delete');

  late final RowDragController _drag;
  /// Long-press = style 2 "Slide to pick" (D33): the row's quick menu.
  late final _menu = RowQuickMenu(vsync: this);
  /// The current hold opened the quick menu (moves hover, the lift picks).
  bool _menuHold = false;
  /// Rows deleted by a swipe to the left: their dust sweeps leftward too.
  final Set<String> _dustMirror = {};
  late final _pull = PullToSearch(
    // Wherever the top bar offers search (an empty folder or library too).
    canStart: () => !_searching && !_selectionMode,
    onOpen: () => _openSearch(),
  );

  bool _searching = false;
  String _query = '';
  DateTime _queryAt = DateTime.fromMillisecondsSinceEpoch(0); // last edit (recent searches)
  bool _selecting = false;
  bool _dragSelecting = false;
  bool _dragSelectAdd = true;
  String? _hoverFolder;
  String? _hoverRow;
  bool _dragging = false;
  bool _routeVisible = true;
  bool _durationRepairDone = false;
  Animation<double>? _secondary;
  List<RecordingWithTranscript> _rows = const [];

  bool get _selectionMode => _selecting;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _swipes.addListener(_onSwipesChanged);
    _menu.addListener(_onSwipesChanged);
    _drag = RowDragController(
      vsync: this,
      overlayOf: () => Overlay.of(context),
      scrollController: _scroll,
      chipRects: () => _rects(_chipKeys),
      rowRects: () => _rects(_rowKeys),
      onTarget: _onDragTarget,
      onDropFolder: _dropOnFolder,
      onDropRow: _dropOnRow,
      onRelease: _holdReleased,
      onFinished: () => setState(() {
        _lifted.clear();
        _dragging = false;
        _hoverFolder = null;
        _hoverRow = null;
      }),
    );
    // Stale importing/transcribing rows from a killed app become "failed"
    // before the first job starts (D2).
    Future.microtask(() => ref.read(interruptedJobsRecoveryProvider));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 140), () {
        if (mounted) _greeting.wave();
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final sec = route?.secondaryAnimation;
    if (sec != null && sec != _secondary) {
      _secondary?.removeStatusListener(_onSecondaryStatus);
      _secondary = sec;
      sec.addStatusListener(_onSecondaryStatus);
      _routeVisible = sec.status == AnimationStatus.dismissed;
    }
  }

  /// Another route covering Home: pause the loops; back to Home: resume + wave.
  void _onSecondaryStatus(AnimationStatus status) {
    final visible = status == AnimationStatus.dismissed;
    if (visible == _routeVisible) return;
    _routeVisible = visible;
    _syncGreetingLive();
    if (visible) _greeting.wave();
  }

  /// Mirrors `recorderSheetOpenProvider` (set from `ref.listen` in build) so
  /// the route-status listener never touches `ref` on a deactivated element.
  bool _recorderOpen = false;

  void _syncGreetingLive() {
    if (!mounted) return;
    _greeting.live = _routeVisible && !_recorderOpen && !_searching;
  }

  Map<String, Rect> _rects(Map<String, GlobalKey> keys) {
    final out = <String, Rect>{};
    for (final e in keys.entries) {
      final box = e.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      out[e.key] = box.localToGlobal(Offset.zero) & box.size;
    }
    return out;
  }

  void _onSwipesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Nothing may stay half-deleted while the app is in the background (the
    // toast's timer pauses there).
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) _commitPendingDeletes();
    // Free space may have changed while away (QA: a stale "Storage almost
    // full" figure until refreshed).
    if (state == AppLifecycleState.resumed) ref.invalidate(deviceStorageProvider);
  }

  void _commitPendingDeletes() {
    for (final c in _pendingCommits.values.toList()) {
      c();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _commitPendingDeletes();
    _swipes.removeListener(_onSwipesChanged);
    _swipes.dispose();
    _menu.removeListener(_onSwipesChanged);
    _menu.dispose();
    _secondary?.removeStatusListener(_onSecondaryStatus);
    _scroll.dispose();
    _pull.dispose();
    _dockHeight.dispose();
    _drag.dispose();
    _greeting.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // v1: repair rows saved with a 0 duration
  // ---------------------------------------------------------------------------

  void _repairZeroDurations(List<Recording> recordings) {
    if (_durationRepairDone) return;
    _durationRepairDone = true;
    final zero = recordings.where((r) => r.durationMs <= 0 && r.jobStatus != JobStatus.importing).toList();
    if (zero.isNotEmpty) _repairDurationsAsync(zero);
  }

  Future<void> _repairDurationsAsync(List<Recording> recordings) async {
    final db = ref.read(databaseProvider);
    var any = false;
    for (final r in recordings) {
      if (!await File(r.audioFilePath).exists()) continue;
      final player = AudioPlayer();
      try {
        final d = await player.setFilePath(r.audioFilePath).timeout(const Duration(seconds: 5), onTimeout: () => null);
        if (d != null && d.inMilliseconds > 0) {
          await db.updateRecording(RecordingsCompanion(id: Value(r.id), durationMs: Value(d.inMilliseconds)));
          any = true;
        }
      } catch (_) {
      } finally {
        await player.dispose();
      }
    }
    if (any && mounted) ref.invalidate(recordingsProvider);
  }

  // ---------------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------------

  void _openSearch([String query = '']) {
    _swipes.close();
    _menu.close();
    _commitPendingDeletes();
    setState(() {
      _searching = true;
      _query = query;
    });
    _syncGreetingLive();
  }

  void _closeSearch() {
    // Leaving search with a query that sat unchanged for a moment counts as
    // looking at its results (recent searches); a half-typed fragment doesn't.
    if (_query.trim().isNotEmpty && DateTime.now().difference(_queryAt) >= RecentSearches.settled) {
      unawaited(RecentSearches.remember(_query, used: false));
    }
    setState(() {
      _searching = false;
      _query = '';
    });
    _syncGreetingLive();
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  void _enterSelection([String? id]) {
    _swipes.close();
    setState(() {
      _selecting = true;
      if (id != null) _selectedIds.add(id);
    });
  }

  void _exitSelection() => setState(() {
        _selecting = false;
        _selectedIds.clear();
      });

  void _toggleSelection(String id) => setState(() {
        if (!_selectedIds.remove(id)) _selectedIds.add(id);
      });

  List<Recording> _selectedRecordings() => _rows
      .where((r) => _selectedIds.contains(r.recording.id) && !_pendingDeletes.containsKey(r.recording.id))
      .map((r) => r.recording)
      .toList();

  // ---------------------------------------------------------------------------
  // Hold → slide-to-pick menu; in select mode → drag-select / drag the
  // selection (D33, D35: no drag-to-folder outside select mode)
  // ---------------------------------------------------------------------------

  RowHoldCallbacks _holdFor(RecordingWithTranscript row) => RowHoldCallbacks(
        onStart: (pos) => _holdStart(row, pos),
        onMove: (pos) {
          if (_menuHold) {
            _menu.hover(pos);
          } else if (_dragSelecting) {
            _dragSelectAt(pos);
          } else {
            _drag.move(pos);
          }
        },
        onEnd: (pos, v) {
          if (_menuHold) {
            _menuHold = false;
            _menu.release();
          } else if (_dragSelecting) {
            setState(() => _dragSelecting = false);
          } else {
            _drag.end(pos, v);
          }
        },
        onCancel: () {
          if (_menuHold) {
            // The menu stays open for taps.
            _menuHold = false;
          } else if (_dragSelecting) {
            setState(() => _dragSelecting = false);
          } else {
            _drag.cancel();
          }
        },
      );

  void _holdStart(RecordingWithTranscript row, Offset pos) {
    _menuHold = false;
    if (_searching) return;
    final id = row.recording.id;
    if (!_selectionMode) {
      final rect = _rects(_rowKeys)[id];
      if (rect == null) return;
      _swipes.close();
      _menuHold = true;
      _menu.show(
        context,
        id: id,
        title: row.recording.title,
        rowRect: rect,
        finger: pos,
        onPick: (item) => _quickPick(id, item),
      );
      return;
    }
    if (!_selectedIds.contains(id)) {
      // v1: long-press-and-drag in selection mode selects rows under the finger.
      HoloHaptics.light();
      setState(() {
        _dragSelecting = true;
        _dragSelectAdd = true;
        _selectedIds.add(id);
      });
      return;
    }
    final ids = _selectedIds.toList();
    final rect = _rects(_rowKeys)[id];
    if (rect == null) return;
    setState(() {
      _lifted.addAll(ids);
      _dragging = true;
    });
    _drag.start(
      ids: ids,
      rowRect: rect,
      finger: pos,
      context: context,
      ghost: _ghostFor(row, ids.length, rect.width),
    );
  }

  Widget _ghostFor(RecordingWithTranscript row, int count, double width) {
    final h = context.holo;
    return SizedBox(
      width: width,
      child: Stack(
        children: [
          RecordingListTile(recording: row.recording, transcript: row.transcript, frozen: true, showDivider: false),
          if (count > 1)
            Positioned(
              right: HoloSpace.s3,
              top: HoloSpace.s3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: 2),
                decoration: BoxDecoration(gradient: h.accentGradient, borderRadius: BorderRadius.circular(HoloRadius.pill)),
                child: Text('$count items', style: h.textStyles.caption.copyWith(color: h.onGradient)),
              ),
            ),
        ],
      ),
    );
  }

  void _dragSelectAt(Offset pos) {
    for (final e in _rects(_rowKeys).entries) {
      if (!e.value.contains(pos)) continue;
      final has = _selectedIds.contains(e.key);
      if (_dragSelectAdd && !has) {
        HoloHaptics.selection();
        setState(() => _selectedIds.add(e.key));
      }
      break;
    }
  }

  void _onDragTarget(DropTarget? t) {
    final ids = _lifted;
    String? tip;
    var ok = true;
    switch (t) {
      case FolderTarget(:final folder):
        final already = _rows.where((r) => ids.contains(r.recording.id)).every((r) => r.recording.folder == folder);
        ok = !already;
        tip = dragTipFor(t, count: ids.length, alreadyThere: already);
        setState(() {
          _hoverFolder = folder;
          _hoverRow = null;
        });
      case RowTarget(:final recordingId):
        final other = _rows.where((r) => r.recording.id == recordingId).firstOrNull;
        tip = dragTipFor(t, count: ids.length, alreadyThere: false, otherTitle: other?.recording.title);
        setState(() {
          _hoverFolder = null;
          _hoverRow = recordingId;
        });
      case null:
        setState(() {
          _hoverFolder = null;
          _hoverRow = null;
        });
    }
    _drag.setTip(tip, ok: ok);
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

  /// A selected row held and let go without moving (select mode only).
  void _holdReleased(String id) {
    if (_selectionMode && _rows.any((r) => r.recording.id == id)) _toggleSelection(id);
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
  void _renameRow(RecordingWithTranscript row) =>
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
      } catch (_) {}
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

  // ---------------------------------------------------------------------------
  // Import
  // ---------------------------------------------------------------------------

  Future<void> _importAudio() => runAudioImport(context, ref);

  /// The recorder sheet (S2) does everything after Stop itself: it saves,
  /// starts auto-transcription when the setting is on and shows the toast.
  /// [origin] is the pill or the slim bar; the sheet grows out of its rect.
  Future<void> _record(BuildContext origin) =>
      openRecorderSheet(context, origin: origin, folder: ref.read(libraryFilterProvider).folder);

  // ---------------------------------------------------------------------------
  // Sheets
  // ---------------------------------------------------------------------------

  Future<void> _showMore() => showHoloContextSheet(context, title: 'Recordings', items: [
        ContextSheetItem(
          icon: HoloIcons.select,
          label: 'Select recordings',
          sub: 'Or press and hold any recording',
          onTap: _enterSelection,
        ),
        ContextSheetItem(icon: HoloIcons.folderPlus, label: 'New folder', onTap: () => showNewFolderTray(context, ref)),
        ContextSheetItem(
          icon: HoloIcons.fileUp,
          label: 'Import audio',
          sub: '.m4a, .mp3, .wav, .aac, .ogg, .flac',
          onTap: _importAudio,
        ),
      ]);

  Future<void> _showTags() async {
    final counts = ref.read(tagCountsProvider).valueOrNull ?? const <String, int>{};
    final filter = ref.read(libraryFilterProvider.notifier);
    setState(() => _tagsOpen = true);
    await showTagsPopover(
      context,
      anchor: _tagsButtonKey,
      tagCounts: counts,
      selected: ref.read(libraryFilterProvider).tags,
      onToggle: filter.toggleTag,
      onClear: filter.clearTags,
      dockHeight: _dockHeight.value, // the card ends above the Record pill
    );
    if (mounted) setState(() => _tagsOpen = false);
  }

  void _holdFolderChip(String folder) {
    final count = ref.read(visibleFolderCountsProvider)[folder] ?? 0;
    showFolderSheet(
      context,
      ref,
      folder: folder,
      count: count,
      onSelectAll: () => _selectAllInFolder(folder),
    );
  }

  /// Folder sheet "Select all in folder" (a Home chip here; the Library page
  /// and All folders via [folderSelectAllRequestProvider]).
  void _selectAllInFolder(String folder) {
    ref.read(libraryFilterProvider.notifier).setFolder(folder);
    setState(() {
      _selecting = true;
      _selectedIds.addAll(_rows.where((r) => r.recording.folder == folder).map((r) => r.recording.id));
    });
  }

  void _scrollToTop() {
    if (!_scroll.hasClients) return;
    if (context.reduceMotion) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: HoloMotion.m, curve: HoloMotion.out);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final rowsAsync = ref.watch(recordingsWithTranscriptProvider);
    final filter = ref.watch(libraryFilterProvider);
    final folders = ref.watch(folderProvider);
    final folderCounts = ref.watch(visibleFolderCountsProvider);
    final tagCounts = ref.watch(tagCountsProvider).valueOrNull ?? const <String, int>{};
    var week = ref.watch(weekStatsProvider);
    final recorderOpen = ref.watch(recorderSheetOpenProvider);
    final recorderBar = ref.watch(recorderBarVisibleProvider);
    final sort = ref.watch(homeSortOrderProvider);
    _recorderOpen = recorderOpen;
    ref.listen<bool>(recorderSheetOpenProvider, (_, open) {
      _recorderOpen = open;
      _syncGreetingLive();
    });
    ref.listen(folderSelectAllRequestProvider, (_, r) {
      if (r != null) _selectAllInFolder(r.folder);
    });

    final all = rowsAsync.valueOrNull ?? const <RecordingWithTranscript>[];
    _rows = all;
    // Swiped-away rows waiting for their Undo toast: out of the counts.
    var shownCounts = folderCounts;
    if (_pendingDeletes.isNotEmpty) {
      shownCounts = Map.of(folderCounts);
      for (final r in _pendingDeletes.values) {
        final n = shownCounts[r.folder];
        if (n != null) shownCounts[r.folder] = n > 0 ? n - 1 : 0;
      }
      week = WeekStats.from(
        all.map((r) => r.recording).where((r) => !_pendingDeletes.containsKey(r.id)).toList(),
        now: ref.read(clockProvider)(),
      );
    }
    _repairZeroDurations(all.map((r) => r.recording).toList());
    // Forget keys/controllers of rows that are gone.
    final ids = all.map((r) => r.recording.id).toSet();
    _rowKeys.removeWhere((k, _) => !ids.contains(k));
    _dust.removeWhere((k, _) => !ids.contains(k));
    _collapsed.removeWhere((k) => !ids.contains(k));
    _selectedIds.removeWhere((k) => !ids.contains(k));
    _pendingDeletes.removeWhere((k, _) => !ids.contains(k));
    _rowGen.removeWhere((k, _) => !ids.contains(k));
    _dustMirror.removeWhere((k) => !ids.contains(k));

    final weekStart = DateTime.now().subtract(const Duration(days: 7));
    var visible = all.where((r) {
      if (filter.folder != null && r.recording.folder != filter.folder) return false;
      if (filter.smartList != null && !r.matches(filter.smartList!, weekStart: weekStart)) return false;
      return true;
    }).toList();
    if (filter.tags.isNotEmpty) {
      final tagsBy = ref.watch(tagsByRecordingProvider).valueOrNull;
      visible = visible.where((r) {
        if (tagsBy == null) return false;
        final have = (tagsBy[r.recording.id] ?? const <String>[]).toSet();
        return filter.tags.every(have.contains);
      }).toList();
    }
    final sorted = sortRecordings(visible.map((r) => r.recording).toList(), sort);
    final byId = {for (final r in visible) r.recording.id: r};
    final sortedRows = sorted.map((r) => byId[r.id]!).toList();
    final sectioned = isSectioned(sortedRows.length, sort);
    final sections = sectioned ? groupIntoSections(sorted) : const <DateSection>[];
    final libraryEmpty = rowsAsync.hasValue && all.isEmpty;

    final topFolders = topFolders_(folders, filter.folder);
    final label = filter.smartList != null
        ? filter.smartList!.label
        : filter.folder == null
            ? 'All recordings'
            : filter.folder!;
    final subtitle = weekLine(
      weekCount: week.count,
      weekTotal: week.total,
      allCount: week.allCount,
      allTotal: week.allTotal,
    );

    final headerHeight = ScrollBlurHeader.heightOf(context);
    final size = MediaQuery.sizeOf(context);
    final short = size.height < 680;

    // Recording: Back never ends holo (that ended the recording and left its
    // audio out of the library); it goes to the background, like Home.
    final recording = ref.watch(headlessRecordingProvider.select((s) => s.isActive));
    return PopScope(
      canPop: !recording && !_selectionMode && !_searching && _swipes.openId == null && _menu.openId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_menu.openId != null) {
          _menu.close();
        } else if (_swipes.openId != null) {
          _swipes.close();
        } else if (_selectionMode) {
          _exitSelection();
        } else if (_searching) {
          _closeSearch();
        } else if (recording) {
          RecordingHost.moveToBackground();
        }
      },
      child: HoloScreenBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: _searching
              ? _buildSearch(context, all.map((r) => r.recording).toList())
              : Stack(
                  children: [
                    // Rows scroll under the transparent top bar:
                    // a transparent
                    // pinned spacer keeps the date labels pinned below the bar,
                    // and SliverClipBelowBar cuts the pushed-out label off at
                    // the bar's edge. `/record` is not opaque, so Home's
                    // tickers are muted by hand while the recorder sheet is up.
                    // The dock stays outside: its pill fade must
                    // still run.
                    // `.dock` takes its own space ("content never sits under
                    // it"): the list is clipped at the dock's top edge, so rows
                    // end there instead of showing beside and behind Record.
                    // A short list never reaches that edge, so it is untouched.
                    Positioned.fill(
                      child: ClipRect(
                        clipper: _AboveDock(_dockHeight),
                        child: TickerMode(
                          enabled: !recorderOpen,
                          // Pull down at the top → search (D17).
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _onListScroll,
                            child: CustomScrollView(
                              controller: _scroll,
                              physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                              slivers: [
                                SliverPersistentHeader(pinned: true, delegate: _SpacerHeader(headerHeight)),
                                SliverToBoxAdapter(
                                  child: HomeGreeting(controller: _greeting, subtitle: subtitle),
                                ),
                                SliverToBoxAdapter(child: HomeBanners(hasRecordings: all.isNotEmpty)),
                                if (!rowsAsync.hasValue)
                                  const SliverToBoxAdapter(child: SizedBox.shrink())
                                else if (libraryEmpty)
                                  // Right under the greeting, not centred.
                                  SliverToBoxAdapter(
                                    child: HomeEmptyState(onImport: _importAudio, short: short),
                                  )
                                else ...[
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: HoloSpace.s2),
                                      child: FolderChipRail(
                                        folders: topFolders,
                                        counts: shownCounts,
                                        selected: filter.folder,
                                        onSelect: (f) {
                                          HoloHaptics.selection();
                                          ref.read(libraryFilterProvider.notifier).setFolder(f);
                                        },
                                        onHold: _holdFolderChip,
                                        chipKeys: _chipKeys,
                                        dragging: _dragging,
                                        dropStates: {
                                          for (final f in topFolders)
                                            f: ChipDropState(hover: _hoverFolder == f, showCount: _dragging),
                                        },
                                        onNewFolder: _newFolderFromChip,
                                        newFolderKey: _newFolderKey,
                                      ),
                                    ),
                                  ),
                                  SliverToBoxAdapter(
                                    key: _listTopKey,
                                    child: ListHeader(
                                      label: label,
                                      sort: sort,
                                      onSortChanged: ref.read(homeSortOrderProvider.notifier).set,
                                      onMore: _showMore,
                                      tagCount: tagCounts.length,
                                      activeTags: filter.tags,
                                      onTags: _showTags,
                                      onRemoveTag: ref.read(libraryFilterProvider.notifier).toggleTag,
                                      onClearTags: ref.read(libraryFilterProvider.notifier).clearTags,
                                      onClearSmartList: filter.smartList == null
                                          ? null
                                          : ref.read(libraryFilterProvider.notifier).clearSmartList,
                                      tagsButtonKey: _tagsButtonKey,
                                      tagsOpen: _tagsOpen,
                                    ),
                                  ),
                                  if (sortedRows.isEmpty)
                                    SliverToBoxAdapter(child: _filteredEmpty(filter))
                                  else if (sectioned)
                                    for (final (i, s) in sections.indexed) ...[
                                      if (i > 0)
                                        const SliverToBoxAdapter(child: SizedBox(height: DateSectionHeader.gapAbove)),
                                      SliverMainAxisGroup(slivers: [
                                        SliverClipBelowBar(
                                          barHeight: headerHeight,
                                          sliver: SliverPersistentHeader(
                                            pinned: true,
                                            delegate: DateSectionHeader(title: s.title, count: s.items.length),
                                          ),
                                        ),
                                        _rowsSliver(s.items.map((r) => byId[r.id]!).toList()),
                                      ]),
                                    ]
                                  else
                                    _rowsSliver(sortedRows),
                                ],
                                // So the last row can scroll clear of a toast
                                // (they sit above the Record pill).
                                const SliverToBoxAdapter(child: ToastRoom()),
                                const SliverToBoxAdapter(child: SizedBox(height: 132)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Rises from under the bar while the list is pulled.
                    Positioned(
                      top: headerHeight,
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(child: PullSearchCue(pull: _pull)),
                    ),
                    ScrollBlurHeader(
                      controller: _scroll,
                      // Selecting swaps the bar's content; the bar stays the
                      // transparent veil over the screen gradient (design).
                      child: _selectionMode
                          ? _SelectionTitle(
                              count: _selectedIds.length,
                              total: sortedRows.length,
                              onClose: _exitSelection,
                              onSelectAll: () => setState(() {
                                final all = sortedRows
                                    .map((r) => r.recording.id)
                                    .where((id) => !_pendingDeletes.containsKey(id))
                                    .toSet();
                                if (_selectedIds.containsAll(all)) {
                                  _selectedIds.clear();
                                } else {
                                  _selectedIds.addAll(all);
                                }
                              }),
                            )
                          : HomeTopBar(
                              onMenu: () => context.push(HoloRoutes.library),
                              onBrand: _scrollToTop,
                              onSearch: () => _openSearch(),
                              onSettings: () => context.push(HoloRoutes.settings),
                            ),
                    ),
                    if (sectioned && sections.length >= 4)
                      FastScroller(
                        controller: _scroll,
                        anchors: () => _anchors(sections),
                        top: headerHeight + 40,
                        bottom: size.height - 120 - MediaQuery.paddingOf(context).bottom,
                      ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: _ReportHeight(
                        onHeight: (v) => _dockHeight.value = v,
                        child: RecordDock(
                          onRecord: _record,
                          hidden: recorderOpen,
                          bar: recorderBar ? RecordingBar(onOpen: _record) : null,
                          selection: _selectionMode
                              ? SelectionBarActions(
                                  count: _selectedIds.length,
                                  onMove: () async {
                                    final moved = await showMoveTray(context, ref, recordings: _selectedRecordings());
                                    if (moved && mounted) _exitSelection();
                                  },
                                  onRename: () async {
                                    final recs = _selectedRecordings();
                                    if (recs.length != 1) return;
                                    await showRenameRecordingTray(context, ref, recs.single);
                                    if (mounted) _exitSelection();
                                  },
                                  onTag: () async {
                                    await showTagTray(context, ref, recordings: _selectedRecordings());
                                    if (mounted) _exitSelection();
                                  },
                                  onDelete: () => _deleteRecordings(_selectedRecordings()),
                                )
                              : null,
                        ),
                      ),
                    ),
                    // On top, and it takes no hits itself: a press anywhere
                    // but the open swiped row closes that row.
                    Positioned.fill(
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (e) => _swipes.pointerDown(e.position),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  /// Pull-to-search, and a vertical scroll closes an open swiped row.
  bool _onListScroll(ScrollNotification n) {
    if (n is ScrollStartNotification && n.metrics.axis == Axis.vertical && !_swipes.swiping) _swipes.close();
    return _pull.onNotification(n);
  }

  List<String> topFolders_(FolderState state, String? open) {
    final custom = state.folders;
    return topFolders(custom, lastUsed: state.lastUsed, openFolder: open);
  }

  Widget _filteredEmpty(LibraryFilter filter) {
    void clear() => ref.read(libraryFilterProvider.notifier).clearAll();
    if (filter.smartList != null) {
      return SmallEmptyState(
        title: 'Nothing here right now',
        body: 'Recordings show up in “${filter.smartList!.label}” by themselves when it applies.',
        actionLabel: 'Show all recordings',
        onAction: clear,
      );
    }
    if (filter.folder != null && filter.tags.isEmpty) {
      return SmallEmptyState(
        title: 'This folder is empty',
        body:
            'Anything you record while this folder is open is saved here. You can also press and hold a recording to move it here.',
        actionLabel: 'Show all recordings',
        onAction: clear,
      );
    }
    return SmallEmptyState(
      title: 'Nothing matches',
      body: filter.tags.length > 1
          ? 'No recording here has all of these tags. Remove one to see more.'
          : 'No recordings match this folder and tag. Try another filter.',
      actionLabel: 'Show all recordings',
      onAction: clear,
    );
  }

  Widget _rowsSliver(List<RecordingWithTranscript> rows) {
    return SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (context, i) => _buildRow(rows[i], first: i == 0),
    );
  }

  Widget _buildRow(RecordingWithTranscript row, {required bool first}) {
    final id = row.recording.id;
    final key = _rowKeys.putIfAbsent(id, () => GlobalKey());
    final dust = _dust.putIfAbsent(id, DustDissolveController.new);
    final collapsed = _collapsed.contains(id);
    final lifted = _lifted.contains(id);
    final hover = _hoverRow == id;
    // The row whose quick menu is open turns `surface` (`.is-qm-src`).
    final menuSource = _menu.openId == id;
    final h = context.holo;

    final open = _swipes.isOpen(id);
    Widget tile = RecordingListTile(
      key: key,
      recording: row.recording,
      transcript: row.transcript,
      selectionMode: _selectionMode,
      isSelected: _selectedIds.contains(id),
      showDivider: !first,
      onTap: _selectionMode
          ? () => _toggleSelection(id)
          : () {
              // A tap on the open row closes it; the press that closed
              // another row does nothing else.
              if (_swipes.isOpen(id)) return _swipes.close();
              if (_swipes.takeSwallowedTap()) return;
              context.push(HoloRoutes.transcript(id));
            },
      // No hold on a row resting open.
      hold: open ? null : _holdFor(row),
      onRetry: () async {
        // Voice profiles (D1 note 13): "Who's in this recording?" first (none
        // saved → [] at once), then the data-use consent if sending is off.
        // A retry that can't run (no key) skips the question and fails with
        // the usual error, keeping last time's pick.
        final settings = await ref.read(settingsProvider.future);
        List<String>? people;
        if (settings.apiKeyFor(currentSpeechModel(settings).provider).isNotEmpty) {
          if (!mounted) return;
          people = await askWhoIsIn(context, ref, recordingId: id, origin: key.currentContext);
          if (people == null || !mounted) return;
        }
        if (!mounted || !await ensureDataUseConsent(context) || !mounted) return;
        await ref.read(backgroundTranscriptionProvider.notifier).retryTranscription(id, voiceProfileIds: people);
      },
      semanticActions: _selectionMode
          ? null
          : {
              _renameAction: () => _renameRow(row),
              _deleteAction: () => _swipeDelete(row.recording),
            },
    );

    tile = AnimatedScale(
      duration: context.motionDuration(HoloMotion.s),
      curve: HoloMotion.out,
      scale: hover ? 1.02 : 1,
      child: AnimatedOpacity(
        duration: context.motionDuration(HoloMotion.xs),
        opacity: lifted ? .3 : (_dragging ? .9 : 1),
        child: AnimatedContainer(
          duration: context.motionDuration(HoloMotion.xs),
          decoration: BoxDecoration(
            color: hover ? h.accentSoft : (menuSource ? h.surface : h.surface.withValues(alpha: 0)),
            borderRadius: BorderRadius.circular(hover ? HoloRadius.panel : 0),
          ),
          child: tile,
        ),
      ),
    );

    tile = RowSwipe(
      id: id,
      title: row.recording.title,
      group: _swipes,
      enabled: !_selectionMode && !_dragging && !_pendingDeletes.containsKey(id),
      onRename: () => _renameRow(row),
      onDelete: (towardLeft) => _swipeDelete(row.recording, mirror: towardLeft),
      child: tile,
    );

    // A swipe-left delete mirrors the dust so it follows the row out to the
    // left; the content is flipped back inside, so it still reads normally.
    final mirror = _dustMirror.contains(id);

    return AnimatedSize(
      duration: context.motionDuration(HoloMotion.m),
      curve: HoloMotion.out,
      alignment: Alignment.topCenter,
      child: collapsed
          ? const SizedBox(width: double.infinity, height: 0)
          : KeyedSubtree(
              key: ValueKey('$id#${_rowGen[id] ?? 0}'),
              child: Transform.flip(
                flipX: mirror,
                child: DustDissolve(controller: dust, child: Transform.flip(flipX: mirror, child: tile)),
              ),
            ),
    );
  }

  Widget _buildSearch(BuildContext context, List<Recording> recordings) {
    return Column(
      children: [
        SizedBox(height: MediaQuery.paddingOf(context).top),
        HomeSearchBar(
          query: _query,
          onChanged: (q) => setState(() {
            _query = q;
            _queryAt = DateTime.now();
          }),
          onSubmitted: (q) {
            setState(() => _query = q);
            unawaited(RecentSearches.remember(q));
          },
          onClose: _closeSearch,
        ),
        Expanded(
          child: HomeSearchBody(
            query: _query,
            recordings: recordings,
            onPickRecent: (q) => setState(() => _query = q),
            onOpenRecording: (id) => context.push(HoloRoutes.transcript(id)),
            onOpenLine: (id, seg, q) => context.push(HoloRoutes.transcript(id, segment: seg, query: q)),
            onAsk: (id, q) => context.push(HoloRoutes.chat(id, ask: q)),
            // The Ask row sends the question at once (with the Ask page's model).
            onAskAcross: (q, scope) => context.push(HoloRoutes.askAcross(ask: q, scope: scope.encode(), send: true)),
            onOpenAskHistory: () => context.push(HoloRoutes.askAcross(past: true)),
            onAskNew: (scope) => context.push(HoloRoutes.askAcross(scope: scope.encode())),
          ),
        ),
      ],
    );
  }

  List<ScrollAnchor> _anchors(List<DateSection> sections) {
    if (!_scroll.hasClients) return const [];
    final viewportBox = _scroll.position.context.storageContext.findRenderObject() as RenderBox?;
    final listTop = _listTopKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || listTop == null || !listTop.attached) return const [];
    final viewportTop = viewportBox.localToGlobal(Offset.zero).dy;
    final start = listTop.localToGlobal(Offset(0, listTop.size.height)).dy - viewportTop + _scroll.offset;
    // Row height: measure any built row; fall back to the design's 3-line row.
    var rowH = 84.0;
    for (final k in _rowKeys.values) {
      final box = k.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.attached && box.size.height > 0) {
        rowH = box.size.height;
        break;
      }
    }
    final out = <ScrollAnchor>[];
    var y = start;
    final headerH = ScrollBlurHeader.heightOf(context);
    for (final (i, s) in sections.indexed) {
      if (i > 0) y += DateSectionHeader.gapAbove;
      out.add(ScrollAnchor(offset: (y - headerH).clamp(0, double.infinity), label: s.bubble));
      y += DateSectionHeader.height + s.items.length * rowH;
    }
    return out;
  }
}

/// Transparent pinned spacer: the date labels pin below it, i.e. below the
/// top bar, while the rows pass under both.
class _SpacerHeader extends SliverPersistentHeaderDelegate {
  const _SpacerHeader(this.height);
  final double height;
  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => const SizedBox.expand();
  @override
  bool shouldRebuild(_SpacerHeader old) => old.height != height;
}

/// "N selected · Select all" over the top bar while selecting.
class _SelectionTitle extends StatelessWidget {
  const _SelectionTitle({required this.count, required this.total, required this.onClose, required this.onSelectAll});
  final int count;
  final int total;
  final VoidCallback onClose;
  final VoidCallback onSelectAll;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return SizedBox(
      height: HoloSpace.topBar,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s3, 0),
        child: Row(
          children: [
            HomeBarButton(icon: HoloIcons.close, label: 'Stop selecting', onTap: onClose),
            // `.topbar-title`: padding-inline s2.
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Text('$count selected', style: h.textStyles.barTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            // `.btn-text` (design): an accent text button, 48 dp target.
            HoloPressable(
              semanticLabel: count >= total && total > 0 ? 'Deselect all' : 'Select all',
              onTap: onSelectAll,
              scale: .96,
              focusRadius: HoloRadius.pill,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                alignment: Alignment.center,
                child: Text(
                  count >= total && total > 0 ? 'Deselect all' : 'Select all',
                  style: h.textStyles.button.copyWith(fontSize: 14, color: h.accentText),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Clips to everything above the dock ([height] from the bottom).
class _AboveDock extends CustomClipper<Rect> {
  _AboveDock(this.height) : super(reclip: height);
  final ValueNotifier<double> height;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, 0, size.width, (size.height - height.value).clamp(0, size.height));

  @override
  bool shouldReclip(_AboveDock oldClipper) => oldClipper.height != height;
}

/// Reports its child's laid-out height (the dock's size changes as it morphs
/// between the pill, the recording bar and the selection bar).
class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.onHeight, required super.child});
  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReportHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight renderObject) => renderObject.onHeight = onHeight;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.onHeight);
  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}
