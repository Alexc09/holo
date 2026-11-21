import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/providers/recordings_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../services/tag_tray_actions.dart';
import 'transcript_states.dart';

/// The one tag tray (QA 2026-11-21 B2): the recording page's "Add tag" and
/// ⋮ › Add tags, Home's select mode › Tag and hold a row › Tags. Shows the
/// tags already on the recording(s) with × to remove them (from all of
/// them; a tag on only some says "1 of 2"), the tags to pick, and a field
/// for a new tag. Returns true when something changed; Cancel, ✕ and a
/// swipe down change nothing (and leave Home's selection alone, B4).
Future<bool> openTagTray(
  BuildContext context,
  WidgetRef ref, {
  required List<String> recordingIds,
  required String title,
  BuildContext? origin,
}) async {
  final settings = await ref.read(settingsProvider.future);
  final actions = TagTrayActions(
    ref.read(databaseProvider),
    saveAllowedTags: ref.read(settingsProvider.notifier).setConfiguredTags,
  );
  final start = await actions.start(recordingIds, allowedTags: settings.configuredTags);
  if (!context.mounted || (origin != null && !origin.mounted)) return false;
  final choice = await MorphingTray.show<TagTrayChoice>(
    context,
    origin: origin,
    step: TrayStep(id: 'tag', title: title, builder: (_) => TagTrayStep(start: start)),
  );
  if (choice == null || choice.isEmpty || !context.mounted) return false;
  final change = await actions.apply(recordingIds, choice, allowedTags: settings.configuredTags);
  if (change.isEmpty || !context.mounted) return false;
  final removedAny = change.removed.isNotEmpty;
  showHoloToast(
    context,
    tagChangeMessage(change),
    kind: removedAny ? ToastKind.delete : ToastKind.success,
    // Like a tag chip's ×, a removal can be undone (D8 keeps tag-remove Undo).
    undo: removedAny ? () => actions.undo(change) : null,
  );
  return true;
}

/// The tag tray's body. Owns its text controller (the `_dependents.isEmpty`
/// trap: never create it in the code that calls `show`).
class TagTrayStep extends StatefulWidget {
  const TagTrayStep({super.key, required this.start});
  final TagTrayStart start;

  @override
  State<TagTrayStep> createState() => _TagTrayStepState();
}

class _TagTrayStepState extends State<TagTrayStep> {
  final _controller = TextEditingController();
  final Set<String> _picked = {};
  final List<String> _typed = [];
  final Set<String> _remove = {};

  TagsOnRecordings get _on => widget.start.on;
  List<String> get _pickable => widget.start.pickable;

  TagTrayChoice get _choice => TagTrayChoice(picked: _picked.toList(), typed: _typed, remove: _remove);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _addNew() {
    final typed = _controller.text.trim();
    if (typed.isEmpty) return;
    final name = typed.toLowerCase();
    setState(() {
      if (_pickable.contains(name)) {
        _picked.add(name);
        _remove.remove(name);
      } else if (_on.isOnAll(name)) {
        _remove.remove(name); // already on every recording: just keep it
      } else if (!_typed.map((t) => t.toLowerCase()).contains(name)) {
        _typed.add(typed);
      }
      _controller.clear();
    });
  }

  void _togglePick(String tag) => setState(() {
        if (!_picked.remove(tag)) {
          _picked.add(tag);
          _remove.remove(tag);
        }
      });

  void _toggleRemove(String tag) => setState(() {
        if (!_remove.remove(tag)) {
          _remove.add(tag);
          _picked.remove(tag);
        }
      });

  String _primaryLabel(TagTrayChoice choice) {
    String tags(int n) => '$n tag${n == 1 ? '' : 's'}';
    final (adds, removes) = (choice.add.length, choice.remove.length);
    if (adds == 0 && removes == 0) return 'Choose tags';
    if (removes == 0) return 'Add ${tags(adds)}';
    if (adds == 0) return 'Remove ${tags(removes)}';
    return 'Save';
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final choice = _choice;
    final total = _on.recordingCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_on.isEmpty) ...[
            Text(total == 1 ? 'On this recording' : 'On these recordings', style: t.caption),
            const SizedBox(height: HoloSpace.s2),
            Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                for (final tag in _on.tags)
                  _OnChip(
                    label: tag,
                    someOf: _on.isOnAll(tag) ? null : '${_on.countOf(tag)} of $total',
                    removing: _remove.contains(tag),
                    onTap: () => _toggleRemove(tag),
                  ),
              ],
            ),
            const SizedBox(height: HoloSpace.s4),
          ],
          if (_pickable.isNotEmpty) ...[
            Text('Tap to pick', style: t.caption),
            const SizedBox(height: HoloSpace.s2),
            Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                for (final tag in _pickable)
                  _PickChip(
                    key: ValueKey('tag-pick-$tag'),
                    label: tag,
                    selected: _picked.contains(tag),
                    onTap: () => _togglePick(tag),
                  ),
              ],
            ),
            const SizedBox(height: HoloSpace.s4),
          ] else if (_on.isEmpty) ...[
            Text('No tags yet. Add some in Settings › Tags, or let holo suggest them after transcribing.',
                style: t.secondary),
            const SizedBox(height: HoloSpace.s4),
          ],
          Text(_pickable.isEmpty ? 'New tag' : 'Or a new tag', style: t.caption),
          const SizedBox(height: HoloSpace.s2),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  autofocus: _pickable.isEmpty,
                  style: t.body,
                  decoration: const InputDecoration(hintText: 'Tag name'),
                  // onEditingComplete (not onSubmitted) so Enter keeps the
                  // keyboard up for the next tag; onSubmitted would unfocus.
                  onEditingComplete: _addNew,
                ),
              ),
              const SizedBox(width: HoloSpace.s2),
              HoloPressable(
                onTap: _addNew,
                semanticLabel: 'Add this tag',
                focusRadius: 24,
                child: SizedBox(
                  width: HoloSpace.touchTarget,
                  height: HoloSpace.touchTarget,
                  child: Center(child: HoloIcon(HoloIcons.plus, size: 22, color: holo.accentInk)),
                ),
              ),
            ],
          ),
          if (_typed.isNotEmpty) ...[
            const SizedBox(height: HoloSpace.s3),
            Wrap(
              spacing: HoloSpace.s2,
              runSpacing: HoloSpace.s2,
              children: [
                for (final c in _typed) _PickChip(label: c, selected: true, onTap: () => setState(() => _typed.remove(c))),
              ],
            ),
          ],
          const SizedBox(height: HoloSpace.s4),
          Row(
            children: [
              Expanded(
                child: HoloTonalButton(label: 'Cancel', expand: true, onTap: () => MorphingTray.of(context).close()),
              ),
              const SizedBox(width: HoloSpace.s2),
              Expanded(
                child: HoloPrimaryButton(
                  label: _primaryLabel(choice),
                  expand: true,
                  enabled: !choice.isEmpty,
                  onTap: () {
                    FocusScope.of(context).unfocus();
                    MorphingTray.of(context).close(choice);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A tag already on the recording(s): × marks it for removal; tapped again
/// (+) it stays. [someOf] ("1 of 2") when only some of them carry it.
class _OnChip extends StatelessWidget {
  const _OnChip({required this.label, required this.someOf, required this.removing, required this.onTap});
  final String label;
  final String? someOf;
  final bool removing;
  final VoidCallback onTap;

  static const double maxWidth = 260;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final style = holo.textStyles.chip.copyWith(
      color: removing ? holo.textSubtle : holo.text,
      decoration: removing ? TextDecoration.lineThrough : null,
    );
    // Like the recording page's tag chip: a 32 dp pill in a 44 dp row, so
    // the button keeps its 44 dp target.
    return Stack(
      children: [
        Positioned.fill(
          top: 6,
          bottom: 6,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: removing ? holo.surface.withValues(alpha: .5) : holo.surface,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
          ),
        ),
        Container(
          constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, maxWidth: maxWidth),
          padding: const EdgeInsets.only(left: HoloSpace.s3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(label,
                    textDirection: contentDirection(label), style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (someOf != null) ...[
                const SizedBox(width: 6),
                Text(someOf!, style: holo.textStyles.caption.copyWith(color: holo.textMuted)),
              ],
              HoloPressable(
                onTap: onTap,
                semanticLabel: removing ? 'Keep tag $label' : 'Remove tag $label',
                focusRadius: HoloRadius.pill,
                child: SizedBox(
                  width: HoloSpace.touchTargetMin,
                  height: HoloSpace.touchTargetMin,
                  child: Center(
                    child: HoloIcon(removing ? HoloIcons.plus : HoloIcons.close, size: 16, color: holo.textSubtle),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PickChip extends StatelessWidget {
  const _PickChip({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: label,
      selected: selected,
      focusRadius: HoloRadius.pill,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? holo.pill : holo.surface,
          borderRadius: BorderRadius.circular(HoloRadius.pill),
        ),
        // A Row centres the label in the 36 dp pill (a bare Text paints at its top).
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                style: holo.textStyles.chip.copyWith(color: selected ? holo.onPill : holo.text, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
