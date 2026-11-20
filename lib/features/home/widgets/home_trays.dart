import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../library/providers/library_filter_provider.dart';
import '../../library/services/folder_service.dart';
import '../../settings/providers/settings_provider.dart';
import '../../transcription/providers/tag_provider.dart';
import '../providers/recordings_provider.dart';
import '../services/recording_rename.dart';
import 'holo_context_sheet.dart';
import 'home_formatting.dart';

// ---------------------------------------------------------------------------
// Shared tray pieces
// ---------------------------------------------------------------------------

class TrayButton extends StatelessWidget {
  const TrayButton.primary({super.key, required this.label, required this.onTap, this.enabled = true})
      : _kind = _Kind.primary;
  const TrayButton.tonal({super.key, required this.label, required this.onTap, this.enabled = true})
      : _kind = _Kind.tonal;
  const TrayButton.danger({super.key, required this.label, required this.onTap, this.enabled = true})
      : _kind = _Kind.danger;
  const TrayButton.text({super.key, required this.label, required this.onTap, this.enabled = true})
      : _kind = _Kind.text;

  final String label;
  final VoidCallback onTap;
  final bool enabled;
  final _Kind _kind;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final (Color? fill, Gradient? gradient, Color ink) = switch (_kind) {
      _Kind.primary => (null, h.accentGradient, h.onGradient),
      _Kind.tonal => (h.accentSoft, null, h.accentText),
      _Kind.danger => (h.dangerStrong, null, h.onDanger),
      _Kind.text => (null, null, h.accentText),
    };
    return Expanded(
      child: Opacity(
        opacity: enabled ? 1 : .45,
        child: HoloPressable(
          semanticLabel: label,
          onTap: enabled ? onTap : null,
          scale: .97,
          focusRadius: HoloRadius.pill,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
            decoration: BoxDecoration(
              color: fill,
              gradient: gradient,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: h.textStyles.button.copyWith(fontSize: 15, color: ink)),
          ),
        ),
      ),
    );
  }
}

enum _Kind { primary, tonal, danger, text }

/// A text field that owns its controller (never create the
/// controller in the code that calls `show`).
class TrayTextField extends StatefulWidget {
  const TrayTextField({
    super.key,
    required this.label,
    required this.initial,
    required this.onChanged,
    required this.onSubmit,
    this.hint,
    this.error,
    this.selectAll = false,
  });
  final String label;
  final String initial;
  final String? hint;
  final String? error;
  final bool selectAll;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmit;

  @override
  State<TrayTextField> createState() => _TrayTextFieldState();
}

class _TrayTextFieldState extends State<TrayTextField> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    if (widget.selectAll) {
      _c.selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.label, style: type.caption.copyWith(color: h.textMuted)),
        const SizedBox(height: 6),
        TextField(
          controller: _c,
          autofocus: true,
          textInputAction: TextInputAction.done,
          style: type.body,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmit,
          decoration: InputDecoration(hintText: widget.hint, errorText: widget.error),
        ),
      ],
    );
  }
}

Widget _trayBody(BuildContext context, {required Widget child, required List<Widget> actions}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s4, HoloSpace.s4),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        const SizedBox(height: HoloSpace.s4),
        Row(children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: HoloSpace.s2),
            actions[i],
          ],
        ]),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Move to folder (+ New folder step)
// ---------------------------------------------------------------------------

/// Move → folder list; "New folder…" morphs to a second step. On a move the
/// toast offers Undo (N3). Returns true when something moved.
Future<bool> showMoveTray(
  BuildContext context,
  WidgetRef ref, {
  required List<Recording> recordings,
  BuildContext? origin,
}) async {
  final noun = plural(recordings.length, 'recording');
  final result = await MorphingTray.show<String>(
    context,
    origin: origin,
    step: TrayStep(
      id: 'move',
      title: 'Move $noun',
      builder: (ctx) => _MoveStep(recordings: recordings),
    ),
  );
  if (result == null || !context.mounted) return false;
  final prev = await ref.read(folderProvider.notifier).moveRecordings(recordings, result);
  if (!context.mounted) return false;
  if (prev.isEmpty) {
    showHoloToast(context, 'Already in $result', kind: ToastKind.info);
    return false;
  }
  showHoloToast(
    context,
    'Moved ${plural(prev.length, 'recording')} to $result',
    kind: ToastKind.success,
    undo: () => ref.read(folderProvider.notifier).restoreFolders(prev),
  );
  return true;
}

class _MoveStep extends ConsumerWidget {
  const _MoveStep({required this.recordings});
  final List<Recording> recordings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(folderProvider).folders;
    final tray = MorphingTray.of(context);
    return MoveFolderList(
      folders: folders,
      counts: ref.watch(visibleFolderCountsProvider),
      here: {for (final f in folders) if (recordings.every((r) => r.folder == f)) f},
      onPick: tray.close,
      onNewFolder: () => tray.go(TrayStep(
        id: 'newFolder',
        title: 'New folder',
        builder: (ctx) => _NewFolderStep(
          primaryLabel: 'Create and move',
          onCreated: (name) => MorphingTray.of(ctx).close(name),
        ),
      )),
    );
  }
}

/// The Move tray's body: a row per folder (its count; "Already here" on the
/// one every recording is in), "New folder…", and the drag hint. The tray
/// shows it, and so does the Help demo, so both look the same. [rowKeys] key
/// the folder rows (the demo's finger).
class MoveFolderList extends StatelessWidget {
  const MoveFolderList({
    super.key,
    required this.folders,
    required this.counts,
    required this.here,
    required this.onPick,
    required this.onNewFolder,
    this.rowKeys = const {},
  });

  final List<String> folders;
  final Map<String, int> counts;
  final Set<String> here;
  final ValueChanged<String> onPick;
  final VoidCallback onNewFolder;
  final Map<String, Key> rowKeys;

  @override
  Widget build(BuildContext context) {
    final type = context.holo.textStyles;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s1, HoloSpace.s3, HoloSpace.s3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < folders.length; i++)
            _OptRow(
              key: rowKeys[folders[i]],
              icon: HoloIcons.folder,
              label: folders[i],
              help: here.contains(folders[i]) ? 'Already here' : null,
              trailing: '${counts[folders[i]] ?? 0}',
              semanticValue: '${i + 1} of ${folders.length + 1}',
              onTap: () => onPick(folders[i]),
            ),
          _OptRow(
            icon: HoloIcons.folderPlus,
            label: 'New folder…',
            chevron: true,
            semanticValue: '${folders.length + 1} of ${folders.length + 1}',
            onTap: onNewFolder,
          ),
          const SizedBox(height: HoloSpace.s1),
          Text(
            // D35: holding a row opens its menu; only a selection drags.
            'Or select recordings on Home and drag them onto a folder.',
            style: type.caption.copyWith(fontWeight: FontWeight.w400),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _OptRow extends StatelessWidget {
  const _OptRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    required this.semanticValue,
    this.help,
    this.trailing,
    this.chevron = false,
  });
  final HoloIcons icon;
  final String label;
  final String? help;
  final String? trailing;
  final bool chevron;
  final String semanticValue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return HoloPressable(
      semanticLabel: help == null ? label : '$label, $help',
      semanticValue: semanticValue,
      onTap: onTap,
      scale: HoloMotionFixes.rowPressScale,
      focusRadius: 14,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
        child: Row(
          children: [
            HoloIcon(icon, size: 20, color: h.textMuted),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: type.body.copyWith(fontSize: 15)),
                  if (help != null) Text(help!, style: type.caption.copyWith(fontWeight: FontWeight.w400)),
                ],
              ),
            ),
            if (trailing != null) Text(trailing!, style: HoloType.tabular(type.meta)),
            if (chevron) HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle),
          ],
        ),
      ),
    );
  }
}

class _NewFolderStep extends ConsumerStatefulWidget {
  const _NewFolderStep({required this.primaryLabel, required this.onCreated, this.markUsed = true});
  final String primaryLabel;
  final ValueChanged<String> onCreated;
  final bool markUsed;

  @override
  ConsumerState<_NewFolderStep> createState() => _NewFolderStepState();
}

class _NewFolderStepState extends ConsumerState<_NewFolderStep> {
  String _draft = '';
  String? _error;

  Future<void> _create() async {
    final v = _draft.trim();
    if (v.isEmpty) {
      setState(() => _error = 'Enter a folder name.');
      return;
    }
    if (ref.read(folderProvider.notifier).exists(v)) {
      setState(() => _error = 'A folder called “$v” already exists. Choose another name.');
      return;
    }
    final name = await ref.read(folderProvider.notifier).create(v, markUsed: widget.markUsed);
    if (!mounted) return;
    widget.onCreated(name);
  }

  @override
  Widget build(BuildContext context) {
    final tray = MorphingTray.of(context);
    return _trayBody(
      context,
      child: TrayTextField(
        label: 'Folder name',
        initial: '',
        hint: 'e.g. Interviews',
        error: _error,
        onChanged: (v) => setState(() {
          _draft = v;
          _error = null;
        }),
        onSubmit: (_) => _create(),
      ),
      actions: [
        // A tray's Cancel is tonal (its dialog fallback's
        // text button becomes `btn-tonal`), like Rename's.
        if (tray.canGoBack)
          TrayButton.tonal(label: 'Back', onTap: tray.back)
        else
          TrayButton.tonal(label: 'Cancel', onTap: () => tray.close()),
        TrayButton.primary(label: widget.primaryLabel, onTap: _create),
      ],
    );
  }
}

/// The New folder tray on its own; returns the created folder's name (null
/// = cancelled). [markUsed]: see [FolderNotifier.create].
Future<String?> askNewFolder(BuildContext context, {BuildContext? origin, bool markUsed = true}) =>
    MorphingTray.show<String>(
      context,
      origin: origin,
      step: TrayStep(
        id: 'newFolder',
        title: 'New folder',
        builder: (ctx) => _NewFolderStep(
          primaryLabel: 'Create',
          markUsed: markUsed,
          onCreated: (n) => MorphingTray.of(ctx).close(n),
        ),
      ),
    );

/// "New folder" on its own (list ⋮, Library page). Toast with Open.
Future<void> showNewFolderTray(BuildContext context, WidgetRef ref, {BuildContext? origin}) async {
  final name = await askNewFolder(context, origin: origin);
  if (name == null || !context.mounted) return;
  showHoloToast(
    context,
    'Folder “$name” created',
    kind: ToastKind.success,
    action: ToastAction('Open', () => ref.read(libraryFilterProvider.notifier).setFolder(name)),
  );
}

// ---------------------------------------------------------------------------
// Rename recording / folder
// ---------------------------------------------------------------------------

Future<void> showRenameRecordingTray(BuildContext context, WidgetRef ref, Recording recording,
    {BuildContext? origin}) async {
  final title = await MorphingTray.show<String>(
    context,
    origin: origin,
    step: TrayStep(
      id: 'rename',
      title: 'Rename recording',
      builder: (ctx) => _RenameStep(label: 'Title', initial: recording.title, emptyError: 'Enter a title.'),
    ),
  );
  if (title == null || title == recording.title || !context.mounted) return;
  // The audio file is renamed too, when it can be (recording_rename.dart).
  await renameRecording(ref.read(databaseProvider), recording.id, title);
  ref.invalidate(recordingsProvider);
  if (context.mounted) showHoloToast(context, 'Renamed to “$title”', kind: ToastKind.success);
}

Future<void> showRenameFolderTray(BuildContext context, WidgetRef ref, String folder, {BuildContext? origin}) async {
  if (folder == defaultFolder) return; // Default can't be renamed
  final name = await MorphingTray.show<String>(
    context,
    origin: origin,
    step: TrayStep(
      id: 'renameFolder',
      title: 'Rename folder',
      builder: (ctx) => _RenameStep(
        label: 'Folder name',
        initial: folder,
        emptyError: 'Enter a folder name.',
        validate: (v) => v != folder && ref.read(folderProvider.notifier).exists(v)
            ? 'A folder called “$v” already exists. Choose another name.'
            : null,
      ),
    ),
  );
  if (name == null || name == folder || !context.mounted) return;
  await ref.read(folderProvider.notifier).rename(folder, name);
  if (context.mounted) showHoloToast(context, 'Folder renamed', kind: ToastKind.success);
}

class _RenameStep extends StatefulWidget {
  const _RenameStep({required this.label, required this.initial, required this.emptyError, this.validate});
  final String label;
  final String initial;
  final String emptyError;
  final String? Function(String value)? validate;

  @override
  State<_RenameStep> createState() => _RenameStepState();
}

class _RenameStepState extends State<_RenameStep> {
  late String _draft = widget.initial;
  String? _error;

  void _save() {
    final v = _draft.trim();
    if (v.isEmpty) {
      setState(() => _error = widget.emptyError);
      return;
    }
    final err = widget.validate?.call(v);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    MorphingTray.of(context).close(v);
  }

  @override
  Widget build(BuildContext context) {
    return _trayBody(
      context,
      child: TrayTextField(
        label: widget.label,
        initial: widget.initial,
        selectAll: true,
        error: _error,
        onChanged: (v) => setState(() {
          _draft = v;
          _error = null;
        }),
        onSubmit: (_) => _save(),
      ),
      actions: [
        TrayButton.tonal(label: 'Cancel', onTap: () => MorphingTray.of(context).close()),
        TrayButton.primary(label: 'Save', onTap: _save),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Tags
// ---------------------------------------------------------------------------

/// Tag N recordings: the configured tags plus every tag already in the
/// library, as chips; "Add N tags" writes them as manual tags.
Future<void> showTagTray(BuildContext context, WidgetRef ref, {required List<Recording> recordings,
    BuildContext? origin}) async {
  final picked = await MorphingTray.show<Set<String>>(
    context,
    origin: origin,
    step: TrayStep(
      id: 'tag',
      title: 'Tag ${plural(recordings.length, 'recording')}',
      builder: (ctx) => _TagStep(recordings: recordings),
    ),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  final db = ref.read(databaseProvider);
  for (final r in recordings) {
    await db.insertTagsForRecording(r.id, picked.toList(), isAutoGenerated: false);
    ref.invalidate(tagsForRecordingProvider(r.id));
  }
  ref.invalidate(allDistinctTagsProvider);
  if (context.mounted) showHoloToast(context, 'Added ${plural(picked.length, 'tag')}', kind: ToastKind.success);
}

class _TagStep extends ConsumerStatefulWidget {
  const _TagStep({required this.recordings});
  final List<Recording> recordings;

  @override
  ConsumerState<_TagStep> createState() => _TagStepState();
}

class _TagStepState extends ConsumerState<_TagStep> {
  final Set<String> _on = {};

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final configured = ref.watch(settingsProvider).valueOrNull?.configuredTags ?? const <String>[];
    final existing = ref.watch(allDistinctTagsProvider).valueOrNull ?? const <String>[];
    final have = widget.recordings.length == 1
        ? (ref.watch(tagsForRecordingProvider(widget.recordings.single.id)).valueOrNull ?? const <RecordingTag>[])
            .map((t) => t.tag)
            .toSet()
        : <String>{};
    final all = <String>{...configured, ...existing}.where((t) => !have.contains(t)).toList();
    final tray = MorphingTray.of(context);
    return _trayBody(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('All tags', style: type.caption.copyWith(color: h.textMuted)),
          const SizedBox(height: HoloSpace.s2),
          if (all.isEmpty)
            Text('No tags yet. Add some in Settings › Tags, or let holo suggest them after transcribing.',
                style: type.secondary)
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in all)
                  HoloPressable(
                    semanticLabel: t,
                    selected: _on.contains(t),
                    onTap: () => setState(() {
                      if (!_on.remove(t)) _on.add(t);
                    }),
                    scale: .96,
                    focusRadius: HoloRadius.pill,
                    child: AnimatedContainer(
                      duration: context.motionDuration(HoloMotion.xs),
                      constraints: const BoxConstraints(minHeight: 40, maxWidth: 240),
                      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                      decoration: BoxDecoration(
                        color: _on.contains(t) ? h.pill : h.surface,
                        borderRadius: BorderRadius.circular(HoloRadius.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_on.contains(t)) ...[
                            HoloIcon(HoloIcons.check, size: 16, color: h.onPill),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(t,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type.chip.copyWith(color: _on.contains(t) ? h.onPill : h.text)),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          if (have.isNotEmpty) ...[
            const SizedBox(height: HoloSpace.s3),
            Text('Already tagged: ${have.join(', ')}', style: type.caption.copyWith(fontWeight: FontWeight.w400)),
          ],
        ],
      ),
      actions: [
        TrayButton.tonal(label: 'Cancel', onTap: () => tray.close()),
        TrayButton.primary(
          label: _on.isEmpty ? 'Choose tags' : 'Add ${plural(_on.length, 'tag')}',
          enabled: _on.isNotEmpty,
          onTap: () => tray.close(Set<String>.from(_on)),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Delete (confirm, then forever, D8)
// ---------------------------------------------------------------------------

/// The floating confirm tray (✕, trash, Cancel / Delete).
/// [origin] is the row or bar button it grows out of, when known.
Future<bool> confirmDeleteRecordings(BuildContext context, List<Recording> recordings, {BuildContext? origin}) {
  return showConfirmTray(
    context,
    origin: origin,
    title: deleteRecordingsTitle(recordings.length),
    message: deleteRecordingsMessage(
      recordings.length,
      recordingTitle: recordings.length == 1 ? recordings.single.title : null,
    ),
  );
}

enum _FolderDelete { moveToDefault, deleteAll }

// ---------------------------------------------------------------------------
// Folder sheet + delete flow (Home chip hold, Library rows)
// ---------------------------------------------------------------------------

/// Rename · Delete · Select all in folder, as the bottom sheet. Default
/// shows Rename turned off, with the reason, and no Delete.
Future<void> showFolderSheet(
  BuildContext context,
  WidgetRef ref, {
  required String folder,
  required int count,
  VoidCallback? onSelectAll,
}) {
  final isDefault = folder == defaultFolder;
  return showHoloContextSheet(
    context,
    title: folder,
    items: [
      ContextSheetItem(
        icon: HoloIcons.edit,
        label: 'Rename folder',
        sub: isDefault ? 'Default can’t be renamed or deleted' : null,
        enabled: !isDefault,
        onTap: () => showRenameFolderTray(context, ref, folder),
      ),
      if (!isDefault)
        ContextSheetItem(
          icon: HoloIcons.trash,
          label: 'Delete folder',
          sub: plural(count, 'recording'),
          danger: true,
          onTap: () => deleteFolderFlow(context, ref, folder: folder, count: count),
        ),
      if (count > 0 && onSelectAll != null)
        ContextSheetItem(icon: HoloIcons.select, label: 'Select all in folder', onTap: onSelectAll),
    ],
  );
}

/// Empty folder → confirm. With recordings → "Move recordings to Default" or
/// "Delete folder and recordings". Keeping the recordings gets a toast with
/// Undo: the folder is only hidden until the toast has gone (or
/// the app is paused), so nothing is lost before the commit. Deleting the
/// recordings too follows the recording rule (D8): picking it in the dialog
/// is the confirmation, then everything is gone for good, no Undo.
Future<void> deleteFolderFlow(BuildContext context, WidgetRef ref, {required String folder, required int count}) async {
  if (folder == defaultFolder) return;
  if (count == 0) {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete “$folder”?',
      message: 'This folder is empty.',
      confirmLabel: 'Delete folder',
      destructive: true,
      // Design: no glyph on this one (340×181); the choice dialog below keeps it.
    );
    if (!ok || !context.mounted) return;
    _deleteFolderWithUndo(context, ref, folder: folder, count: 0);
    return;
  }
  // One dialog with the two outcomes stacked and a
  // text Cancel. Picking a choice is the confirmation (the design has no
  // second dialog); "Delete folder and recordings" is final (D8).
  final r = await showChoiceDialog<_FolderDelete>(
    context,
    icon: HoloIcons.folder,
    title: 'Delete “$folder”?',
    message: 'This folder has ${plural(count, 'recording')}. What should happen to them?',
    choices: const [
      DialogChoice(label: 'Move recordings to Default', value: _FolderDelete.moveToDefault),
      DialogChoice(label: 'Delete folder and recordings', value: _FolderDelete.deleteAll, style: DialogButtonStyle.danger),
    ],
  );
  if (r == null || !context.mounted) return;
  switch (r) {
    case _FolderDelete.moveToDefault:
      _deleteFolderWithUndo(context, ref, folder: folder, count: count);
    case _FolderDelete.deleteAll:
      await ref.read(folderProvider.notifier).delete(folder, moveToDefault: false);
      if (context.mounted) {
        showHoloToast(context, 'Folder “$folder” and ${plural(count, 'recording')} deleted', kind: ToastKind.delete);
      }
  }
}

/// Hides the folder now (recordings stay), shows the Undo toast, and commits
/// the delete when the toast leaves without Undo. `runUndo` closes the toast
/// *before* it calls undo, so the commit waits a beat and the one-shot
/// [PendingFolderDelete] settles the race either way.
void _deleteFolderWithUndo(BuildContext context, WidgetRef ref, {required String folder, required int count}) {
  final pending = ref.read(folderProvider.notifier).deletePending(folder);
  final toasts = GlassToasts.of(context);
  late final ToastHandle handle;
  void onToastsChanged() {
    if (handle.isShowing) return;
    toasts.removeListener(onToastsChanged);
    Future.delayed(const Duration(milliseconds: 100), pending.commit);
  }

  handle = showHoloToast(
    context,
    'Folder “$folder” deleted',
    sub: count > 0 ? 'Its recordings move to Default' : null,
    kind: ToastKind.delete,
    undo: () {
      toasts.removeListener(onToastsChanged);
      pending.undo();
    },
  );
  pending.onCommitted = () {
    toasts.removeListener(onToastsChanged);
    if (handle.isShowing) handle.dismiss();
  };
  toasts.addListener(onToastsChanged);
}
