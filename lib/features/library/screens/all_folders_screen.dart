import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/widgets/full_screen_overlay.dart' show FullScreenOverlay, HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/home_formatting.dart';
import '../../home/widgets/home_trays.dart';
import '../providers/library_filter_provider.dart';
import '../services/folder_service.dart';
import '../widgets/library_rows.dart' show FolderEditHint, folderDotColor;

/// "See all N folders": the
/// overlay card titled "All folders" with a search field and Edit ⇄ Done
/// pinned under the header (`.hfl-top`, sticky) and one compact row per
/// folder (`homeFolderListHTML({ edit: true })`) scrolling below. Tapping a
/// folder goes back to Home filtered to it; Edit shows Rename / Delete on
/// each row; holding a row opens the folder sheet.
Future<void> showAllFoldersOverlay(BuildContext context, {BuildContext? origin}) async {
  final state = _AllFoldersState();
  try {
    await FullScreenOverlay.show(
      context,
      title: 'All folders',
      origin: origin,
      pinned: (_) => _AllFoldersTop(state: state),
      builder: (_) => _AllFoldersList(state: state),
    );
  } finally {
    state.dispose();
  }
}

/// The search text and edit mode, shared by the pinned top and the list.
class _AllFoldersState extends ChangeNotifier {
  bool _editing = false;
  String _query = '';

  bool get editing => _editing;
  String get query => _query;

  void toggleEditing() {
    _editing = !_editing;
    notifyListeners();
  }

  set query(String v) {
    _query = v;
    notifyListeners();
  }
}

/// `.hfl-top`: field + Edit, gap 4.
class _AllFoldersTop extends ConsumerWidget {
  const _AllFoldersTop({required this.state});
  final _AllFoldersState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final type = h.textStyles;
    final count = ref.watch(folderProvider).folders.length;
    return Row(
      children: [
        Expanded(
          child: _FolderSearchField(hint: 'Search ${plural(count, 'folder')}', onChanged: (v) => state.query = v),
        ),
        const SizedBox(width: HoloSpace.s1),
        ListenableBuilder(
          listenable: state,
          builder: (context, _) => HoloPressable(
            semanticLabel: state.editing ? 'Done editing folders' : 'Edit folders',
            onTap: () {
              HoloHaptics.selection();
              state.toggleEditing();
            },
            scale: .97,
            focusRadius: HoloRadius.pill,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 56),
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
              alignment: Alignment.center,
              child: Text(
                state.editing ? 'Done' : 'Edit',
                style: type.secondary.copyWith(color: h.editInk, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AllFoldersList extends ConsumerWidget {
  const _AllFoldersList({required this.state});
  final _AllFoldersState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListenableBuilder(listenable: state, builder: (context, _) => _build(context, ref));
  }

  Widget _build(BuildContext context, WidgetRef ref) {
    final h = context.holo;
    final type = h.textStyles;
    final editing = state.editing;
    final fs = ref.watch(folderProvider);
    // Same order as Home and the Library page (Q1 #16).
    final folders = foldersByUse(fs.folders, lastUsed: fs.lastUsed);
    final counts = ref.watch(visibleFolderCountsProvider);
    final filter = ref.watch(libraryFilterProvider);
    final total = ref.watch(recordingsProvider).valueOrNull?.length ?? 0;
    final q = state.query.trim().toLowerCase();
    final shown = folders.where((f) => q.isEmpty || f.toLowerCase().contains(q)).toList();
    final showAll = q.isEmpty || 'all recordings'.contains(q);
    final n = shown.length + (showAll ? 1 : 0);

    void goHome(void Function(LibraryFilterNotifier n) apply) {
      apply(ref.read(libraryFilterProvider.notifier));
      Navigator.of(context).popUntil((r) => r.isFirst);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, label: plural(n, 'folder'), child: const SizedBox.shrink()),
        if (n == 0)
          Padding(
            // `.hj-none`
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s6),
            child: Text(
              'No folder called “${state.query.trim()}”.',
              textAlign: TextAlign.center,
              style: type.secondary.copyWith(color: h.textSubtle),
            ),
          )
        else
          // `.hj-group`: rows 2 apart.
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: [
              if (showAll)
                _FolderListRow(
                  label: 'All recordings',
                  icon: HoloIcons.library,
                  count: total,
                  current: filter.isAll,
                  editing: false,
                  onTap: () => goHome((n) => n.clearAll()),
                ),
              for (final f in shown)
                _FolderListRow(
                  label: f,
                  // Same dot colour as the Library page's Folders card.
                  dotColor: folderDotColor(h, fs.folders.indexOf(f)),
                  count: counts[f] ?? 0,
                  current: filter.folder == f && filter.smartList == null,
                  editing: editing,
                  isDefault: f == defaultFolder,
                  onTap: () => editing ? showRenameFolderTray(context, ref, f) : goHome((n) => n.setFolder(f)),
                  onHold: () => showFolderSheet(
                    context,
                    ref,
                    folder: f,
                    count: counts[f] ?? 0,
                    onSelectAll: () {
                      ref.read(folderSelectAllRequestProvider.notifier).request(f);
                      Navigator.of(context).popUntil((r) => r.isFirst);
                    },
                  ),
                  onRename: () => showRenameFolderTray(context, ref, f),
                  onDelete: () => deleteFolderFlow(context, ref, folder: f, count: counts[f] ?? 0),
                ),
            ],
          ),
        // `.hfl .hf-hint`: 12, text-3, margin 8 8 0.
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s2, HoloSpace.s2, HoloSpace.s2, 0),
          child: FolderEditHint(
            editing: editing,
            off: 'Tap Edit to rename or delete folders.',
            on: 'Default can’t be renamed or deleted.',
            style: type.caption.copyWith(fontWeight: FontWeight.w400),
          ),
        ),
      ],
    );
  }
}

/// `.hj-field`: 52 tall, r18, `surface`, 1 px `line` ring (2 px focus ring
/// while typing), padding 0 16, search icon 20 + gap 8, text 16.
class _FolderSearchField extends StatefulWidget {
  const _FolderSearchField({required this.hint, required this.onChanged});
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  State<_FolderSearchField> createState() => _FolderSearchFieldState();
}

class _FolderSearchFieldState extends State<_FolderSearchField> {
  final _c = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final focused = _focus.hasFocus;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
      decoration: BoxDecoration(
        color: h.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: focused ? h.focus : h.line, width: focused ? 2 : 1),
      ),
      child: Row(
        children: [
          HoloIcon(HoloIcons.search, size: 20, color: h.textSubtle),
          const SizedBox(width: HoloSpace.s2),
          Expanded(
            child: TextField(
              controller: _c,
              focusNode: _focus,
              onChanged: widget.onChanged,
              textInputAction: TextInputAction.search,
              style: type.body.copyWith(color: h.text),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: widget.hint,
                hintStyle: type.body.copyWith(color: h.textSubtle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.hj-row`: min 48, padding 4 12 4 8, r14, gap 12; a 34×34 r11
/// accent-soft tile with the glyph (18, accent text) for All recordings, or
/// for a folder its 12 dp colour dot centred in the bare 34 slot
/// (`.hj-ic.is-dot`), the name (16, up to two lines) and the count (14,
/// text-3) in an 84 dp slot that Rename / Delete cross-fade into while
/// editing (`.hf-acts`, 160 ms). The current folder is tinted accent-soft.
/// No chevron.
class _FolderListRow extends StatelessWidget {
  const _FolderListRow({
    required this.label,
    this.icon,
    this.dotColor,
    required this.count,
    required this.current,
    required this.editing,
    required this.onTap,
    this.isDefault = false,
    this.onHold,
    this.onRename,
    this.onDelete,
  });

  final String label;
  final HoloIcons? icon;
  final Color? dotColor;
  final int count;
  final bool current;
  final bool editing;
  final bool isDefault;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final dur = context.motionDuration(const Duration(milliseconds: 160));
    final canEdit = onRename != null;

    final Widget body = Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.fromLTRB(HoloSpace.s2, HoloSpace.s1, HoloSpace.s3, HoloSpace.s1),
      decoration: BoxDecoration(color: current ? h.accentSoft : null, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: dotColor != null
                ? null
                : BoxDecoration(color: h.accentSoft, borderRadius: BorderRadius.circular(11)),
            alignment: Alignment.center,
            child: dotColor != null
                ? Container(width: 12, height: 12, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle))
                : HoloIcon(icon!, size: 18, color: h.accentText),
          ),
          const SizedBox(width: HoloSpace.s3),
          Expanded(
            child: Text(
              label,
              textDirection: contentDirection(label),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: type.body.copyWith(color: h.text, height: 1.25),
            ),
          ),
          const SizedBox(width: HoloSpace.s3),
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: canEdit ? 84 : 0),
            child: AnimatedOpacity(
              duration: dur,
              curve: HoloMotion.out,
              opacity: editing ? 0 : 1,
              child: Text(
                '$count',
                textAlign: TextAlign.right,
                style: HoloType.tabular(type.secondary.copyWith(color: h.textSubtle)),
              ),
            ),
          ),
        ],
      ),
    );
    final hold = editing ? null : onHold;
    final row = Semantics(
      button: true,
      selected: current ? true : null,
      label: '$label, ${plural(count, 'recording')}',
      hint: editing
          ? (isDefault ? null : 'Double tap to rename')
          : (hold == null ? null : 'Press and hold for folder options'),
      excludeSemantics: true,
      child: HoloPressable(
        onTap: onTap,
        scale: .98,
        focusRadius: 14,
        child: hold == null
            ? body
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: () {
                  HoloHaptics.light();
                  hold();
                },
                child: body,
              ),
      ),
    );
    if (!canEdit) return row;

    return Stack(
      children: [
        row,
        Positioned(
          top: 0,
          bottom: 0,
          right: 4,
          child: IgnorePointer(
            ignoring: !editing,
            child: ExcludeSemantics(
              excluding: !editing,
              child: AnimatedOpacity(
                duration: dur,
                curve: HoloMotion.out,
                opacity: editing ? 1 : 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Default: no Rename (its slot stays, so the lock lines up).
                    if (isDefault)
                      const SizedBox(width: 48)
                    else
                      _ActButton(icon: HoloIcons.edit, label: 'Rename $label', color: h.textMuted, onTap: onRename!),
                    if (isDefault)
                      Tooltip(
                        message: 'Default can’t be renamed or deleted',
                        child: SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: Opacity(
                              opacity: .55,
                              child: HoloIcon(HoloIcons.lock, size: 18, color: h.textSubtle),
                            ),
                          ),
                        ),
                      )
                    else
                      _ActButton(icon: HoloIcons.trash, label: 'Delete $label', color: h.danger, onTap: onDelete!),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ActButton extends StatelessWidget {
  const _ActButton({required this.icon, required this.label, required this.color, required this.onTap});
  final HoloIcons icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return HoloPressable(
      semanticLabel: label,
      onTap: onTap,
      scale: .94,
      focusRadius: HoloRadius.pill,
      child: SizedBox.square(
        dimension: 48,
        child: Center(child: HoloIcon(icon, size: 20, color: color)),
      ),
    );
  }
}
