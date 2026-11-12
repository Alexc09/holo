import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import 'recorder_format.dart';

/// The editable title: centred display type, no box,
/// a focus underline. Owns its controller (text fields in
/// sheets/trays live in their own StatefulWidget). Key it by recording so a
/// new recording starts from its own title.
class RecorderTitleField extends StatefulWidget {
  const RecorderTitleField({super.key, required this.initialTitle, required this.onChanged});

  final String initialTitle;

  /// Trimmed; [recorderUntitled] when the field is cleared.
  final ValueChanged<String> onChanged;

  @override
  State<RecorderTitleField> createState() => _RecorderTitleFieldState();
}

class _RecorderTitleFieldState extends State<RecorderTitleField> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialTitle);
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      // A long title stays scrolled to where the caret was (its end) after
      // typing; out of focus it should read from its start (Q3 #20).
      if (!_focus.hasFocus && _scroll.hasClients) _scroll.jumpTo(0);
      setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  late TextDirection _dir = contentDirection(widget.initialTitle);

  void _changed(String text) {
    final dir = contentDirection(text);
    if (dir != _dir) setState(() => _dir = dir);
    final t = text.trim();
    widget.onChanged(t.isEmpty ? recorderUntitled : t);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final style = h.textStyles.barTitle;
    // A text field can't end in "…": out of focus a plain Text shows the
    // title with an ellipsis over the field's (hidden) text (QA, font scale
    // 2.0: "Recording Nov 13, 1:39 A" was hard-clipped).
    final showEllipsis = !_focus.hasFocus && _controller.text.isNotEmpty;
    const padding = EdgeInsets.symmetric(horizontal: HoloSpace.s2, vertical: HoloSpace.s1);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _focus.hasFocus ? h.focus : h.focus.withValues(alpha: 0))),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Semantics(
              label: 'Recording title',
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                scrollController: _scroll,
                onChanged: _changed,
                onTapOutside: (_) => _focus.unfocus(),
                textAlign: TextAlign.center,
                // An Arabic or Hebrew title reads right-to-left (Q3 #11).
                textDirection: _dir,
                textInputAction: TextInputAction.done,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 1,
                inputFormatters: [LengthLimitingTextInputFormatter(120)],
                style: showEllipsis ? style.copyWith(color: Colors.transparent) : style,
                cursorColor: h.accentText,
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: recorderUntitled,
                  hintStyle: style.copyWith(color: h.textSubtle),
                  contentPadding: padding,
                  semanticCounterText: '',
                ),
              ),
            ),
            if (showEllipsis)
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: padding,
                      child: Text(
                        _controller.text,
                        textAlign: TextAlign.center,
                        textDirection: _dir,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
