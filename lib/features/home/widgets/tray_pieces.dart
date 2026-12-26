// The pieces every small tray is made of: its buttons, its text field, its
// body, and the one rename step.
import 'package:flutter/material.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/morphing_tray.dart';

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
    this.capitalization = TextCapitalization.none,
  });
  final String label;
  final String initial;
  final String? hint;
  final String? error;
  final bool selectAll;
  final TextCapitalization capitalization;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmit;

  @override
  State<TrayTextField> createState() => _TrayTextFieldState();
}

class _TrayTextFieldState extends State<TrayTextField> {
  /// Room for a whole error with a long name in it at the largest text;
  /// Flutter cuts it after one line otherwise.
  static const _errorMaxLines = 12;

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
        // The field carries the caption as its name, so it is read once.
        ExcludeSemantics(child: Text(widget.label, style: type.caption.copyWith(color: h.textMuted))),
        const SizedBox(height: 6),
        Semantics(
          label: widget.label,
          child: TextField(
            controller: _c,
            autofocus: true,
            textInputAction: TextInputAction.done,
            textCapitalization: widget.capitalization,
            style: type.body,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmit,
            decoration: InputDecoration(
              hintText: widget.hint,
              errorText: widget.error,
              errorMaxLines: _errorMaxLines,
            ),
          ),
        ),
      ],
    );
  }
}

/// A tray step's body: [child], then its [actions] side by side.
Widget trayBody(BuildContext context, {required Widget child, required List<Widget> actions}) {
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

/// The one rename step (a recording, a folder, a speaker, a saved voice):
/// [label] over the field, then Cancel · Save. Closes the tray with the
/// trimmed text, or calls [onDone] with it.
class TrayRenameStep extends StatefulWidget {
  const TrayRenameStep({
    super.key,
    required this.label,
    required this.initial,
    required this.emptyError,
    this.validate,
    this.help,
    this.extra,
    this.onDone,
  });
  final String label;
  final String initial;

  /// Shown under the field when Save is tapped on an empty one.
  final String emptyError;
  final String? Function(String value)? validate;

  /// A quiet line under the field.
  final String? help;

  /// Shown above the buttons; gets the field's current text.
  final Widget Function(ValueGetter<String> typed)? extra;
  final ValueChanged<String>? onDone;

  @override
  State<TrayRenameStep> createState() => _TrayRenameStepState();
}

class _TrayRenameStepState extends State<TrayRenameStep> {
  late String _draft = widget.initial;
  String? _error;

  void _save() {
    final v = _draft.trim();
    final error = v.isEmpty ? widget.emptyError : widget.validate?.call(v);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final onDone = widget.onDone;
    onDone == null ? MorphingTray.of(context).close(v) : onDone(v);
  }

  @override
  Widget build(BuildContext context) {
    final help = widget.help;
    return trayBody(
      context,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TrayTextField(
            label: widget.label,
            initial: widget.initial,
            selectAll: true,
            capitalization: TextCapitalization.sentences,
            error: _error,
            onChanged: (v) => setState(() {
              _draft = v;
              _error = null;
            }),
            onSubmit: (_) => _save(),
          ),
          if (help != null) ...[
            const SizedBox(height: HoloSpace.s2),
            Text(help, style: context.holo.textStyles.caption),
          ],
          ?widget.extra?.call(() => _draft),
        ],
      ),
      actions: [
        TrayButton.tonal(label: 'Cancel', onTap: () => MorphingTray.of(context).close()),
        TrayButton.primary(label: 'Save', onTap: _save),
      ],
    );
  }
}
