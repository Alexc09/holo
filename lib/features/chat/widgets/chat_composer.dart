import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/api_provider.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/chat_question_estimate.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/creature.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/rich_select.dart';
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/screens/models_page.dart' show ModelKeyNote;
import '../../settings/widgets/add_key.dart';
import '../../settings/widgets/model_select.dart';
import '../../transcription/providers/phone_ai_view.dart' show CloudAiLock;
import '../../transcription/widgets/cloud_lock.dart' show CloudLockCard, cloudLockComposerAction;
import '../providers/chat_drafts_provider.dart';
import 'save_on_follow_ups.dart';

/// The chat composer: a strong-glass pill with the
/// model chip, a growing text field and the send (or Stop) button. Owns its
/// TextEditingController. Sits on `viewInsets.bottom`. With [draftKey], what
/// is typed but not sent is kept in [chatDraftsProvider] and comes back
/// when the composer is built again (leaving the page, another tab).
class ChatComposer extends ConsumerStatefulWidget {
  const ChatComposer({
    super.key,
    required this.isSending,
    required this.enabled,
    required this.onSend,
    required this.onStop,
    required this.model,
    required this.onModelChanged,
    required this.transcriptChars,
    this.initialText,
    this.draftKey,
    this.focusNode,
    this.disabledHint = 'Chat opens when the transcript is ready',
    this.hint = 'Ask about this recording',
    this.estimateWhat = 'per question on this recording',
    this.canSend = true,
    this.cloudLock,
  });

  final bool isSending;
  final bool enabled;
  final ValueChanged<String> onSend;
  final VoidCallback onStop;
  final AIModel? model;
  final ValueChanged<AIModel> onModelChanged;
  final int transcriptChars;
  final String? initialText;

  /// Where the unsent text is kept ([ChatDrafts.recordingKey],
  /// [ChatDrafts.libraryKey]); null keeps nothing. [initialText] wins over
  /// a kept draft.
  final String? draftKey;
  final FocusNode? focusNode;

  /// The field's hint while [enabled] is false.
  final String disabledHint;

  /// The field's hint while enabled.
  final String hint;

  /// What the model menu's estimate is for ("about $0.01 per question on
  /// this recording").
  final String estimateWhat;

  /// False keeps the field editable but turns Send off (Ask across
  /// recordings while its scope has no recordings).
  final bool canSend;

  /// AI runs on this phone only, so no chat or Ask (1.1.8;
  /// null otherwise, key or not): the field is off with the lock's title,
  /// and Switch to Both sits where the model chip and Send were. Unsent
  /// text stays kept ([draftKey]).
  final CloudAiLock? cloudLock;

  @override
  ConsumerState<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends ConsumerState<ChatComposer> {
  late final TextEditingController _controller = TextEditingController(text: _startText());
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    _saveDraft();
    _controller.addListener(_saveDraft);
  }

  String _startText() {
    final given = widget.initialText ?? '';
    if (given.isNotEmpty) return given;
    final key = widget.draftKey;
    return key == null ? '' : ref.read(chatDraftsProvider).read(key) ?? '';
  }

  /// Sending clears the box, which drops the draft.
  void _saveDraft() {
    final key = widget.draftKey;
    if (key != null) ref.read(chatDraftsProvider).write(key, _controller.text);
  }

  @override
  void didUpdateWidget(ChatComposer old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_onFocus);
      _focus.addListener(_onFocus);
    }
    if (widget.initialText != old.initialText && (widget.initialText ?? '').isNotEmpty && _controller.text.isEmpty) {
      _controller.text = widget.initialText!;
    }
  }

  @override
  void dispose() {
    _justSent?.cancel();
    _focus.removeListener(_onFocus);
    _ownFocus?.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focused != _focus.hasFocus) setState(() => _focused = _focus.hasFocus);
  }

  /// Sending keeps the field focused (the design shows the 2 dp focus ring
  /// after a send), so a follow-up can be typed straight away.
  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty || widget.isSending || !_enabled || !widget.canSend) return;
    _controller.clear();
    _justSent?.cancel();
    _justSent = Timer(_doubleTap, () {});
    widget.onSend(text);
  }

  /// Send turns into Stop under the finger, so the second tap of a double
  /// tap on Send would stop the question just sent: Stop waits this long.
  static const _doubleTap = Duration(milliseconds: 500);
  Timer? _justSent;

  void _stop() {
    if (_justSent?.isActive ?? false) return;
    widget.onStop();
  }

  bool get _enabled => widget.enabled && widget.cloudLock == null;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final reduce = context.reduceMotion;
    final lock = widget.cloudLock;
    // Stop stays while an answer from before the lock is still coming.
    final lockedAction = lock == null || widget.isSending ? null : cloudLockComposerAction(context);
    final model = widget.model;
    // Padding 12 8 8 16, textarea (8 dp top, 16/1.5),
    // 4 dp gap, then `.c-row` pulled 12 dp left so the chip's label lines up
    // with the text; send button bottom-right. 1 px glass ring at rest, 2 px
    // focus ring while focused.
    final surface = GlassSurface(
      strong: true,
      borderRadius: const BorderRadius.all(Radius.circular(28)),
      // Focused, the 2 dp focus ring replaces the 1 dp glass ring.
      ringColor: _focused ? holo.focus.withValues(alpha: 0) : null,
      padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s3, HoloSpace.s2, HoloSpace.s2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The text box is a full 44 dp tap target at rest.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin, maxHeight: 120),
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              enabled: _enabled,
              style: t.body,
              maxLines: null,
              minLines: 1,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.send,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                hintText: lock != null
                    ? CloudLockCard.titleFor(lock, ask: true)
                    : widget.enabled
                        ? widget.hint
                        : widget.disabledHint,
                hintStyle: t.body.copyWith(color: holo.textSubtle),
                filled: false,
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                contentPadding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s2, HoloSpace.s2, 0),
              ),
              // Replaces the default "unfocus on Send" so focus stays put.
              onEditingComplete: _send,
            ),
          ),
          const SizedBox(height: HoloSpace.s1),
          // A pick with no key keeps the box and the menu: the line says so,
          // with Add key, as under Settings' pickers.
          if (lockedAction == null && model != null)
            Padding(
              padding: const EdgeInsets.only(left: HoloSpace.s3),
              child: ModelKeyNote(provider: model.apiProvider, model: model),
            ),
          if (lockedAction != null)
            Row(children: [const Spacer(), lockedAction])
          else
          LayoutBuilder(
            builder: (context, c) => Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: c.maxWidth * 0.7),
                  child: ChatModelChip(
                    model: widget.model,
                    onChanged: widget.onModelChanged,
                    transcriptChars: widget.transcriptChars,
                    estimateWhat: widget.estimateWhat,
                  ),
                ),
                const Spacer(),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _controller,
                  builder: (context, v, _) => _SendButton(
                    sending: widget.isSending,
                    enabled: _enabled && widget.canSend && v.text.trim().isNotEmpty,
                    onSend: _send,
                    onStop: _stop,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        surface,
        Positioned(
          left: -2,
          top: -2,
          right: -2,
          bottom: -2,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _focused ? 1 : 0,
              duration: reduce ? Duration.zero : HoloMotion.xs,
              curve: HoloMotion.out,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: holo.focus, width: 2),
                  borderRadius: const BorderRadius.all(Radius.circular(30)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.sending, required this.enabled, required this.onSend, required this.onStop});
  final bool sending;
  final bool enabled;
  final VoidCallback onSend;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final active = sending || enabled;
    return HoloPressable(
      onTap: sending ? onStop : (enabled ? onSend : null),
      semanticLabel: sending ? 'Stop generating' : 'Send',
      focusRadius: 22,
      child: AnimatedContainer(
        duration: HoloMotion.s,
        curve: HoloMotion.out,
        width: HoloSpace.touchTargetMin,
        height: HoloSpace.touchTargetMin,
        decoration: BoxDecoration(
          gradient: active ? holo.accentGradient : null,
          color: active ? null : holo.raisedHigh,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: AnimatedSwitcher(
          duration: HoloMotion.press,
          switchInCurve: HoloMotion.out,
          switchOutCurve: FlippedCurve(HoloMotion.out),
          child: HoloIcon(
            sending ? HoloIcons.stopFill : HoloIcons.send,
            key: ValueKey(sending),
            size: 22,
            color: active ? holo.onGradient : holo.textSubtle,
          ),
        ),
      ),
    );
  }
}

/// Model chip (creature + name + ⌄). Tap → the rich model menu (C3's
/// `showRichSelectMenu`), growing from the chip, placed 8 dp above the whole
/// composer, full width; picking switches
/// at once, no sheet, no toast; the creature hops once.
class ChatModelChip extends ConsumerStatefulWidget {
  const ChatModelChip({
    super.key,
    required this.model,
    required this.onChanged,
    required this.transcriptChars,
    this.estimateWhat = 'per question on this recording',
  });
  final AIModel? model;
  final ValueChanged<AIModel> onChanged;
  final int transcriptChars;
  final String estimateWhat;

  @override
  ConsumerState<ChatModelChip> createState() => _ChatModelChipState();
}

class _ChatModelChipState extends ConsumerState<ChatModelChip> {
  bool _hop = false;
  bool _open = false;

  String? _estimate(AIModel m) {
    final cost = chatQuestionCostUsd(m.id, widget.transcriptChars);
    if (cost <= 0) return null;
    return aboutCostSentence(cost, widget.estimateWhat);
  }

  Future<void> _openMenu(List<AIModel> models, AIModel? current, Set<ApiProvider> keyless) async {
    if (_open) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _open = true;
    // Placed against the whole composer, 8 dp above it, so it never covers
    // the glass bar.
    final bar = context.findAncestorStateOfType<_ChatComposerState>()?.context.findRenderObject();
    final picked = await showRichSelectMenu<AIModel>(
      context,
      anchor: box.localToGlobal(Offset.zero) & box.size,
      bar: bar is RenderBox && bar.hasSize ? bar.localToGlobal(Offset.zero) & bar.size : null,
      items: modelSelectItems(models, estimate: _estimate, needsKey: (m) => modelNeedsKey(m, keyless)),
      value: current,
      title: 'Chat model',
      semanticLabel: 'Chat model',
      // A model without a key is greyed; its Add key opens the key tray.
      onAddKey: (m) => openAddKey(context, m, origin: context),
      // Claude only: cache the transcript for follow-up questions.
      footer: current != null && ApiPricing.supportsPromptCache(current.id)
          ? SaveOnFollowUpsFooter(modelId: current.id)
          : null,
    );
    _open = false;
    if (!mounted || picked == null || picked == current) return;
    setState(() => _hop = true);
    widget.onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final models = ref.watch(allModelsProvider);
    final keyless = keylessProviders(ref);
    final model = matchModel(models, widget.model);
    final label = model?.displayName ?? 'Choose a model';
    return HoloPressable(
      onTap: () => _openMenu(models, model, keyless),
      semanticLabel: 'Chat model: $label. Tap to change',
      focusRadius: HoloRadius.pill,
      // `.model-chip`: a 36 dp pill on `bg` inside a 44 dp target, 12 dp
      // side padding, 4 dp gaps, 12/600 secondary text, 16 dp chevron.
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
          decoration: BoxDecoration(
            color: holo.background,
            borderRadius: BorderRadius.circular(HoloRadius.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (model != null)
                Creature.model(model, size: 18, motion: _hop ? CreatureMotion.hop : CreatureMotion.still)
              else
                HoloIcon(HoloIcons.cpu, size: 16, color: holo.textMuted),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: t.caption.copyWith(fontWeight: FontWeight.w600, color: holo.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              HoloIcon(HoloIcons.chevDown, size: 16, color: holo.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
