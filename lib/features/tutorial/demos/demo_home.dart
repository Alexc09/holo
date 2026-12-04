// Home as the app lays it out (home_screen.dart), from the real widgets and
// fixture data, for the Help demos that start on Home (Record, Find a
// recording, Hold or swipe). Lay it out in a [DemoPhone].
//
// Real widgets: HomeTopBar, HomeGreeting (its loops held still: one clock
// per page), FolderChipRail (with its "+ New folder" chip), ListHeader,
// RecordingListTile rows (frozen, [DemoRowScope]), PullSearchCue,
// RecordPillBody with the pill's flowing gradient driven by the demo clock.
// Layout copied from HomeScreen.build (same tokens): the list starts under
// the 64 dp bar, the folder rail has an 8 dp gap under it, the list is
// clipped at the Record dock's top edge, the dock is the pill with
// 12 / 16 / 20 dp padding, and the pull cue sits from the bar's bottom edge
// down.

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/toast_host.dart' show ToastAnchor;
import '../../home/widgets/folder_chip_rail.dart';
import '../../home/widgets/home_formatting.dart';
import '../../home/widgets/home_greeting.dart';
import '../../home/widgets/home_top_bar.dart';
import '../../home/widgets/list_header.dart';
import '../../home/widgets/pull_search_cue.dart';
import '../../home/widgets/record_dock.dart';
import '../../home/widgets/recording_list_tile.dart';
import 'demo_rows.dart';

/// One row of [DemoHome]: a recording and its transcript (summary line).
typedef DemoHomeRow = (Recording, Transcript?);

/// The Record dock's height: the 56 dp pill with 12 dp above, 20 below.
const double demoDockHeight = HoloSpace.s3 + 56 + HoloSpace.s5;

/// Where a toast's bottom edge rests on Home: [ToastAnchor.dockGap] above
/// the Record pill's top, as the host places it.
const double demoHomeToastBottom = demoDockHeight - HoloSpace.s3 + ToastAnchor.dockGap;

class DemoHome extends StatefulWidget {
  const DemoHome({
    super.key,
    required this.rows,
    this.folders = const ['Default', 'Work'],
    this.selectedFolder,
    this.chipKeys,
    this.counts,
    this.dropStates = const {},
    this.dragging = false,
    this.pull,
    this.pulled = 0,
    this.rowKeys = const {},
    this.rowWrap,
    this.transcribing = const {},
    this.progress = .4,
    this.pillKey,
    this.pillShown = 1,
    this.pillScale,
    this.pillPress = 0,
    this.flowPhase = 0,
    this.listOpacity = 1,
  });

  final List<DemoHomeRow> rows;
  final List<String> folders;
  final String? selectedFolder;
  final Map<String, GlobalKey>? chipKeys;

  /// Folder counts (shown while dragging); default: counted from [rows].
  final Map<String, int>? counts;
  final Map<String, ChipDropState> dropStates;
  final bool dragging;

  /// Drives the real pull cue under the bar; [pulled] moves the list down.
  final PullToSearch? pull;
  final double pulled;

  /// GlobalKeys for rows (by recording id), for finger anchors.
  final Map<String, GlobalKey> rowKeys;

  /// Wraps a built row (lift, fade, grow in).
  final Widget Function(int index, String id, Widget row)? rowWrap;
  final Set<String> transcribing;
  final double progress;

  final GlobalKey? pillKey;

  /// 1 = shown; 0 = hidden (faded to 0 and scaled to .92, as the dock does).
  final double pillShown;

  /// 1 → 0 scales the pill to .92 on its own clock (the dock fades it in
  /// 220 ms but scales it in 300); default: follows [pillShown].
  final double? pillScale;

  /// 0 → 1: the pill's press (HoloPressable scale .96).
  final double pillPress;

  /// The pill's flowing gradient, 0 → 1 per [RecordDock.flowPeriod].
  final double flowPhase;

  final double listOpacity;

  @override
  State<DemoHome> createState() => _DemoHomeState();
}

class _DemoHomeState extends State<DemoHome> {
  // Held still: the greeting's flow and aura loops would be clocks of their
  // own (one clock per page).
  final _greeting = HomeGreetingController()..live = false;
  final _ownChipKeys = <String, GlobalKey>{};
  final _tagsKey = GlobalKey();

  @override
  void dispose() {
    _greeting.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final size = MediaQuery.sizeOf(context);
    final all = w.rows.map((r) => r.$1).toList();
    final total = all.fold<int>(0, (n, r) => n + r.durationMs);
    final counts = w.counts ?? <String, int>{for (final f in w.folders) f: all.where((r) => r.folder == f).length};
    final listBottom = size.height - demoDockHeight;

    final list = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: HoloSpace.topBar),
        HomeGreeting(
          controller: _greeting,
          subtitle: weekLine(
            weekCount: all.length,
            weekTotal: Duration(milliseconds: total),
            allCount: all.length,
            allTotal: Duration(milliseconds: total),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s2),
          child: FolderChipRail(
            folders: w.folders,
            counts: counts,
            selected: w.selectedFolder,
            onSelect: (_) {},
            onHold: (_) {},
            chipKeys: w.chipKeys ?? _ownChipKeys,
            dragging: w.dragging,
            dropStates: w.dropStates,
            // The rail ends with "+ New folder", as on Home.
            onNewFolder: () {},
          ),
        ),
        ListHeader(
          label: 'All recordings',
          sort: SortOrder.newest,
          onSortChanged: (_) {},
          onMore: () {},
          tagCount: 3,
          activeTags: const {},
          onTags: () {},
          onRemoveTag: (_) {},
          onClearTags: () {},
          tagsButtonKey: _tagsKey,
        ),
        for (final (i, (r, tr)) in w.rows.indexed)
          _row(i, r, tr),
      ],
    );

    return Stack(
      children: [
        // The list, clipped at the dock's top edge (HomeScreen `_AboveDock`).
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: listBottom,
          child: ClipRect(
            child: Opacity(
              opacity: w.listOpacity.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, w.pulled),
                child: DemoRowScope(
                  transcribing: w.transcribing,
                  progress: w.progress,
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: list,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (w.pull != null)
          Positioned(
            top: HoloSpace.topBar,
            left: 0,
            right: 0,
            bottom: 0,
            child: PullSearchCue(pull: w.pull!),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: HomeTopBar(onMenu: () {}, onBrand: () {}, onSearch: () {}, onSettings: () {}),
        ),
        // The dock: HomeScreen aligns RecordDock bottom-centre.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s4, HoloSpace.s5),
            child: Center(
              child: Opacity(
                opacity: w.pillShown.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: (.92 + .08 * (w.pillScale ?? w.pillShown).clamp(0.0, 1.0)) * (1 - .04 * w.pillPress.clamp(0.0, 1.0)),
                  child: KeyedSubtree(
                    key: w.pillKey,
                    child: RecordPillBody(phase: AlwaysStoppedAnimation(w.flowPhase % 1)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(int i, Recording r, Transcript? tr) {
    Widget row = RecordingListTile(
      recording: r,
      brief: tr == null ? null : TranscriptBrief.of(tr),
      frozen: true,
      showDivider: i > 0,
    );
    final key = widget.rowKeys[r.id];
    if (key != null) row = KeyedSubtree(key: key, child: row);
    final wrap = widget.rowWrap;
    return wrap == null ? KeyedSubtree(key: ValueKey(r.id), child: row) : KeyedSubtree(key: ValueKey(r.id), child: wrap(i, r.id, row));
  }
}
