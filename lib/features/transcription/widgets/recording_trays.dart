import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../home/providers/recordings_provider.dart';
import '../providers/recording_page_providers.dart';
import 'transcript_states.dart';

/// Rename the recording (⋮ › Rename, or the title in edit mode).
Future<String?> showRenameTray(BuildContext context, {required String current, BuildContext? origin}) {
  return MorphingTray.show<String>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Rename recording',
      builder: (ctx) => _TextStep(
        initial: current,
        hint: 'Title',
        action: 'Rename',
        onDone: (v) => MorphingTray.of(ctx).close(v),
      ),
    ),
  );
}

/// Rename a speaker (legend chip, edit-mode name tap, ⋮ › Rename speakers).
/// [onSaveVoice]: a "Save voice to a profile" row under the name; a tap
/// closes the tray (null) and runs it. [matchedName]: the person this
/// speaker was named from, for "Add more of Sarah’s voice". [current] is the
/// stored label, which is the speaker's id while unnamed, so it stands in
/// for both ([TranscriptContext.nameFor]).
Future<String?> showSpeakerRenameTray(
  BuildContext context, {
  required String current,
  BuildContext? origin,
  VoidCallback? onSaveVoice,
  String? matchedName,
}) {
  return MorphingTray.show<String>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Rename speaker',
      builder: (ctx) => _speakerNameStep(
        speakerId: current,
        label: current,
        onDone: (v) => MorphingTray.of(ctx).close(v),
        extra: onSaveVoice == null ? null : _SaveVoiceRow(matchedName: matchedName, onTap: onSaveVoice),
      ),
    ),
  );
}

/// The Rename speaker field. An unnamed speaker's reads "Speaker B", as the
/// chips and toasts do, never the bare "B" (QA 1b-B2). Rename on that
/// unchanged text gives back [label], so the caller renames nothing.
Widget _speakerNameStep({
  required String speakerId,
  required String label,
  required ValueChanged<String> onDone,
  Widget? extra,
}) {
  final shown = TranscriptContext.nameFor(speakerId, label);
  return _TextStep(
    initial: shown,
    hint: 'Name',
    help: 'Used everywhere in this recording.',
    action: 'Rename',
    onDone: (v) => onDone(v == shown ? label : v),
    extra: extra,
  );
}

/// "Save voice to a profile" in the Rename speaker tray (D1): closes the
/// tray, then [onTap] starts the add-a-clip flow from this speaker.
class _SaveVoiceRow extends StatelessWidget {
  const _SaveVoiceRow({required this.onTap, this.matchedName});
  final VoidCallback onTap;
  final String? matchedName;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final help = matchedName == null ? 'Pick part of their lines, so holo can name them next time' : 'Add more of $matchedName’s voice';
    return Padding(
      padding: const EdgeInsets.only(top: HoloSpace.s3),
      child: HoloPressable(
        onTap: () {
          MorphingTray.of(context).close();
          onTap();
        },
        semanticLabel: 'Save voice to a profile, $help',
        focusRadius: HoloRadius.control,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
          child: Row(
            children: [
              HoloIcon(HoloIcons.voiceMark, size: 22, color: holo.accentInk),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Save voice to a profile', style: t.body.copyWith(fontWeight: FontWeight.w500)),
                    Text(help, style: t.caption.copyWith(color: holo.textSubtle)),
                  ],
                ),
              ),
              const SizedBox(width: HoloSpace.s2),
              HoloIcon(HoloIcons.chevRight, size: 20, color: holo.textSubtle),
            ],
          ),
        ),
      ),
    );
  }
}

/// ⋮ › Rename speakers: pick a speaker first, then the rename step.
/// [matchedNames]: speaker id → the voice profile it was named from ("Matched
/// from Sarah’s voice profile"); [onSaveVoice]: the rename step's "Save voice
/// to a profile" row, which closes the tray (null) and runs it.
Future<({String speakerId, String name})?> showPickSpeakerTray(
  BuildContext context, {
  required Map<String, String> speakers,
  required Color Function(String speakerId) colorFor,
  Set<String> unlinked = const {},
  TrayStep? matchStep,
  ValueListenable<String?>? previewing,
  ValueChanged<String>? onPreview,
  Map<String, String> matchedNames = const {},
  ValueChanged<String>? onSaveVoice,
  BuildContext? origin,
}) {
  return MorphingTray.show<({String speakerId, String name})>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Rename speakers',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in speakers.entries)
            _VoiceListen(
              speakerId: e.key,
              previewing: previewing,
              builder: (playing) => _TrayRow(
                leading: SpeakerAvatar(name: e.value, color: colorFor(e.key), size: 32, unlinked: unlinked.contains(e.key)),
                label: TranscriptContext.nameFor(e.key, e.value),
                help: matchedNames[e.key] == null ? null : 'Matched from ${matchedNames[e.key]}’s voice profile',
                highlight: playing,
                trailing: playing ? const VoicePlayingDot() : null,
                // D24: hold a name to hear that voice; a tap while it plays stops it.
                onLongPress: onPreview == null ? null : () => onPreview(e.key),
                semanticHint: onPreview == null ? null : 'Long-press to hear this voice',
                onTap: playing && onPreview != null ? () => onPreview(e.key) : () => MorphingTray.of(ctx).go(TrayStep(
                  title: 'Rename speaker',
                  builder: (c2) => _speakerNameStep(
                    speakerId: e.key,
                    label: e.value,
                    onDone: (v) => MorphingTray.of(c2).close((speakerId: e.key, name: v)),
                    extra: onSaveVoice == null
                        ? null
                        : _SaveVoiceRow(matchedName: matchedNames[e.key], onTap: () => onSaveVoice(e.key)),
                  ),
                )),
              ),
            ),
          // Long recordings: the joins between parts the linker was unsure of.
          if (matchStep != null)
            _TrayRow(
              leading: HoloIcon(HoloIcons.users, size: 22, color: ctx.holo.accentInk),
              label: 'Match speakers',
              accent: true,
              onTap: () => MorphingTray.of(ctx).go(matchStep),
            ),
        ],
      ),
    ),
  );
}

/// Move to folder: existing folders with a ✓, plus New folder.
Future<String?> showMoveToFolderTray(
  BuildContext context, {
  required WidgetRef ref,
  required String current,
  BuildContext? origin,
}) async {
  final folders = <String>{'Default', ...(await ref.read(foldersProvider.future))}.toList();
  if (!context.mounted) return null;
  return MorphingTray.show<String>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Move to folder',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final f in folders)
            _TrayRow(
              leading: HoloIcon(HoloIcons.folder, size: 22, color: ctx.holo.textMuted),
              label: f,
              selected: f == current,
              onTap: () => MorphingTray.of(ctx).close(f),
            ),
          _TrayRow(
            leading: HoloIcon(HoloIcons.folderPlus, size: 22, color: ctx.holo.accentInk),
            label: 'New folder',
            accent: true,
            onTap: () => MorphingTray.of(ctx).go(TrayStep(
              title: 'New folder',
              builder: (c2) => _TextStep(
                initial: '',
                hint: 'Folder name',
                action: 'Create and move',
                onDone: (v) => MorphingTray.of(c2).close(v),
              ),
            )),
          ),
        ],
      ),
    ),
  );
}

/// "Details and cost" from anywhere that only has a recording id (Home row
/// overlay, ⋮ on other screens). Reads the per-operation totals, then opens
/// [showCostTray]. Close the overlay first; `origin` is the row's context.
Future<void> showRecordingDetailsTray(
  BuildContext context,
  WidgetRef ref, {
  required String recordingId,
  BuildContext? origin,
}) async {
  final byOperation = await ref.read(recordingCostProvider(recordingId).future);
  final unknown = await ref.read(recordingUnknownCostProvider(recordingId).future);
  if (!context.mounted) return;
  return showCostTray(
    context,
    byOperation: byOperation,
    unknown: unknown,
    origin: origin != null && origin.mounted ? origin : null,
  );
}

/// "$0.39 spent" chip → cost by operation (D1 `getCostTotalsByOperation`).
/// All four rows always show (zero reads "$0.00").
Future<void> showCostTray(
  BuildContext context, {
  required Map<String, double> byOperation,
  Set<String> unknown = const {},
  BuildContext? origin,
}) {
  return MorphingTray.show<void>(
    context,
    origin: origin,
    step: TrayStep(
      title: 'Cost for this recording',
      builder: (ctx) => CostBreakdown(
        byOperation: byOperation,
        unknown: unknown,
        onSeeAll: () {
          MorphingTray.of(ctx).close();
          context.push(HoloRoutes.usage);
        },
      ),
    ),
  );
}

/// The cost tray's body: the four jobs (zero reads "$0.00"), the Total,
/// the footnote and "See all API usage". Public for the Help demo (D26).
class CostBreakdown extends StatelessWidget {
  const CostBreakdown({super.key, required this.byOperation, required this.onSeeAll, this.unknown = const {}});

  final Map<String, double> byOperation;
  final VoidCallback onSeeAll;

  /// Jobs that ran on a model without a price: "Cost unknown" / "+ unknown".
  final Set<String> unknown;

  static String _amount(double v, bool unknown) =>
      !unknown ? ApiPricing.formatCost(v) : v > 0 ? '${ApiPricing.formatCost(v)} + unknown' : ApiPricing.costUnknownLabel;

  static const _order = [
    ('transcription', 'Transcription'),
    ('summary', 'Summary'),
    ('chat', 'Chat'),
    ('tagging', 'Tagging'),
  ];

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final total = byOperation.values.fold(0.0, (a, b) => a + b);
    Widget row(String label, double v, {bool strong = false, bool unknown = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
          child: Row(
            children: [
              Expanded(child: Text(label, style: strong ? t.rowTitle : t.body)),
              Text(
                _amount(v, unknown),
                style: HoloType.tabular(strong ? t.rowTitle : t.body.copyWith(color: holo.textMuted)),
              ),
            ],
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (key, label) in _order) row(label, byOperation[key] ?? 0, unknown: unknown.contains(key)),
          Divider(color: holo.line, height: HoloSpace.s4),
          row('Total', total, strong: true, unknown: unknown.isNotEmpty),
          const SizedBox(height: HoloSpace.s2),
          Text('Charged by each provider to your own key.', style: t.caption),
          const SizedBox(height: HoloSpace.s3),
          Align(
            alignment: Alignment.centerLeft,
            // Shrinks a little at the largest text on a narrow phone
            // instead of overflowing.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: HoloTextButton(label: 'See all API usage', icon: HoloIcons.chart, onTap: onSeeAll),
            ),
          ),
        ],
      ),
    );
  }
}

/// Speaker avatar: initial on the speaker's tint.
class SpeakerAvatar extends StatelessWidget {
  const SpeakerAvatar({super.key, required this.name, required this.color, this.size = 36, this.unlinked = false});
  final String name;
  final Color color;
  final double size;

  /// A dotted ring: this speaker was heard in a later part and may be the
  /// same person as another (`links.unlinked`).
  final bool unlinked;

  /// Relabel cross-fade: when a merge or swap changes a row's
  /// speaker, its colour fades over 300 ms; plain swap under reduced motion.
  static const relabelFade = Duration(milliseconds: 300);

  /// Initials: drop "(…)" and titles (Dr, Prof, Mr, Ms,
  /// Mrs), then the first letters of the first two words ("Dr. Brooks" → "B",
  /// "Emma Lee" → "EL").
  static String initialOf(String name) {
    final words = name
        .replaceAll(RegExp(r'\(.*?\)'), '')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && !RegExp(r'^(dr|prof|mr|ms|mrs)\.?$', caseSensitive: false).hasMatch(w))
        .toList();
    String first(String w) => String.fromCharCodes(w.runes.take(1));
    if (words.isEmpty) return '?';
    return (first(words[0]) + (words.length > 1 ? first(words[1]) : '')).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return ExcludeSemantics(
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: context.reduceMotion ? Duration.zero : relabelFade,
        curve: HoloMotion.out,
        builder: (context, c, _) {
          final shown = c ?? color;
          return CustomPaint(
            foregroundPainter: unlinked ? _DottedRingPainter(color: holo.speakerInk(shown)) : null,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(color: holo.speakerTint(shown), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(
                initialOf(name),
                style: TextStyle(
                  fontFamily: HoloFonts.body,
                  fontSize: size * .39,
                  fontWeight: FontWeight.w700,
                  color: holo.speakerInk(shown),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The voice preview's playing state (D24): an 8 dp accent dot next to a
/// speaker's name that pulses while their voice plays; still under reduced
/// motion (the chip's tint carries the state there).
class VoicePlayingDot extends StatefulWidget {
  const VoicePlayingDot({super.key});

  @override
  State<VoicePlayingDot> createState() => _VoicePlayingDotState();
}

class _VoicePlayingDotState extends State<VoicePlayingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  late final Animation<double> _opacity = Tween(begin: .35, end: 1.0).animate(CurvedAnimation(parent: _pulse, curve: HoloMotion.out));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return ExcludeSemantics(
      child: FadeTransition(
        opacity: _opacity,
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: holo.accentInk, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// 1.5 px dashed circle just inside the avatar's edge.
class _DottedRingPainter extends CustomPainter {
  const _DottedRingPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final r = size.shortestSide / 2 - 1;
    final c = Offset(size.width / 2, size.height / 2);
    const dashes = 12;
    const gap = 0.45; // fraction of each slot left empty
    for (var i = 0; i < dashes; i++) {
      final start = i * 2 * math.pi / dashes;
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), start, (1 - gap) * 2 * math.pi / dashes, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DottedRingPainter old) => old.color != color;
}

/// Rebuilds [builder] with whether [speakerId]'s voice is playing (D24);
/// always false without [previewing].
class _VoiceListen extends StatelessWidget {
  const _VoiceListen({required this.speakerId, required this.previewing, required this.builder});
  final String speakerId;
  final ValueListenable<String?>? previewing;
  final Widget Function(bool playing) builder;

  @override
  Widget build(BuildContext context) {
    final p = previewing;
    if (p == null) return builder(false);
    return ValueListenableBuilder<String?>(valueListenable: p, builder: (context, id, _) => builder(id == speakerId));
  }
}

class _TrayRow extends StatelessWidget {
  const _TrayRow({
    required this.leading,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.accent = false,
    this.highlight = false,
    this.trailing,
    this.onLongPress,
    this.semanticHint,
    this.help,
  });
  final Widget leading;
  final String label;

  /// A quieter second line under [label].
  final String? help;
  final VoidCallback onTap;
  final bool selected;
  final bool accent;

  /// The selected tint without the ✓ (a speaker whose voice is playing).
  final bool highlight;
  final Widget? trailing;
  final VoidCallback? onLongPress;
  final String? semanticHint;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
      child: HoloPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        semanticLabel: help == null ? label : '$label, $help',
        semanticHint: semanticHint,
        selected: selected,
        focusRadius: HoloRadius.control,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
          decoration: BoxDecoration(
            color: selected || highlight ? holo.accentSoft : null,
            borderRadius: BorderRadius.circular(HoloRadius.control),
          ),
          child: Row(
            children: [
              leading,
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: holo.textStyles.rowTitle.copyWith(color: accent ? holo.accentInk : holo.text),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (help != null) Text(help!, style: holo.textStyles.caption.copyWith(color: holo.textSubtle)),
                  ],
                ),
              ),
              ?trailing,
              if (selected) HoloIcon(HoloIcons.check, size: 20, color: holo.accentInk),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tray step with one text field. Owns its controller.
class _TextStep extends StatefulWidget {
  const _TextStep({
    required this.initial,
    required this.hint,
    required this.action,
    required this.onDone,
    this.help,
    this.extra,
  });
  final String initial;
  final String hint;
  final String? help;

  /// Shown under the field, above the action (Save voice to a profile).
  final Widget? extra;
  final String action;
  final ValueChanged<String> onDone;

  @override
  State<_TextStep> createState() => _TextStepState();
}

class _TextStepState extends State<_TextStep> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _controller.text.trim();
    if (v.isEmpty) return;
    widget.onDone(v);
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            style: holo.textStyles.body,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: widget.hint),
            onSubmitted: (_) => _submit(),
          ),
          if (widget.help != null) ...[
            const SizedBox(height: HoloSpace.s2),
            Text(widget.help!, style: holo.textStyles.caption),
          ],
          ?widget.extra,
          const SizedBox(height: HoloSpace.s4),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (context, v, _) => HoloPrimaryButton(
              label: widget.action,
              expand: true,
              enabled: v.text.trim().isNotEmpty,
              onTap: _submit,
            ),
          ),
        ],
      ),
    );
  }
}

/// Recording page ⋮ → Delete. The design deletes
/// with an undo; under D8 there is no undo, so it asks first in C2's confirm
/// tray: "Keep it" (tonal) or "Delete" (danger). True = delete forever.
Future<bool> confirmDeleteRecording(BuildContext context, {required String title, BuildContext? origin}) {
  return showConfirmTray(
    context,
    origin: origin,
    title: 'Delete this recording?', // (Home says "Delete 1 recording?")
    message: deleteRecordingsMessage(1, recordingTitle: title),
    cancelLabel: 'Keep it',
    iconInCircle: true,
  );
}
