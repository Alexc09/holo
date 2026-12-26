// The add-a-clip tray's step bodies and their pieces (split out of
// add_clip_flow.dart in R9; a part, so the steps and bodies share their
// private widgets).

part of 'add_clip_flow.dart';

// ───────────────────────────────────────────────────────────────── bodies

class _SourceBody extends ConsumerWidget {
  const _SourceBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = flow;
    final busy = ref.watch(headlessRecordingProvider.select((s) => s.isActive));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Sub('Where is their voice?'),
        _OptList(children: [
          if (f.recordings.isNotEmpty)
            _Opt(
              icon: HoloIcons.waveform,
              label: 'From a recording',
              help: 'Pick what they said in a transcript',
              chevron: true,
              onTap: () {
                f.source = AddClipSource.recording;
                f.tray = MorphingTray.of(context)..go(_pickRecordingStep(f));
              },
            ),
          _Opt(
            icon: HoloIcons.mic,
            label: 'Record now',
            help: busy ? 'Stop the recording you’re making first' : 'They talk for 10–20 s, right here',
            chevron: true,
            onTap: busy ? null : () => f.startLive(MorphingTray.of(context)),
          ),
          _Opt(
            icon: HoloIcons.fileUp,
            label: 'Import a file',
            help: 'An audio file on this phone',
            chevron: true,
            onTap: () => unawaited(f.importFile(MorphingTray.of(context))),
          ),
        ]),
      ],
    );
  }
}

class _PickRecordingBody extends StatelessWidget {
  const _PickRecordingBody({required this.flow});
  final AddClipController flow;

  static String _day(DateTime d) {
    final now = DateTime.now();
    return (d.year == now.year ? DateFormat.MMMd() : DateFormat.yMMMd()).format(d);
  }

  @override
  Widget build(BuildContext context) {
    final f = flow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Sub('Only recordings with a transcript.'),
        _OptList(children: [
          for (final r in f.recordings)
            _Opt(
              icon: HoloIcons.waveform,
              label: r.recording.title.trim().isEmpty ? 'Untitled' : r.recording.title,
              help: '${_day(r.recording.createdAt)} · ${_plural(r.speakerCount, 'speaker')}',
              chevron: true,
              onTap: () async {
                final tray = MorphingTray.of(context);
                await f.pickRecording(r);
                f.tray = tray..go(_speakerStep(f));
              },
            ),
        ]),
      ],
    );
  }
}

class _SpeakerBody extends StatelessWidget {
  const _SpeakerBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final speakers = f.speakersOf(context.holo);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Sub(f.rec?.recording.title ?? ''),
        _OptList(children: [
          for (final s in speakers)
            _Opt(
              leading: SpeakerAvatar(name: s.name, color: s.color, size: 36),
              label: s.name,
              help: s.passages.isEmpty
                  ? 'Doesn’t speak in this transcript'
                  : '${_plural(s.passages.length, 'passage')} · ${_len(s.totalMs)}',
              chevron: true,
              onTap: s.passages.isEmpty
                  ? null
                  : () {
                      f.pickSpeaker(s.id);
                      f.tray = MorphingTray.of(context)..go(_passagesStep(f));
                    },
            ),
        ]),
      ],
    );
  }
}

class _PassagesBody extends StatelessWidget {
  const _PassagesBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Sub('Pick one or more. You’ll keep the best part next.'),
          _OptList(children: [
            for (final s in f.passagesOf(f.speakerId ?? ''))
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _Opt(
                      checkbox: true,
                      on: f.picked.contains(s.id),
                      alignTop: true,
                      label: '“${s.segmentText.trim()}”',
                      labelStyle: h.textStyles.secondary.copyWith(color: h.text),
                      labelLines: 2,
                      help: '${_len(s.startMs)} · ${voiceSec(s.endMs - s.startMs)}',
                      onTap: () {
                        HoloHaptics.selection();
                        f.togglePassage(s.id);
                      },
                    ),
                  ),
                  ValueListenableBuilder<int?>(
                    valueListenable: f.playingPassage,
                    builder: (context, playingId, _) => _PassagePlay(
                      playing: playingId == s.id,
                      onTap: () => unawaited(f.togglePassagePlay(s)),
                    ),
                  ),
                ],
              ),
          ]),
        ],
      ),
    );
  }
}

/// A passage's ▶ / ■ (the Match speakers line's look): hear it before ticking it.
class _PassagePlay extends StatelessWidget {
  const _PassagePlay({required this.playing, required this.onTap});
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return HoloPressable(
      onTap: onTap,
      semanticLabel: playing ? AppText.passageStop : AppText.passagePlay,
      focusRadius: HoloRadius.pill,
      child: SizedBox(
        width: HoloSpace.touchTargetMin,
        height: 52,
        child: Center(
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: h.accentSoft, shape: BoxShape.circle),
            child: Center(
              child: HoloIcon(playing ? HoloIcons.stopFill : HoloIcons.play, size: 16, color: h.accentText),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveBody extends StatelessWidget {
  const _LiveBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context) {
    final take = flow.take;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Sub('Ask them to talk naturally for 10–20 s.'),
        if (take != null) VoiceLiveTake(recorder: take) else const SizedBox(height: 200),
      ],
    );
  }
}

class _TrimBody extends StatelessWidget {
  const _TrimBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final ready = f.peaks != null && f.prepError == null;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sub(f.preparing
                ? '${f.trimSourceName}. Getting the audio ready…'
                : '${f.trimSourceName} · ${trimSourceLength(f.window.sourceMs)}. Drag the handles to keep the clearest part.'),
            if (f.prepError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: HoloSpace.s4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    f.prepError!,
                    textAlign: TextAlign.center,
                    style: h.textStyles.secondary.copyWith(color: h.danger, fontWeight: FontWeight.w500),
                  ),
                ),
              )
            else ...[
              VoiceTrimmer(
                window: f.window,
                peaks: ready ? f.peaks : null,
                onChanged: f.setWindow,
                playheadMs: f.playhead,
              ),
              const SizedBox(height: HoloSpace.s3),
              Center(
                child: ValueListenableBuilder<bool>(
                  valueListenable: f.playing,
                  builder: (context, playing, _) => HoloTonalButton(
                    label: playing ? 'Stop' : 'Play selection',
                    icon: playing ? HoloIcons.stopFill : HoloIcons.play,
                    onTap: ready ? () => unawaited(f.togglePlay()) : null,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _SaveToBody extends StatelessWidget {
  const _SaveToBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    final len = f.window.lengthMs;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final field = _NameField(flow: f, autofocus: f.newOnly);
        if (f.newOnly) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_Sub('This ${voiceSec(len)} clip starts their voice profile.'), field],
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sub('Whose voice is this ${voiceSec(len)} clip?'),
            _OptList(radioGroup: true, children: [
              _Opt(
                icon: HoloIcons.plus,
                label: 'New person',
                radio: true,
                on: f.isNew,
                onTap: () => f.pickTarget('new'),
              ),
              if (f.isNew)
                Padding(
                  padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s1, HoloSpace.s3, HoloSpace.s3),
                  child: _NameField(flow: f, autofocus: true),
                ),
              for (final person in f.people)
                _Opt(
                  leading: SpeakerAvatar(name: person.name, color: h.speakerColorAt(person.profile.colorIndex), size: 36),
                  label: person.name,
                  help: person.hasRoomFor(len)
                      ? '${voiceSec(person.leftMs)} left'
                      : person.leftMs > 0
                          ? '${voiceSec(person.leftMs)} left · you’ll remove a clip'
                          : 'Full · you’ll remove a clip',
                  radio: true,
                  on: f.target == person.id,
                  onTap: () => f.pickTarget(person.id),
                ),
            ]),
          ],
        );
      },
    );
  }
}

class _MakeRoomBody extends StatelessWidget {
  const _MakeRoomBody({required this.flow});
  final AddClipController flow;

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final h = context.holo;
    final person = f.targetPerson!;
    final len = f.window.lengthMs;
    return ListenableBuilder(
      listenable: f,
      builder: (context, _) {
        final plan = f.roomPlan;
        final status = plan.fits ? h.success : h.danger;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sub('${person.leftMs > 0 ? '${person.name} has ${voiceSec(person.leftMs)} left' : '${person.name} is full'}. '
                'This clip is ${voiceSec(len)}, so pick clips to remove.'),
            _OptList(children: [
              for (final c in person.clips)
                _Opt(
                  checkbox: true,
                  on: f.drop.contains(c.id),
                  strike: f.drop.contains(c.id),
                  label: voiceClipName(c),
                  help: '${_clipAt(c)}${f.drop.contains(c.id) ? 'Will be removed' : 'Keep'}',
                  trail: voiceSec(c.durationMs),
                  onTap: () => f.toggleDrop(c.id),
                ),
            ]),
            const SizedBox(height: HoloSpace.s3),
            // `.vp-room-count`: surface box, 14/600 centred, red / green.
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s3),
                decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.control)),
                child: Text(
                  plan.status,
                  textAlign: TextAlign.center,
                  style: HoloType.tabular(h.textStyles.secondary).copyWith(color: status, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "Their name": owns its controller (tray text-field trap). The error sits
/// under it in red; typing clears it.
class _NameField extends StatefulWidget {
  const _NameField({required this.flow, required this.autofocus});
  final AddClipController flow;
  final bool autofocus;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final TextEditingController _c = TextEditingController(text: widget.flow.name);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final err = widget.flow.nameError;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The field carries the caption as its name, so it is read once.
        ExcludeSemantics(
          child: Text('Their name', style: h.textStyles.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500)),
        ),
        const SizedBox(height: 6),
        Semantics(
          label: 'Their name',
          child: TextField(
            controller: _c,
            autofocus: widget.autofocus,
            style: h.textStyles.body,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: 'e.g. Sarah',
              error: err == null ? null : const SizedBox.shrink(),
            ),
            onChanged: (v) {
              widget.flow.name = v;
              if (widget.flow.nameError != null) {
                widget.flow.nameError = null;
                widget.flow.changed();
              }
            },
            onSubmitted: (_) => unawaited(widget.flow.saveToNext(MorphingTray.of(context))),
          ),
        ),
        if (err != null) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(err, style: h.textStyles.caption.copyWith(color: h.danger, fontWeight: FontWeight.w500)),
          ),
        ],
      ],
    );
  }
}

// ───────────────────────────────────────────────────────────────── pieces

/// `.sheet-sub.tray-sub`: 14 text-2, 12 below.
class _Sub extends StatelessWidget {
  const _Sub(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: HoloSpace.s3),
        child: Text(text, style: context.holo.textStyles.secondary),
      );
}

/// `.opt-list`: rows 2 dp apart, reaching 12 dp past the body padding.
class _OptList extends StatelessWidget {
  const _OptList({required this.children, this.radioGroup = false});
  final List<Widget> children;
  final bool radioGroup;

  @override
  Widget build(BuildContext context) {
    final list = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 2), children[i]],
      ],
    );
    return _Bleed(child: radioGroup ? Semantics(container: true, child: list) : list);
  }
}

/// Lays its child out [HoloSpace.s3] wider on each side than itself and
/// paints it centred (CSS `margin: 0 -12px`).
class _Bleed extends SingleChildRenderObjectWidget {
  const _Bleed({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBleed();
}

class _RenderBleed extends RenderShiftedBox {
  _RenderBleed() : super(null);

  static const _b = HoloSpace.s3;

  @override
  void performLayout() {
    final c = child;
    if (c == null || !constraints.hasBoundedWidth) {
      size = constraints.smallest;
      c?.layout(constraints, parentUsesSize: true);
      if (c != null) size = constraints.constrain(c.size);
      return;
    }
    final w = constraints.maxWidth + 2 * _b;
    c.layout(constraints.copyWith(minWidth: w, maxWidth: w), parentUsesSize: true);
    (c.parentData! as BoxParentData).offset = const Offset(-_b, 0);
    size = constraints.constrain(Size(constraints.maxWidth, c.size.height));
  }
}

/// `.opt`: 52 dp min, 22 dp icon (text-2), 16/500 label, 12 text-3 help,
/// optional trail / chevron / ✓; accent-soft when on. Checkbox rows lead
/// with a box (accent-ink); radio rows end with a ✓.
class _Opt extends StatelessWidget {
  const _Opt({
    required this.label,
    this.icon,
    this.leading,
    this.help,
    this.trail,
    this.onTap,
    this.chevron = false,
    this.checkbox = false,
    this.radio = false,
    this.on = false,
    this.strike = false,
    this.alignTop = false,
    this.labelStyle,
    this.labelLines = 1,
  });

  final String label;
  final HoloIcons? icon;
  final Widget? leading;
  final String? help;
  final String? trail;
  final VoidCallback? onTap;
  final bool chevron;
  final bool checkbox;
  final bool radio;
  final bool on;
  final bool strike;
  final bool alignTop;
  final TextStyle? labelStyle;
  final int labelLines;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final enabled = onTap != null;
    final lead = checkbox
        ? HoloIcon(on ? HoloIcons.checkboxOn : HoloIcons.checkbox, size: 22, color: h.accentInk)
        : leading ?? (icon == null ? null : HoloIcon(icon!, size: 22, color: h.textMuted));
    final baseLabel = labelStyle ?? h.textStyles.body.copyWith(fontWeight: FontWeight.w500, color: h.text);
    final row = Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
      decoration: BoxDecoration(
        color: on ? h.accentSoft : null,
        borderRadius: BorderRadius.circular(HoloRadius.control),
      ),
      child: Row(
        crossAxisAlignment: alignTop ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          if (lead != null) ...[
            Padding(padding: EdgeInsets.only(top: alignTop ? 2 : 0), child: ExcludeSemantics(child: lead)),
            const SizedBox(width: HoloSpace.s3),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: labelLines,
                  overflow: TextOverflow.ellipsis,
                  style: strike
                      ? baseLabel.copyWith(decoration: TextDecoration.lineThrough, color: h.textSubtle)
                      : baseLabel,
                ),
                if (help != null)
                  Text(help!, style: HoloType.tabular(h.textStyles.caption.copyWith(fontWeight: FontWeight.w400))),
              ],
            ),
          ),
          if (trail != null) ...[
            const SizedBox(width: HoloSpace.s3),
            Text(trail!, style: HoloType.tabular(h.textStyles.secondary.copyWith(color: h.textSubtle))),
          ],
          if (radio && on) ...[
            const SizedBox(width: HoloSpace.s3),
            HoloIcon(HoloIcons.check, size: 20, color: h.accentText),
          ],
          if (chevron) ...[
            const SizedBox(width: HoloSpace.s2),
            ExcludeSemantics(child: HoloIcon(HoloIcons.chevRight, size: 20, color: h.textSubtle)),
          ],
        ],
      ),
    );
    final semantic = [label, ?help, ?trail].join(', ');
    Widget out = HoloPressable(
      onTap: onTap,
      semanticLabel: semantic,
      selected: radio ? on : null,
      focusRadius: HoloRadius.control,
      child: row,
    );
    if (checkbox || radio) {
      out = MergeSemantics(
        child: Semantics(checked: on, inMutuallyExclusiveGroup: radio, child: out),
      );
    }
    return Opacity(opacity: enabled ? 1 : .45, child: out);
  }
}

/// `.tray-actions`: two equal halves, gap s2; the primary keeps its label on
/// one line when it needs more than half.
class _Footer extends StatelessWidget {
  const _Footer({required this.left, required this.right});
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final half = (c.maxWidth - HoloSpace.s2) / 2;
        return Row(
          children: [
            Expanded(child: left),
            const SizedBox(width: HoloSpace.s2),
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: half, maxWidth: math.max(half, c.maxWidth - HoloSpace.s2 - 104)),
              child: IntrinsicWidth(child: right),
            ),
          ],
        );
      });
}
