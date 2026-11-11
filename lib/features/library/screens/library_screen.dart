import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart' show SmartList;
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/scroll_blur_header.dart';
import '../../../core/widgets/toast_host.dart' show ToastRoom;
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/home_formatting.dart';
import '../../home/widgets/home_top_bar.dart';
import '../../home/widgets/home_trays.dart';
import '../../home/widgets/import_flow.dart';
import '../providers/library_filter_provider.dart';
import '../services/folder_service.dart';
import '../widgets/library_rows.dart';
import 'all_folders_screen.dart';

/// ☰ → the Library page: a Folders card (the 6 most
/// recently used, "See all N folders ›", New folder, Import audio; Edit ⇄
/// Done shows Rename / Delete per row), a Smart lists card with live counts,
/// and Tags folded into one "N tags ›" row. App items live in Settings only.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _scroll = ScrollController();
  bool _editing = false;
  bool _tagsOpen = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _goHome(void Function(LibraryFilterNotifier n) apply) {
    apply(ref.read(libraryFilterProvider.notifier));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final folders = ref.watch(folderProvider);
    final counts = ref.watch(visibleFolderCountsProvider);
    final libCounts = ref.watch(libraryCountsProvider).valueOrNull;
    final tagCounts = ref.watch(tagCountsProvider).valueOrNull ?? const <String, int>{};
    final filter = ref.watch(libraryFilterProvider);
    final total = ref.watch(recordingsProvider).valueOrNull?.length ?? 0;
    final top = topFolders(folders.folders, lastUsed: folders.lastUsed, openFolder: filter.folder);
    final headerHeight = ScrollBlurHeader.heightOf(context);
    final sortedTags = tagCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    final smart = [
      (SmartList.needsSummary, HoloIcons.prompt, libCounts?.needsSummary ?? 0),
      (SmartList.inProgress, HoloIcons.waveform, libCounts?.inProgress ?? 0),
      (SmartList.notTranscribed, HoloIcons.mic, libCounts?.notTranscribed ?? 0),
      (SmartList.thisWeek, HoloIcons.clock, libCounts?.thisWeek ?? 0),
    ];

    return HoloScreenBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // SizedBox.expand: the Scaffold's loose body constraints would size
        // the Stack to its only unpositioned child (the 116 px header).
        body: SizedBox.expand(
          child: Stack(
          children: [
            Positioned.fill(
              child: ListView(
                controller: _scroll,
                // `.page-pad`: 0 s5 s8 (the title's own s5 inset matches it).
                padding: EdgeInsets.fromLTRB(
                    HoloSpace.s5, headerHeight, HoloSpace.s5, MediaQuery.paddingOf(context).bottom + HoloSpace.s8),
                children: [
                  // `.page-title`: padding s2 _ s4, inherited 1.5 line height.
                  // Its bottom s4 is cut by 7: the Folders head below starts 7
                  // higher so its 48 dp Edit button can centre on the label.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, HoloSpace.s2, 0, HoloSpace.s4 - 7),
                    child: Semantics(
                      header: true,
                      child: Text('Library', style: type.screenTitle.copyWith(height: 1.5)),
                    ),
                  ),
                  // Folders. `.hl-head` is the 34 dp group label, and `.hf-edit`
                  // (48 tall, margin -10 0 -10 0, right -s2) overhangs it. Here
                  // the Edit button overlaps the card's top edge instead (it
                  // paints and takes taps above it), so the label, the card and
                  // the button sit where the design has them and the target
                  // stays 48 dp.
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Padding(padding: EdgeInsets.only(top: 7), child: GroupLabel('Folders')),
                          LibraryGroup(children: [
                            LibraryRow(
                              icon: HoloIcons.library,
                              label: 'All recordings',
                              count: total,
                              current: filter.isAll,
                              onTap: () => _goHome((n) => n.clearAll()),
                            ),
                            for (final f in top)
                              FolderRow(
                                folder: f,
                                count: counts[f] ?? 0,
                                colorIndex: folders.folders.indexOf(f),
                                current: filter.folder == f && filter.smartList == null,
                                editing: _editing,
                                onTap: () => _editing
                                    ? showRenameFolderTray(context, ref, f)
                                    : _goHome((n) => n.setFolder(f)),
                                onHold: () => showFolderSheet(
                                  context,
                                  ref,
                                  folder: f,
                                  count: counts[f] ?? 0,
                                  onSelectAll: () {
                                    ref.read(folderSelectAllRequestProvider.notifier).request(f);
                                    Navigator.of(context).pop();
                                  },
                                ),
                                onRename: () => showRenameFolderTray(context, ref, f),
                                onDelete: () => deleteFolderFlow(context, ref, folder: f, count: counts[f] ?? 0),
                              ),
                            if (folders.folders.length > homeFolderCap)
                              LibraryRow(
                                icon: HoloIcons.folder,
                                label: 'See all ${folders.folders.length} folders',
                                quiet: true,
                                chevron: true,
                                onTap: () => showAllFoldersOverlay(context),
                              ),
                            LibraryRow(
                              icon: HoloIcons.folderPlus,
                              label: 'New folder',
                              quiet: true,
                              chevron: false,
                              onTap: () => showNewFolderTray(context, ref),
                            ),
                            LibraryRow(
                              icon: HoloIcons.fileUp,
                              label: 'Import audio',
                              quiet: true,
                              chevron: false,
                              onTap: () => runAudioImport(context, ref),
                            ),
                          ]),
                        ],
                      ),
                      Positioned(
                        top: 0,
                        right: -HoloSpace.s2,
                        child: HoloPressable(
                          semanticLabel: _editing ? 'Done editing folders' : 'Edit folders',
                          onTap: () {
                            HoloHaptics.selection();
                            setState(() => _editing = !_editing);
                          },
                          scale: .97,
                          focusRadius: HoloRadius.pill,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48, minWidth: 56),
                            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                            alignment: Alignment.center,
                            child: Text(_editing ? 'Done' : 'Edit',
                                style: type.secondary.copyWith(color: h.editInk, fontWeight: FontWeight.w600)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s5),
                    child: FolderEditHint(
                      editing: _editing,
                      off: 'Tap Edit to rename or delete a folder, or press and hold it.',
                      on: 'Default can’t be renamed or deleted. Tap Done when you’re finished.',
                      style: type.caption.copyWith(fontWeight: FontWeight.w400),
                    ),
                  ),
                  // Smart lists
                  GroupLabel('Smart lists'),
                  LibraryGroup(children: [
                    for (final (list, icon, n) in smart)
                      LibraryRow(
                        icon: icon,
                        label: list.label,
                        count: n,
                        current: filter.smartList == list,
                        onTap: () => _goHome((f) => f.setSmartList(list)),
                      ),
                  ]),
                  const SizedBox(height: HoloSpace.s5),
                  // Tags
                  if (sortedTags.isNotEmpty) ...[
                    GroupLabel('Tags'),
                    LibraryGroup(children: [
                      LibraryRow(
                        icon: HoloIcons.tag,
                        label: plural(sortedTags.length, 'tag'),
                        chevron: true,
                        chevronTurned: _tagsOpen,
                        expanded: _tagsOpen,
                        onTap: () => setState(() => _tagsOpen = !_tagsOpen),
                      ),
                      // Opening fades the chips in from 4 dp
                      // above (180 ms ease-out; none under reduced motion);
                      // closing hides them at once.
                      if (_tagsOpen)
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: context.reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
                          curve: HoloMotion.out,
                          builder: (_, t, child) => Opacity(
                            opacity: t,
                            child: Transform.translate(offset: Offset(0, -4 * (1 - t)), child: child),
                          ),
                          child: Container(
                            width: double.infinity,
                            // Chips carry 4 dp above and below (44 dp targets), so the
                            // box pads 4 less and the run gap is theirs.
                            padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s4, HoloSpace.s3),
                            color: h.surface,
                            child: Wrap(
                              spacing: HoloSpace.s2,
                              children: [
                                for (final e in sortedTags)
                                  TagCountChip(
                                    tag: e.key,
                                    count: e.value,
                                    on: filter.tags.contains(e.key),
                                    onTap: () => _goHome((n) {
                                      if (!filter.tags.contains(e.key)) n.toggleTag(e.key);
                                    }),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ]),
                    const SizedBox(height: HoloSpace.s5),
                  ],
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
                    child: Text('API usage, keys and help are in Settings.',
                        style: type.caption.copyWith(fontWeight: FontWeight.w400)),
                  ),
                  // So the last line can scroll clear of a toast.
                  const ToastRoom(),
                ],
              ),
            ),
            ScrollBlurHeader(
              style: ScrollHeaderStyle.hairline,
              controller: _scroll,
              child: SizedBox(
                height: HoloSpace.topBar,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s1, 0, HoloSpace.s2, 0),
                  child: Row(children: [
                    HomeBarButton(icon: HoloIcons.back, label: 'Back', onTap: () => Navigator.of(context).maybePop()),
                  ]),
                ),
              ),
            ),
          ],
        ),
        )
      ),
    );
  }
}
