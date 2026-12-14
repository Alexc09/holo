// Settings › Voice profiles › IMPORT AND EXPORT.
//
// Export: a checklist (all ticked) with Select all (on / off / mixed, "2 of
// 4"), the live line "2 people · 54 s of voice · about 218 KB", "Export 2
// people" (off with nobody) → File ready `holo_voices_YYYY-MM-DD.zip` →
// Share / Save to phone.
// Import: the system document picker (.zip only) → checklist of the file's
// people (Select all; Other file) → Keep both / Replace / Skip for a name
// already saved → "Before you save" once → "Imported N people" with Undo. A
// full backup or any other file is refused with a toast.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_text.dart';
import '../../../core/motion/motion.dart';
import '../../../core/services/document_picker.dart';
import '../../../core/services/share_sheet.dart';
import '../../../core/services/storage_access.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../backup/services/backup_service.dart';
import '../../backup/services/save_folder.dart';
import '../../settings/widgets/settings_kit.dart';
import '../../transcription/widgets/recording_trays.dart' show SpeakerAvatar;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';
import '../services/voice_archive.dart';
import 'voice_bar.dart';
import 'voice_consent.dart';

// ---------------------------------------------------------------------------
// The checklist logic (tested in test/voice_io_trays_test.dart)

/// The Select all row: every person ticked, none, or some ("mixed").
enum SelectAllState { none, some, all }

SelectAllState selectAllState(int total, int picked) {
  if (total > 0 && picked >= total) return SelectAllState.all;
  return picked > 0 ? SelectAllState.some : SelectAllState.none;
}

/// Ticks or unticks [id] in [picked]; a null [id] is Select all: with
/// everyone of [ids] ticked it unticks them all, else it ticks them all.
void togglePick(Set<String> picked, List<String> ids, String? id) {
  if (id != null) {
    if (!picked.remove(id)) picked.add(id);
    return;
  }
  if (ids.every(picked.contains)) {
    picked.removeAll(ids);
  } else {
    picked.addAll(ids);
  }
}

/// "218 KB", "1.4 MB" (`vpSize`: 1000s, at least 1 KB).
String voiceSizeLabel(int bytes) {
  final kb = (bytes / 1000).round().clamp(1, 1 << 40);
  return kb >= 1000 ? '${(kb / 1000).toStringAsFixed(1)} MB' : '$kb KB';
}

/// The live line under a checklist: "2 people · 54 s of voice · about
/// 218 KB" ([bytes] only for an export), or "Pick at least one person".
/// Each part stays on one line (non-breaking spaces inside).
String voicePickSummary({required int people, required int totalMs, int? bytes}) {
  if (people == 0) return 'Pick at least one person';
  String keep(String s) => s.replaceAll(' ', ' ');
  return [
    keep(plural(people, 'person', 'people')),
    keep('${voiceSec(totalMs)} of voice'),
    if (bytes != null) keep('about ${voiceSizeLabel(bytes)}'),
  ].join(' · ');
}

/// "Export 2 people" / "Import 1 person"; just the verb with nobody picked.
String voicePickButton(String verb, int people) => people == 0 ? verb : '$verb ${plural(people, 'person', 'people')}';

// ---------------------------------------------------------------------------
// Export

class _ExportFlow extends ChangeNotifier {
  _ExportFlow(this.people, this.archive, this.toasts) : picked = {for (final p in people) p.id} {
    _measure();
  }

  final List<VoicePerson> people;
  final VoiceArchive archive;
  final GlassToasts toasts;
  final Set<String> picked;
  bool busy = false;
  String? path;
  int? bytes;

  /// The folder Save to phone used last (shared with backups), or null.
  String? saveFolder;

  void setSaveFolder(String? dir) {
    saveFolder = dir;
    notifyListeners();
  }

  List<VoicePerson> get chosen => [for (final p in people) if (picked.contains(p.id)) p];

  /// The picked people's file size ([VoiceArchive.exportBytes]); null while
  /// it is measured.
  int? estimate;
  int _measuring = 0;

  Future<void> _measure() async {
    final gen = ++_measuring;
    estimate = null;
    try {
      final bytes = await archive.exportBytes(chosen);
      if (gen != _measuring) return;
      estimate = bytes;
      notifyListeners();
    } catch (e) {
      // The line just leaves the size out.
      if (kDebugMode) debugPrint('[VoiceExport] size not measured: $e');
    }
  }

  void toggle(String? id) {
    togglePick(picked, [for (final p in people) p.id], id);
    unawaited(_measure());
    notifyListeners();
  }

  void setBusy(bool v) {
    busy = v;
    notifyListeners();
  }
}

/// Export: pick people → File ready → Share / Save to phone.
Future<void> showVoiceExportTray(BuildContext context, WidgetRef ref, {BuildContext? origin}) async {
  final repo = ref.read(voiceRepositoryProvider);
  final people = ref.read(voicePeopleProvider).valueOrNull ?? await repo.getPeople();
  if (!context.mounted || people.isEmpty) return;
  final flow = _ExportFlow(people, VoiceArchive(repo), GlassToasts.of(context));
  await MorphingTray.show<void>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Export voice profiles',
      builder: (_) => _ExportPickBody(flow: flow),
      footer: (_) => ListenableBuilder(
        listenable: flow,
        builder: (context, _) {
          final n = flow.picked.length;
          return VoiceTrayFooter(
            children: [
              HoloButton(label: 'Cancel', kind: HoloButtonKind.tonal, onTap: () => MorphingTray.of(context).close()),
              HoloButton(
                label: voicePickButton('Export', n),
                icon: HoloIcons.download,
                onTap: n == 0 || flow.busy ? null : () => _export(context, flow),
              ),
            ],
          );
        },
      ),
    ),
  );
  // Not disposed: the tray's closing animation may still rebuild with it.
}

Future<void> _export(BuildContext context, _ExportFlow flow) async {
  final tray = MorphingTray.of(context);
  flow.setBusy(true);
  try {
    final path = await flow.archive.exportPeople([for (final p in flow.chosen) p.id]);
    flow.path = path;
    flow.bytes = await File(path).length();
  } catch (_) {
    flow.toasts.show('Couldn’t make the file', kind: ToastKind.error, sub: 'Try again');
    return;
  } finally {
    flow.setBusy(false);
  }
  flow.saveFolder = SaveFolderMemory(await SharedPreferences.getInstance()).folder;
  tray.go(TrayStep(
    title: 'File ready',
    builder: (_) => _ExportReadyBody(flow: flow),
    footer: (context) => ListenableBuilder(
      listenable: flow,
      builder: (context, _) => _ExportReadyFooter(flow: flow),
    ),
  ));
}

/// Share / Save to phone; after a first save, "Save to Download again" on
/// its own line above Share / Pick another folder.
class _ExportReadyFooter extends StatelessWidget {
  const _ExportReadyFooter({required this.flow});
  final _ExportFlow flow;

  @override
  Widget build(BuildContext context) {
    final share = HoloButton(
      label: 'Share',
      icon: HoloIcons.share,
      kind: HoloButtonKind.tonal,
      onTap: () => _share(context, flow),
    );
    final folder = flow.saveFolder;
    if (folder == null) {
      return VoiceTrayFooter(
        children: [
          share,
          HoloButton(label: 'Save to phone', icon: HoloIcons.download, autofocus: true, onTap: () => _save(context, flow)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TrayActions(
          top: 0,
          children: [
            HoloButton(
              label: AppText.saveToFolderAgain(SaveFolderMemory.displayName(folder)),
              icon: HoloIcons.download,
              autofocus: true,
              onTap: () => _save(context, flow),
            ),
          ],
        ),
        const SizedBox(height: HoloSpace.s2),
        VoiceTrayFooter(
          children: [
            share,
            HoloButton(
              label: AppText.pickAnotherFolder,
              kind: HoloButtonKind.tonal,
              onTap: () => _save(context, flow, pickAnother: true),
            ),
          ],
        ),
      ],
    );
  }
}

/// The share sheet. Dismissed → stay on File ready; shared → close.
Future<void> _share(BuildContext context, _ExportFlow flow) async {
  final path = flow.path;
  if (path == null) return;
  final tray = MorphingTray.of(context);
  final result = await openShareSheet(context, (origin) => Share.shareXFiles([XFile(path)], sharePositionOrigin: origin));
  if (result == null || result.status == ShareResultStatus.dismissed) return;
  tray.close();
}

/// The last folder used, else (or with [pickAnother]) a folder picker; then
/// a copy (BackupService.saveBackupTo, the full backup's Save to phone,
/// sharing its remembered folder: [SaveFolderMemory]). Android 10 and older
/// ask for Storage first.
Future<void> _save(BuildContext context, _ExportFlow flow, {bool pickAnother = false}) async {
  final path = flow.path;
  if (path == null) return;
  final tray = MorphingTray.of(context);
  final access = await StorageAccess.ensure();
  if (access != StorageAccessResult.granted) {
    final blocked = access == StorageAccessResult.permanentlyDenied;
    flow.toasts.show(
      storageDeniedTitle,
      kind: ToastKind.error,
      sub: blocked ? storageBlockedSub : 'Allow it when Android asks, or use Share instead.',
      action: blocked ? ToastAction('Open settings', () => openAppSettings()) : null,
    );
    return;
  }
  final memory = SaveFolderMemory(await SharedPreferences.getInstance());
  try {
    final saved = await memory.save(
      save: (dir) => BackupService().saveBackupTo(path, dir),
      pickFolder: FilePicker.platform.getDirectoryPath,
      pickAnother: pickAnother,
      onRememberedFailed: (folder, reason) =>
          flow.toasts.show(AppText.saveFolderFailed(folder), kind: ToastKind.error, sub: reason),
    );
    if (saved == null) return;
    tray.close();
    flow.toasts.show('Saved ${p.basename(saved.path)}', kind: ToastKind.success,
        sub: AppText.savedInFolder(SaveFolderMemory.displayName(saved.folder)));
  } on BackupSaveException catch (e) {
    flow.toasts.show('Couldn’t save the file', kind: ToastKind.error, sub: e.message);
  } finally {
    flow.setSaveFolder(memory.folder);
  }
}

class _ExportPickBody extends StatelessWidget {
  const _ExportPickBody({required this.flow});
  final _ExportFlow flow;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: flow,
        builder: (context, _) {
          final chosen = flow.chosen;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetSub('Pick who goes in the file.'),
              VoiceChecklist(
                items: [
                  for (final p in flow.people)
                    VoiceCheckItem(id: p.id, name: p.name, colorIndex: p.profile.colorIndex, help: voicePersonUse(p)),
                ],
                picked: flow.picked,
                onToggle: flow.toggle,
              ),
              VoicePickSummaryLine(
                voicePickSummary(
                  people: chosen.length,
                  totalMs: chosen.fold(0, (n, p) => n + p.totalMs),
                  bytes: flow.estimate,
                ),
              ),
              const SizedBox(height: HoloSpace.s3),
              const LegalText(
                'The file holds their names and voice clips. A voice can identify someone, so only share it with '
                'people you trust. A full backup in Storage & backup always has everyone.',
              ),
            ],
          );
        },
      );
}

class _ExportReadyBody extends StatelessWidget {
  const _ExportReadyBody({required this.flow});
  final _ExportFlow flow;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final names = flow.chosen.map((p) => p.name).join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // `.vp-file-card`: 44 dp accent-soft tile with the file icon, the
        // name (16/500) and "Sarah, Mike · 218 KB".
        Container(
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
          decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: h.accentSoft, borderRadius: BorderRadius.circular(HoloRadius.sm)),
                alignment: Alignment.center,
                child: HoloIcon(HoloIcons.file, size: 22, color: h.accentInk),
              ),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.basename(flow.path ?? ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: h.textStyles.body.copyWith(fontWeight: FontWeight.w500, color: h.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$names · ${voiceSizeLabel(flow.bytes ?? 0)}',
                      style: HoloType.tabular(h.textStyles.secondary.copyWith(color: h.textSubtle)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: HoloSpace.s3),
        const LegalText('Open it on another phone with Settings › Voice profiles › Import.'),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Import

class _ImportFlow extends ChangeNotifier {
  _ImportFlow({required this.archive, required this.toasts, required this.saved});

  final VoiceArchive archive;
  final GlassToasts toasts;

  /// The people on this phone when the file was read.
  List<VoicePerson> saved;

  late VoiceArchiveContents contents;
  late String fileName;

  /// The picker's cached copies, deleted when the tray closes.
  final List<String> copies = [];
  final Set<String> picked = {};
  final Map<String, VoiceNameClash> how = {};
  bool busy = false;

  void load(VoiceArchiveContents c, String name) {
    contents = c;
    fileName = name;
    picked
      ..clear()
      ..addAll(c.people.map((p) => p.archiveId));
    how.clear();
    notifyListeners();
  }

  List<VoiceArchivePerson> get chosen => [for (final p in contents.people) if (picked.contains(p.archiveId)) p];

  /// The person saved here under [name] (case and outer spaces ignored).
  VoicePerson? twinOf(String name) {
    final k = name.trim().toLowerCase();
    return saved.where((s) => s.name.trim().toLowerCase() == k).firstOrNull;
  }

  List<VoiceArchivePerson> get twins => [for (final p in chosen) if (twinOf(p.name) != null) p];

  /// "Sarah 2": the first free "name N" (Keep both).
  String freeName(String name) {
    final taken = {for (final s in saved) s.name.trim().toLowerCase()};
    final base = name.trim();
    for (var n = 2;; n++) {
      if (!taken.contains('$base $n'.toLowerCase())) return '$base $n';
    }
  }

  VoiceNameClash clashFor(String archiveId) => how[archiveId] ?? VoiceNameClash.keepBoth;

  void toggle(String? id) {
    togglePick(picked, [for (final p in contents.people) p.archiveId], id);
    notifyListeners();
  }

  void setHow(String archiveId, VoiceNameClash v) {
    how[archiveId] = v;
    notifyListeners();
  }

  void setBusy(bool v) {
    busy = v;
    notifyListeners();
  }
}

/// Import: the phone's own file picker (.zip), then the import tray.
Future<void> startVoiceImport(BuildContext context, WidgetRef ref, {BuildContext? origin}) async {
  final repo = ref.read(voiceRepositoryProvider);
  final toasts = GlassToasts.of(context);
  final flow = _ImportFlow(archive: VoiceArchive(repo), toasts: toasts, saved: await repo.getPeople());
  try {
    if (!await _pickFile(flow)) return;
    if (!context.mounted) return;
    await MorphingTray.show<void>(context, origin: origin, step: _pickStep(flow));
  } finally {
    for (final c in flow.copies) {
      unawaited(DocumentPicker.discard(c));
    }
  }
}

/// Opens the picker and reads the file into [flow]. False when cancelled or
/// refused (the toast says why).
Future<bool> _pickFile(_ImportFlow flow) async {
  final file = await DocumentPicker.pickOne(mimeTypes: ['application/zip']);
  final path = file?.path;
  if (file == null || path == null) return false;
  flow.copies.add(path);
  try {
    flow.load(await flow.archive.read(path), file.name);
    return true;
  } on VoiceArchiveException catch (e) {
    _refuse(flow.toasts, e.kind);
  } catch (_) {
    _refuse(flow.toasts, VoiceFileKind.other);
  }
  return false;
}

void _refuse(GlassToasts toasts, VoiceFileKind kind) {
  if (kind == VoiceFileKind.fullBackup) {
    toasts.show('This is a full backup', kind: ToastKind.error, sub: 'Restore it in Settings › Storage & backup');
  } else {
    toasts.show('Not a voice profiles file', kind: ToastKind.error, sub: 'Pick a file made with Export in Voice profiles');
  }
}

TrayStep _pickStep(_ImportFlow flow) => TrayStep(
      title: 'Import voice profiles',
      builder: (_) => _ImportPickBody(flow: flow),
      footer: (_) => ListenableBuilder(
        listenable: flow,
        builder: (context, _) {
          final n = flow.picked.length;
          return VoiceTrayFooter(
            children: [
              HoloButton(
                label: 'Other file',
                kind: HoloButtonKind.tonal,
                onTap: flow.busy ? null : () => unawaited(_pickFile(flow)),
              ),
              HoloButton(
                label: voicePickButton('Import', n),
                onTap: n == 0 || flow.busy ? null : () => _next(MorphingTray.of(context), flow),
              ),
            ],
          );
        },
      ),
    );

void _next(MorphingTrayController tray, _ImportFlow flow) {
  if (flow.twins.isNotEmpty) {
    tray.go(_sameStep(flow));
  } else {
    unawaited(_consentThenCommit(tray, flow));
  }
}

TrayStep _sameStep(_ImportFlow flow) {
  final twins = flow.twins;
  return TrayStep(
    title: twins.length == 1
        ? '${flow.twinOf(twins.first.name)!.name} is already saved'
        : '${plural(twins.length, 'person', 'people')} are already saved',
    builder: (_) => _ImportSameBody(flow: flow, twins: twins),
    footer: (context) => ListenableBuilder(
      listenable: flow,
      builder: (context, _) => VoiceTrayFooter(
        children: [
          HoloButton(label: 'Back', kind: HoloButtonKind.tonal, onTap: () => MorphingTray.of(context).back()),
          HoloButton(
            label: 'Continue',
            onTap: flow.busy ? null : () => unawaited(_consentThenCommit(MorphingTray.of(context), flow)),
          ),
        ],
      ),
    ),
  );
}

Future<void> _consentThenCommit(MorphingTrayController tray, _ImportFlow flow) async {
  if (await VoiceConsent.seen()) {
    await _commit(tray, flow);
  } else {
    tray.go(voiceConsentStep(onAccept: () => unawaited(_commit(tray, flow))));
  }
}

Future<void> _commit(MorphingTrayController tray, _ImportFlow flow) async {
  if (flow.busy) return;
  flow.setBusy(true);
  final VoiceImportResult result;
  try {
    result = await flow.archive.importPeople(
      flow.contents,
      archiveIds: {...flow.picked},
      clashes: {for (final p in flow.twins) p.archiveId: flow.clashFor(p.archiveId)},
    );
  } catch (_) {
    flow.setBusy(false);
    flow.toasts.show('Couldn’t import the file', kind: ToastKind.error, sub: 'Nothing was changed');
    return;
  }
  tray.close();
  if (result.names.isEmpty) {
    flow.toasts.show('Nothing imported', kind: ToastKind.info, sub: 'Everyone in the file was skipped');
    return;
  }
  flow.toasts.show(
    'Imported ${plural(result.names.length, 'person', 'people')}',
    kind: ToastKind.success,
    sub: result.names.join(', '),
    undo: () => unawaited(result.undo()),
  );
}

class _ImportPickBody extends StatelessWidget {
  const _ImportPickBody({required this.flow});
  final _ImportFlow flow;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: flow,
        builder: (context, _) {
          final chosen = flow.chosen;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetSub(flow.fileName),
              VoiceChecklist(
                items: [
                  for (final p in flow.contents.people)
                    VoiceCheckItem(
                      id: p.archiveId,
                      name: p.name,
                      colorIndex: p.color,
                      help: '${voiceUse(p.clips.length, p.totalMs)}${flow.twinOf(p.name) != null ? ' · already saved' : ''}',
                    ),
                ],
                picked: flow.picked,
                onToggle: flow.toggle,
              ),
              VoicePickSummaryLine(
                voicePickSummary(people: chosen.length, totalMs: chosen.fold(0, (n, p) => n + p.totalMs)),
              ),
              const SizedBox(height: HoloSpace.s3),
              const LegalText('They’re added to the people you’ve saved. Nobody on this phone is removed.'),
            ],
          );
        },
      );
}

class _ImportSameBody extends StatelessWidget {
  const _ImportSameBody({required this.flow, required this.twins});
  final _ImportFlow flow;
  final List<VoiceArchivePerson> twins;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: flow,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetSub(twins.length == 1 ? 'The file has someone with the same name.' : 'Choose what happens to each.'),
            for (final p in twins) ...[
              if (twins.length > 1) GroupLabel(flow.twinOf(p.name)!.name),
              _clashChoices(context, p),
            ],
          ],
        ),
      );

  Widget _clashChoices(BuildContext context, VoiceArchivePerson p) {
    final old = flow.twinOf(p.name)!;
    final how = flow.clashFor(p.archiveId);
    Widget opt(VoiceNameClash v, String label, String help) => _RadioRow(
          label: label,
          help: help,
          selected: how == v,
          onTap: () => flow.setHow(p.archiveId, v),
        );
    return Semantics(
      container: true,
      label: old.name,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          opt(VoiceNameClash.keepBoth, 'Keep both', 'Adds this one as ${flow.freeName(p.name)}'),
          opt(
            VoiceNameClash.replace,
            'Replace',
            'Replaces ${old.name}’s ${plural(old.clips.length, 'clip')} with the ${p.clips.length} in the file',
          ),
          opt(VoiceNameClash.skip, 'Skip', 'Keeps ${old.name} as they are'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared pieces

class VoiceCheckItem {
  const VoiceCheckItem({required this.id, required this.name, required this.colorIndex, required this.help});
  final String id;
  final String name;
  final int colorIndex;
  final String help;
}

/// `.opt-list.vp-pick`: a Select all row (on / off / mixed, "2 of 4"), then
/// one row per person (tick, avatar, name, help).
class VoiceChecklist extends StatelessWidget {
  const VoiceChecklist({super.key, required this.items, required this.picked, required this.onToggle});

  final List<VoiceCheckItem> items;
  final Set<String> picked;

  /// Null = Select all.
  final ValueChanged<String?> onToggle;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final k = items.where((i) => picked.contains(i.id)).length;
    final state = selectAllState(items.length, k);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: h.line))),
          child: _CheckRow(
            icon: switch (state) {
              SelectAllState.all => HoloIcons.checkboxOn,
              SelectAllState.some => HoloIcons.minus,
              SelectAllState.none => HoloIcons.checkbox,
            },
            checked: state == SelectAllState.all,
            mixed: state == SelectAllState.some,
            label: 'Select all',
            bold: true,
            help: plural(items.length, 'person', 'people'),
            trail: '$k of ${items.length}',
            onTap: () => onToggle(null),
          ),
        ),
        for (final i in items)
          _CheckRow(
            icon: picked.contains(i.id) ? HoloIcons.checkboxOn : HoloIcons.checkbox,
            checked: picked.contains(i.id),
            avatar: SpeakerAvatar(name: i.name, color: h.speakerColorAt(i.colorIndex), size: 40),
            label: i.name,
            help: i.help,
            onTap: () => onToggle(i.id),
          ),
      ],
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.icon,
    required this.checked,
    required this.label,
    required this.help,
    required this.onTap,
    this.mixed = false,
    this.bold = false,
    this.avatar,
    this.trail,
  });

  final HoloIcons icon;
  final bool checked;
  final bool mixed;
  final String label;
  final bool bold;
  final String help;
  final Widget? avatar;
  final String? trail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    return MergeSemantics(
      child: Semantics(
        checked: mixed ? null : checked,
        mixed: mixed ? true : null,
        child: HoloPressable(
          onTap: onTap,
          semanticLabel: trail == null ? '$label, $help' : '$label, $trail',
          scale: HoloMotionFixes.rowPressScale,
          focusRadius: HoloRadius.control,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1, vertical: HoloSpace.s2),
            child: Row(
              children: [
                HoloIcon(icon, size: 24, color: h.accentInk, checkColor: h.background),
                const SizedBox(width: HoloSpace.s3),
                if (avatar != null) ...[avatar!, const SizedBox(width: HoloSpace.s3)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(fontWeight: bold ? FontWeight.w600 : FontWeight.w500),
                      ),
                      Text(help, style: HoloType.tabular(t.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3))),
                    ],
                  ),
                ),
                if (trail != null) ...[
                  const SizedBox(width: HoloSpace.s3),
                  Text(trail!, style: HoloType.tabular(t.secondary.copyWith(color: h.textSubtle))),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A radio row (Keep both / Replace / Skip): label, help, ✓ when picked.
class _RadioRow extends StatelessWidget {
  const _RadioRow({required this.label, required this.help, required this.selected, required this.onTap});
  final String label;
  final String help;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: HoloPressable(
          onTap: onTap,
          semanticLabel: '$label, $help',
          scale: HoloMotionFixes.rowPressScale,
          focusRadius: HoloRadius.control,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
            decoration: BoxDecoration(
              color: selected ? h.accentSoft : null,
              borderRadius: BorderRadius.circular(HoloRadius.control),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label, style: t.body.copyWith(fontWeight: FontWeight.w500)),
                      Text(help, style: t.caption.copyWith(fontWeight: FontWeight.w400, height: 1.3)),
                    ],
                  ),
                ),
                SizedBox(width: 28, child: selected ? HoloIcon(HoloIcons.check, size: 20, color: h.accentInk) : null),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A tray's two footer buttons (`.tray-actions`): halves, but the primary
/// (second) grows so its label stays on one line ("Export 2 people" with
/// its icon at 360 dp). At very large text they stack ([TrayActions]).
class VoiceTrayFooter extends StatelessWidget {
  const VoiceTrayFooter({super.key, required this.children});
  final List<HoloButton> children;

  @override
  Widget build(BuildContext context) {
    if (largeText(context) || children.length != 2) return TrayActions(top: 0, children: children);
    HoloButton expand(HoloButton b) => HoloButton(
          key: b.key,
          label: b.label,
          onTap: b.onTap,
          kind: b.kind,
          icon: b.icon,
          expand: true,
          semanticLabel: b.semanticLabel,
          autofocus: b.autofocus,
        );
    return LayoutBuilder(builder: (context, c) {
      final half = (c.maxWidth - HoloSpace.s2) / 2;
      return Row(
        children: [
          Expanded(child: expand(children[0])),
          const SizedBox(width: HoloSpace.s2),
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: half, maxWidth: math.max(half, c.maxWidth - HoloSpace.s2 - 104)),
            child: IntrinsicWidth(child: expand(children[1])),
          ),
        ],
      );
    });
  }
}

/// `.vp-io-sum`: the live line in a surface pill, 14/500, centred.
class VoicePickSummaryLine extends StatelessWidget {
  const VoicePickSummaryLine(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s3),
      child: Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
          decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: HoloType.tabular(h.textStyles.secondary.copyWith(fontWeight: FontWeight.w500, color: h.text)),
          ),
        ),
      ),
    );
  }
}
