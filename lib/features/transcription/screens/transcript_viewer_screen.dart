import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_text.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/router/holo_routes.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/dust_dissolve.dart';
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/morphing_tray.dart';
import '../../../core/widgets/holo_screen_background.dart';
import '../../../core/widgets/quiet_tabs.dart';
import '../../../core/widgets/rich_select.dart' show aboutCostSentence;
import '../../../core/widgets/scroll_blur_header.dart';
import '../../../core/widgets/toast_host.dart';
import '../../chat/providers/chat_drafts_provider.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/view_models/chat_view_model.dart';
import '../../chat/widgets/chat_composer.dart';
import '../../chat/widgets/citation_layout.dart';
import '../../home/providers/recordings_provider.dart';
import '../../home/widgets/home_trays.dart' show keepFolder;
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';
import '../../settings/widgets/data_use_disclosure.dart' show ensureDataUseConsent;
import '../../voices/models/voice_matches.dart';
import '../../voices/widgets/add_clip_flow.dart';
import '../../voices/widgets/who_is_in.dart';
import '../providers/recording_page_providers.dart';
import '../providers/transcription_provider.dart';
import '../services/background_summary_manager.dart';
import '../services/background_transcription_manager.dart';
import '../services/rough_notes_manager.dart' show roughNotesProvider;
import '../services/summary_service.dart';
import '../widgets/audio_player_bar.dart';
import '../widgets/export_format_sheet.dart';
import '../widgets/recording_more_menu.dart';
import '../widgets/recording_player.dart';
import '../services/speaker_linker.dart';
import '../services/speaker_match_service.dart';
import '../services/voice_preview.dart';
import '../widgets/match_speakers_tray.dart';
import '../widgets/recording_trays.dart';
import '../widgets/summarize_tray.dart';
import '../widgets/summary_tab.dart';
import '../widgets/tag_chips.dart';
import '../widgets/transcribe_again_dialog.dart';
import '../widgets/transcribe_with_menu.dart';
import '../widgets/transcript_states.dart';
import '../widgets/transcript_tab.dart';
import '../widgets/waveform_scrubber.dart';
import 'after_voice_save.dart';
import '../providers/phone_ai_view.dart' show cloudLockProvider;
import 'phone_ai_actions.dart';
import 'recording_actions.dart';
import 'recording_bars.dart';
import 'recording_header.dart';
import 'recording_select_bar.dart';

export 'recording_bars.dart' show RecordingBarIcon, RecordingTabsBar, RecordingTopBar;

/// The recording page: player card, title, meta, tags, then the
/// quiet tabs Summary · Transcript · Chat. One page replaces the v1 transcript
/// viewer and chat screen. Route: `/transcript/:id?tab=&segment=&q=&ask=`.
class TranscriptViewerScreen extends ConsumerStatefulWidget {
  const TranscriptViewerScreen({
    super.key,
    required this.recordingId,
    this.initialSegmentIndex,
    this.initialTab,
    this.query,
    this.ask,
  });

  final String recordingId;

  /// Search deep link: the line to glide to (orderIndex).
  final int? initialSegmentIndex;
  final RecordingTab? initialTab;

  /// Words to mark inside that line.
  final String? query;

  /// A question to put in the chat composer ("Ask holo: …").
  final String? ask;

  @override
  ConsumerState<TranscriptViewerScreen> createState() => _TranscriptViewerScreenState();
}

class _TranscriptViewerScreenState extends ConsumerState<TranscriptViewerScreen>
    with TickerProviderStateMixin {
  static const double _tabsHeight = 48;
  static const double _topBar = HoloSpace.topBar;

  late final TabController _tabs;
  final List<ScrollController> _scroll = [ScrollController(), ScrollController(), ScrollController()];
  final ValueNotifier<double> _offset = ValueNotifier(0);
  final GlobalKey _headerKey = GlobalKey();
  final GlobalKey _composerKey = GlobalKey();
  final GlobalKey<TagChipsState> _tagsKey = GlobalKey();
  final TranscriptModes _modes = TranscriptModes();
  final ValueNotifier<DeepLinkRequest?> _deepLink = ValueNotifier(null);
  final DustDissolveController _dust = DustDissolveController();
  final FocusNode _composerFocus = FocusNode();

  RecordingPlayer? _player;
  VoicePreview? _preview;
  Timer? _snippetTimer;
  List<double> _bars = const [];
  double _headerHeight = 320;
  // The composer's real height at 1.0× text (measured after its first
  // frame), so the Chat tab's list doesn't shift when it is measured (Q2 #2).
  double _composerHeight = 112; // 44 dp text box at rest

  /// Q2 #2: on a tab change the header glides to the new tab's offset with
  /// the tab fade instead of snapping in one frame (e.g. the Chat tab opens
  /// at its last answer, so the header collapses).
  late final AnimationController _switch = AnimationController(vsync: this, duration: HoloMotion.s)..addListener(_onAnyScroll);
  double _switchFrom = 0;
  int _deepToken = 0;
  bool _tabDecided = false;
  bool _initialDeepLinkDone = false;
  double? _chatReturnOffset;
  bool _citeNavigation = false;
  bool _editedInSession = false;
  bool _deleting = false;
  String? _ask;
  Drag? _headerDrag;
  int _lastTab = 0;

  @override
  void initState() {
    super.initState();
    _ask = widget.ask;
    final initial = widget.initialTab ?? (widget.initialSegmentIndex != null ? RecordingTab.transcript : null);
    _tabDecided = initial != null;
    _lastTab = (initial ?? RecordingTab.summary).index;
    _tabs = TabController(length: 3, vsync: this, initialIndex: _lastTab);
    _tabs.addListener(_onTabChanged);
    for (final c in _scroll) {
      c.addListener(_onAnyScroll);
    }
    _modes.addListener(_onModes);
    _watchTranscriptionTask();
  }

  @override
  void dispose() {
    _switch.dispose();
    _tabs.dispose();
    for (final c in _scroll) {
      c.dispose();
    }
    _offset.dispose();
    _modes.dispose();
    _deepLink.dispose();
    _composerFocus.dispose();
    _snippetTimer?.cancel();
    _preview?.dispose();
    _player?.dispose();
    super.dispose();
  }

  // ----------------------------------------------------------- scroll / tabs

  ScrollController get _active => _scroll[_tabs.index];

  void _onAnyScroll() {
    final c = _active;
    if (!c.hasClients) return;
    var v = c.offset.clamp(0.0, _headerHeight);
    if (_switch.isAnimating) v = lerpDouble(_switchFrom, v, HoloMotion.out.transform(_switch.value))!;
    if (v != _offset.value) _offset.value = v;
  }

  // Runs once per change, as soon as the index moves (a tap's animateTo
  // sets it at the start of the 120 ms fade), so the new tab's chrome (the
  // composer, the list padding) is there from its first frame (Q2 #2).
  void _onTabChanged() {
    final from = _lastTab;
    final to = _tabs.index;
    if (from == to) return;
    _lastTab = to;
    _switchFrom = _offset.value;
    if (!context.reduceMotion) _switch.forward(from: 0);
    final citing = _citeNavigation;
    if (!citing) _chatReturnOffset = null; // any other tab change ends the return path
    _citeNavigation = false;
    if (_modes.edit) {
      _modes.exitEdit();
      if (_editedInSession) _toast('Transcript saved');
    }
    if (_modes.select) _modes.exitSelect();
    // Keep the header where it was: the new tab picks up the old collapse.
    // Not when a chat source opened the transcript: its glide to the cited
    // line decides the offset (Q1 #4: the jump cut it short).
    final target = _offset.value;
    void keep([int tries = 3]) => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _tabs.index != to) return;
          final c = _scroll[to];
          if (!c.hasClients) {
            // A tab shown for the first time builds in this frame or the next.
            if (tries > 1) keep(tries - 1);
            return;
          }
          final p = c.position;
          final want = target.clamp(p.minScrollExtent, p.maxScrollExtent);
          if (!citing && (p.pixels - want).abs() > 1 && p.pixels < want) p.jumpTo(want);
          _onAnyScroll();
        });
    keep();
    if (to == RecordingTab.chat.index && (_ask ?? '').isNotEmpty) {
      _composerFocus.requestFocus();
    }
    setState(() {});
  }

  void _onModes() {
    if (mounted) setState(() {});
  }

  void _measureHeader() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final h = _headerKey.currentContext?.size?.height;
      final c = _composerKey.currentContext?.size?.height;
      final headerChanged = h != null && (h - _headerHeight).abs() > .5;
      final composerChanged = c != null && (c - _composerHeight).abs() > .5;
      if (!headerChanged && !composerChanged) return;
      setState(() {
        if (headerChanged) _headerHeight = h;
        if (composerChanged) _composerHeight = c;
      });
      // The header's offset is clamped to its height: re-read it, or a list
      // that already scrolled further leaves the header half on screen
      // under the mini-player (Q1 #5).
      if (headerChanged) WidgetsBinding.instance.addPostFrameCallback((_) => _onAnyScroll());
    });
  }

  /// The flat mini-player shows once the player card has scrolled under the
  /// top bar (scroll > 0.45 × card height).
  static const double _miniFrom = 190 * .45 + 20;
  bool _miniShown(double offset) => _player != null && !_deleting && offset > _miniFrom;

  /// Where a programmatic scroll (search hit, chat source) may come to
  /// rest. Between the mini-player showing and the header fully gone, the
  /// title and tags peek out between the mini-player and the tabs (Q1 #5),
  /// so rest no lower than just before the mini-player shows (the
  /// transcript scrolls only as far as the line needs). A line below the
  /// tabs there stays below them: it scrolls with them.
  double _restingOffset(double t) {
    if (_player == null) return t;
    return t > _miniFrom && t < _headerHeight - MiniPlayer.height ? _miniFrom : t;
  }

  // Drags that start on the header or the tabs scroll the active list.
  void _headerDragStart(DragStartDetails d) {
    final c = _active;
    if (!c.hasClients) return;
    _headerDrag = c.position.drag(d, () => _headerDrag = null);
  }

  void _headerDragUpdate(DragUpdateDetails d) => _headerDrag?.update(d);
  void _headerDragEnd(DragEndDetails d) => _headerDrag?.end(d);
  void _headerDragCancel() => _headerDrag?.cancel();

  void _expandPlayer() {
    final c = _active;
    if (!c.hasClients) return;
    c.animateTo(0, duration: context.motionDuration(HoloMotion.m), curve: HoloMotion.out);
  }

  // ------------------------------------------------------------ data hooks

  void _watchTranscriptionTask() {
    final task = ref.read(backgroundTranscriptionProvider)[widget.recordingId];
    if (task != null && !task.isComplete) {
      task.future.then((_) {
        if (!mounted) return;
        ref.invalidate(transcriptProvider(widget.recordingId));
        if (task.error == null && task.noSpeech) {
          _toast('No speech found', kind: ToastKind.info);
        } else if (task.error == null) {
          _toast('Transcript ready', kind: ToastKind.ai);
        }
      });
    }
  }

  void _ensurePlayer(Recording r) {
    if (_player != null && _player!.filePath == r.audioFilePath) return;
    _snippetTimer?.cancel(); // its pause belongs to the old player
    _preview?.dispose();
    // A rename moved the file: the new player picks up where the old one was
    // (place, playing or paused, speed).
    final old = _player;
    final resume = old == null ? null : (at: old.position.value, play: old.playing, speed: old.speed);
    old?.dispose();
    _player = RecordingPlayer(filePath: r.audioFilePath, initialDuration: Duration(milliseconds: r.durationMs));
    if (resume != null) unawaited(_player!.resumeAt(resume.at, play: resume.play, speed: resume.speed));
    _preview = VoicePreview(_player!);
    _bars = waveformBars(r.id);
  }

  ({String? json, String? text, StructuredSummary? parsed})? _summaryCache;

  /// The stored summary, parsed once per stored value instead of on every
  /// build (E5).
  StructuredSummary? _summaryOf(Transcript tr) {
    final c = _summaryCache;
    if (c != null && c.json == tr.summaryJson && c.text == tr.summary) return c.parsed;
    final parsed = SummaryParser.fromStored(summaryJson: tr.summaryJson, summaryText: tr.summary);
    _summaryCache = (json: tr.summaryJson, text: tr.summary, parsed: parsed);
    return parsed;
  }

  /// D-R8 (B): Summary when there is one, else Transcript. Runs after the
  /// frame: changing the controller notifies listeners that call setState.
  void _decideInitialTab(TranscriptData? data, Transcript? live) {
    if (_tabDecided) return;
    _tabDecided = true;
    final tr = live ?? data?.transcript;
    final hasSummary = tr != null &&
        (_summaryOf(tr)?.isEmpty == false);
    final index = (hasSummary ? RecordingTab.summary : RecordingTab.transcript).index;
    if (_tabs.index == index) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _lastTab = index;
      _tabs.index = index;
    });
  }

  bool _askFocused = false;

  void _focusComposerForAsk(bool composerShown) {
    if (_askFocused || !composerShown || (_ask ?? '').isEmpty) return;
    _askFocused = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _composerFocus.requestFocus();
    });
  }

  void _handleInitialDeepLink(TranscriptData? data) {
    if (_initialDeepLinkDone || data == null || widget.initialSegmentIndex == null) return;
    _initialDeepLinkDone = true;
    final idx = widget.initialSegmentIndex!;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _deepLink.value = DeepLinkRequest(orderIndex: idx, query: widget.query, token: ++_deepToken);
      final seg = idx >= 0 && idx < data.segments.length ? data.segments[idx] : null;
      if (seg != null) _player?.seekTo(Duration(milliseconds: seg.startMs));
    });
  }

  /// The page's database work ([RecordingActions]); the database is read
  /// when an action runs, as before.
  RecordingActions get _actions =>
      RecordingActions(ref.read(databaseProvider), widget.recordingId, invalidate: ref.invalidate);

  /// The page's phone-AI steps (1.1.8); each falls through in the cloud.
  PhoneAiActions get _phone => PhoneAiActions(context, ref, widget.recordingId);

  ToastHandle _toast(String message, {ToastKind? kind, String? sub, ToastAction? action, VoidCallback? undo}) =>
      showHoloToast(context, message, kind: kind, sub: sub, action: action, undo: undo);

  // --------------------------------------------------------------- actions

  /// Before Transcribe, Transcribe again and Retry (D1, note 13): a
  /// transcription that can't run (no key) says why and asks nothing; then
  /// "Any known speakers?" (asks nothing without voice profiles); then
  /// the data-use disclosure if sending is off. The picked profile ids, or
  /// null when it can't run, was cancelled or declined: start nothing.
  Future<List<String>?> _beforeTranscribing({BuildContext? origin, String? cloudModel}) async {
    // No key (or, AI on this phone only, no speech models): says why. On
    // the phone: no key and no data-use question (phone_ai_actions.dart).
    final gate = await _phone.speechGate(cloudModel: cloudModel);
    if (gate == null || !mounted) return null;
    final ids = await askWhoIsIn(
      context,
      ref,
      recordingId: widget.recordingId,
      origin: origin != null && origin.mounted ? origin : null,
      // A Retry of a cloud re-transcribe: that model's wording and limit.
      model: cloudModel,
    );
    if (ids == null || !mounted) return null;
    // Data use declined or never agreed: the disclosure, nothing sent on Decline.
    if (!gate.onPhone && (!await ensureDataUseConsent(context) || !mounted)) return null;
    return ids;
  }

  Future<void> _startTranscription() async {
    final ids = await _beforeTranscribing();
    if (ids == null || !mounted) return;
    await _runTranscription(ids);
  }

  Future<void> _runTranscription(List<String> voiceProfileIds) async {
    await ref
        .read(backgroundTranscriptionProvider.notifier)
        .startTranscription(widget.recordingId, voiceProfileIds: voiceProfileIds);
    _watchTranscriptionTask();
  }

  Future<void> _retryTranscription() async {
    final transcription = ref.read(backgroundTranscriptionProvider.notifier);
    final ids = await _beforeTranscribing(cloudModel: await transcription.retryModelFor(widget.recordingId));
    if (ids == null || !mounted) return;
    await ref.read(backgroundTranscriptionProvider.notifier).retryTranscription(widget.recordingId, voiceProfileIds: ids);
  }

  /// A long-press on Transcribe or Transcribe again: "Transcribe with…",
  /// then the same steps as a tap with the picked model.
  Future<void> _transcribeWith(BuildContext origin, Recording? r, bool hasTranscript) async {
    if (!await pickModelToTranscribe(context, ref, origin: origin) || !mounted) return;
    if (r == null || !hasTranscript) return _startTranscription();
    await _transcribeAgain(r, true, origin: origin.mounted ? origin : null);
  }

  Future<void> _transcribeAgain(Recording r, bool hasTranscript, {BuildContext? origin}) async {
    if (!hasTranscript) return _startTranscription();
    // A phone pick that isn't ready on the phone: says why, with Download.
    if (!_phone.phoneSpeechReady() || !mounted) return;
    // Over a summary: Transcribe only or Transcribe and summarize.
    final summary = await askTranscribeAgain(
      context,
      ref,
      recordingId: widget.recordingId,
      title: AppText.transcribeAgainTitle,
      message: AppText.transcribeAgainMessage(r.title),
      confirmLabel: AppText.transcribeAgainButton,
      destructive: true,
    );
    if (summary == null || !mounted) return;
    // Before the reset, so a cancel or a Decline keeps the old transcript.
    final ids = await _beforeTranscribing(origin: origin != null && origin.mounted ? origin : null);
    if (ids == null || !mounted) return;
    // A summary the phone writes is of the transcript that goes.
    ref.read(roughNotesProvider.notifier).cancel(widget.recordingId);
    await _actions.resetTranscription(summary: summary);
    if (mounted) await _runTranscription(ids);
  }

  Future<void> _summarize(TranscriptData? data, {bool retry = false, BuildContext? origin}) async {
    if (data == null) return;
    if (data.segments.isEmpty) {
      // ⋮ › Summarize on a transcript with no lines (Q3 #9).
      _toast('No speech to summarize', kind: ToastKind.info, sub: 'This recording’s transcript has no lines.');
      return;
    }
    // No cloud AI for summaries: rough notes on the phone, or why not.
    if (_phone.summarizeLocked(
        showSummaryTab: () => _tabs.animateTo(RecordingTab.summary.index, duration: HoloMotion.tabFade))) {
      return;
    }
    // The data-use question comes only once a cloud model is about to run,
    // after the tray's choice (_CostStep.start): the phone's summary model
    // sends nothing, and a Decline here used to block it too (QA 1.1.8 N2).
    await showSummarizeTray(context, ref, recordingId: widget.recordingId, data: data, isRetry: retry, origin: origin);
  }

  void _askFollowUp() {
    _tabs.animateTo(RecordingTab.chat.index, duration: HoloMotion.tabFade);
    WidgetsBinding.instance.addPostFrameCallback((_) => _composerFocus.requestFocus());
  }

  void _onCite(CitedLine c) {
    _chatReturnOffset = _scroll[RecordingTab.chat.index].hasClients ? _scroll[RecordingTab.chat.index].offset : 0;
    _citeNavigation = true;
    _tabs.animateTo(RecordingTab.transcript.index, duration: HoloMotion.tabFade);
    // Rebuild now, not when the tab fade ends: the list loses the composer's
    // bottom padding, and the glide below must measure the final layout.
    setState(() {});
    _deepLink.value = DeepLinkRequest(orderIndex: c.orderIndex, token: ++_deepToken);
    _player?.seekTo(Duration(milliseconds: c.startMs)); // parked, not playing
  }

  /// The focus is in a text field that takes typing (the composer, a line
  /// being edited), not a read-only selectable line.
  static bool _typingFocused() {
    final field = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>();
    return field != null && !field.readOnly;
  }

  bool _returnToChat() {
    final back = _chatReturnOffset;
    if (back == null) return false;
    _chatReturnOffset = null;
    _tabs.animateTo(RecordingTab.chat.index, duration: HoloMotion.tabFade);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _scroll[RecordingTab.chat.index];
      if (c.hasClients) c.jumpTo(back.clamp(c.position.minScrollExtent, c.position.maxScrollExtent));
    });
    return true;
  }

  Future<void> _rename(Recording r, {BuildContext? origin}) async {
    final name = await showRenameTray(context, current: r.title, origin: origin);
    if (name == null || name == r.title || !mounted) return;
    // The audio file follows the title when it can (recording_rename.dart).
    await _actions.rename(name);
    if (mounted) _toast('Renamed to “$name”');
  }

  Future<void> _moveToFolder(Recording r, {BuildContext? origin}) async {
    final folder = await showMoveToFolderTray(context, ref: ref, current: r.folder, origin: origin);
    if (folder == null || folder == r.folder || !mounted) return;
    // A folder made here stays listed until the user deletes it.
    await keepFolder(ref, folder);
    await _actions.moveToFolder(folder);
    if (mounted) _toast('Moved to $folder');
  }

  Future<void> _renameSpeaker(TranscriptData data, String speakerId, String current, {BuildContext? origin}) async {
    final name = await showSpeakerRenameTray(
      context,
      current: current,
      origin: origin,
      matchedName: VoiceMatches.decode(data.transcript.voiceMatches).matched[speakerId]?.name,
      onSaveVoice: (typed) => _saveVoice(data, speakerId, typedName: typed, origin: origin),
    );
    if (name == null || name == current || !mounted) return;
    await _applySpeakerRename(data, speakerId, current, name);
  }

  // ------------------------------------------------ voice profiles (D1)

  /// "Save voice to a profile" (Rename speaker tray) or, with [segmentIds],
  /// "Save as voice clip" (select mode): the add-a-clip flow, then holo asks
  /// whether to rename the speaker to the person ([AfterVoiceSave]).
  /// [typedName]: the name typed in the Rename speaker field; the flow starts
  /// from it.
  Future<void> _saveVoice(TranscriptData data, String speakerId,
      {List<int>? segmentIds, String? typedName, BuildContext? origin}) async {
    final saved = await showAddClipFlow(
      context,
      ref,
      start: segmentIds == null
          ? AddClipFromSpeaker(recordingId: widget.recordingId, speakerId: speakerId, typedName: typedName)
          : AddClipFromSegments(recordingId: widget.recordingId, speakerId: speakerId, segmentIds: segmentIds),
      origin: origin != null && origin.mounted ? origin : null,
      showSavedToast: false,
    );
    if (saved == null || !mounted) return;
    if (segmentIds != null) _modes.exitSelect();
    await AfterVoiceSave(
      actions: _actions,
      transcript: data.transcript,
      askRename: (offer) => askRenameAfterVoiceSave(context, offer),
      askSamePerson: ({required was, required into}) => askSamePerson(context, was: was, into: into),
      toast: (message, {sub, undo}) => _toast(message, sub: sub, undo: undo),
      stillOpen: () => mounted,
    ).run(speakerId, saved);
  }

  Future<void> _applySpeakerRename(TranscriptData data, String speakerId, String from, String to) async {
    // D23: the name is another speaker's here already (trimmed, any case)?
    // Offer to merge the two; "Keep separate" renames as before.
    final actions = _actions;
    final segments = await actions.segments(data.transcript.id);
    if (!mounted) return;
    final key = to.trim().toLowerCase();
    final twin = segments.where((s) => s.speakerId != speakerId && TranscriptContext.displayName(s).toLowerCase() == key).firstOrNull;
    final self = segments.where((s) => s.speakerId == speakerId).firstOrNull;
    if (twin != null && self != null) {
      final was = TranscriptContext.displayName(self);
      final into = TranscriptContext.displayName(twin);
      final answer = await askSamePerson(context, was: was, into: into);
      if (!mounted) return;
      if (answer == SamePersonAnswer.merge) {
        return _mergeSpeakerInto(data, from: speakerId, to: twin.speakerId, was: was, into: into);
      }
    }
    // A rename means a voice-profile match (or "sounded alike") was wrong.
    final undo = await actions.renameSpeaker(data.transcript.id, speakerId, from: from, to: to);
    if (!mounted) return;
    // An unnamed speaker reads "Speaker B" here too, never the bare "B" (QA 1b-B2).
    _toast('“${TranscriptContext.nameFor(speakerId, from)}” is now “$to”', sub: 'Everywhere in this recording', undo: undo);
  }

  /// D23: [from] is the same person as [to]. Same code path as Match
  /// speakers' "Same person as …" ([SpeakerMatchService.mergeInto]).
  Future<void> _mergeSpeakerInto(TranscriptData data,
      {required String from, required String to, required String was, required String into}) async {
    // Also drops [from]'s voice-profile match; Undo puts it back.
    final undo = await _actions.mergeSpeakerInto(data.transcript, from: from, to: to, stillOpen: () => mounted);
    if (!mounted) return;
    _toast('$was merged into $into', sub: 'One person in this transcript now', undo: undo);
  }

  Map<String, String> _speakerNames(TranscriptData data) {
    final speakers = <String, String>{};
    for (final s in data.segments) {
      speakers.putIfAbsent(s.speakerId, () => s.speakerLabel);
    }
    return speakers;
  }

  Color Function(String speakerId) _speakerColorFor(TranscriptData data) {
    final colors = orderedSpeakerColors(context, data.segments);
    final next = context.holo.speakerColorAt(colors.length);
    return (id) => colors[id] ?? next;
  }

  Future<void> _pickSpeakerToRename(TranscriptData data, {BuildContext? origin}) async {
    final speakers = _speakerNames(data);
    final links = SpeakerMatchService.of(data.transcript);
    final matched = VoiceMatches.decode(data.transcript.voiceMatches).matched;
    final r = await showPickSpeakerTray(
      context,
      speakers: speakers,
      colorFor: _speakerColorFor(data),
      unlinked: links?.unlinked.toSet() ?? const {},
      matchedNames: {for (final e in matched.entries) e.key: e.value.name},
      onSaveVoice: (id, typed) => _saveVoice(data, id, typedName: typed, origin: origin),
      // Only recordings transcribed in parts have joins to check.
      matchStep: links == null || links.boundaries.isEmpty ? null : _matchStep(data, links),
      previewing: _preview?.speaker,
      onPreview: (id) => _previewVoice(data, id),
      origin: origin,
    );
    if (r == null || !mounted) return;
    final from = speakers[r.speakerId] ?? '';
    if (r.name != from) await _applySpeakerRename(data, r.speakerId, from, r.name);
  }

  // ------------------------------------------------- match speakers (D3)

  void _linksChanged(SpeakerLinks _) => ref.invalidate(transcriptProvider(widget.recordingId));

  void _matchToast(String message, {String? sub, Future<void> Function()? undo}) => _toast(
        message,
        sub: sub,
        undo: undo == null
            ? null
            : () => undo().then((_) {
                  if (mounted) ref.invalidate(transcriptProvider(widget.recordingId));
                }),
      );

  TrayStep _matchStep(TranscriptData data, SpeakerLinks links) => matchSpeakersStep(
        links: links,
        names: _speakerNames(data),
        colorFor: _speakerColorFor(data),
        service: _actions.matchService(data.transcript.id),
        onChanged: _linksChanged,
        toast: _matchToast,
        segments: data.segments,
        playSnippet: _player == null ? null : _playSnippet,
        stopSnippet: _stopSnippet,
        previewing: _preview?.speaker,
        onPreview: (id) => _previewVoice(data, id),
      );

  Future<void> _matchSpeakers(TranscriptData data, SpeakerLinks links, {BuildContext? origin}) => showMatchSpeakersTray(
        context,
        links: links,
        names: _speakerNames(data),
        colorFor: _speakerColorFor(data),
        service: _actions.matchService(data.transcript.id),
        onChanged: _linksChanged,
        toast: _matchToast,
        segments: data.segments,
        playSnippet: _player == null ? null : _playSnippet,
        stopSnippet: _stopSnippet,
        previewing: _preview?.speaker,
        onPreview: (id) => _previewVoice(data, id),
        origin: origin,
      );

  /// The Match speakers tray's ▶: plays [startMs]–[endMs], then pauses.
  Future<Duration> _playSnippet(int startMs, int endMs) async {
    _snippetTimer?.cancel();
    _preview?.cancel(); // one playback at a time
    final snippet = playSnippetOn(_player!, startMs, endMs);
    _snippetTimer = snippet.timer;
    return snippet.lasts;
  }

  /// D24: a hold on a speaker's name plays about 5 s of their voice
  /// ([VoicePreview]); holding it again, or tapping it while it plays, stops
  /// it early.
  void _previewVoice(TranscriptData data, String speakerId) {
    final preview = _preview;
    if (preview == null) return;
    if (preview.isPlaying(speakerId)) {
      preview.stop();
      return;
    }
    final path = _player?.filePath ?? '';
    if (path.isEmpty || !File(path).existsSync()) {
      _toast('No audio for this recording', kind: ToastKind.info);
      return;
    }
    final clip = VoicePreview.clipFor(data.segments, speakerId);
    if (clip == null) return;
    _snippetTimer?.cancel(); // one playback at a time
    _snippetTimer = null;
    HoloHaptics.light();
    preview.play(speakerId, clip);
    final who = TranscriptContext.displayName(data.segments.firstWhere((s) => s.speakerId == speakerId));
    final secs = ((clip.endMs - clip.startMs) / 1000).round().clamp(1, 5);
    _toast('Playing $who · $secs s');
  }

  void _stopSnippet() {
    _snippetTimer?.cancel();
    _snippetTimer = null;
    _player?.pause();
  }

  Future<void> _editText(TranscriptSegment seg, String text) async {
    _editedInSession = true;
    await _actions.editText(seg, text);
  }

  Future<void> _split(TranscriptSegment seg, int at) async {
    _editedInSession = true;
    final undo = await _actions.split(seg, at);
    if (!mounted) return;
    _toast('Line split', undo: undo);
  }

  Future<void> _merge(TranscriptSegment seg, TranscriptSegment next) async {
    _editedInSession = true;
    final undo = await _actions.merge(seg, next);
    if (!mounted) return;
    _toast('Merged with the next line', undo: undo);
  }

  void _copyAll(TranscriptData data) {
    Clipboard.setData(ClipboardData(text: formatTranscriptLines(data.segments)));
    _toast('Transcript copied');
  }

  void _copySelected(TranscriptData data) {
    final selected = data.segments.where((s) => _modes.selectedIds.contains(s.id)).toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    if (selected.isEmpty) return;
    Clipboard.setData(ClipboardData(text: formatTranscriptLines(selected)));
    _toast('${selected.length} line${selected.length == 1 ? '' : 's'} copied');
    _modes.exitSelect();
  }

  /// Select mode's "Save as voice clip": who the picked lines are from, or
  /// null unless every picked line is one speaker's.
  String? _clipSpeakerName(TranscriptData data) {
    final id = voiceClipSpeaker(data.segments, _modes.selectedIds);
    if (id == null) return null;
    return TranscriptContext.displayName(data.segments.firstWhere((s) => s.speakerId == id));
  }

  void _saveSelectedAsClip(TranscriptData data, BuildContext origin) {
    final id = voiceClipSpeaker(data.segments, _modes.selectedIds);
    if (id == null) return;
    final lines = data.segments.where((s) => _modes.selectedIds.contains(s.id)).toList()
      ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
    _saveVoice(data, id, segmentIds: [for (final s in lines) s.id], origin: origin);
  }

  void _copySummary(Transcript? tr) {
    final s = tr == null ? null : _summaryOf(tr);
    if (s == null || s.isEmpty) return;
    Clipboard.setData(ClipboardData(text: s.toPlainText()));
    _toast('Summary copied');
  }

  Future<void> _delete(Recording r, {BuildContext? origin}) async {
    // No undo here (D8), so
    // C2's confirm tray asks first.
    final ok = await confirmDeleteRecording(context, title: r.title, origin: origin);
    if (!ok || !mounted) return;
    setState(() => _deleting = true);
    _player?.pause();
    // The page settles for 280 ms after the overlay closed, then dissolves.
    await Future<void>.delayed(const Duration(milliseconds: 280));
    if (!mounted) return;
    final toasts = ref.read(glassToastsProvider);
    final actions = _actions;
    await _dust.dissolve(
      onFrontPassed: () async {
        await actions.delete(r.audioFilePath);
        if (mounted && context.mounted) context.pop();
        toasts.show('Deleted “${r.title}”', kind: ToastKind.delete);
      },
    );
  }

  /// ⋮ (D37, "Menu at ⋮"): the glass popup at the button.
  /// Each row's tray grows from the ⋮ button.
  void _showMore(Recording r, TranscriptData? data, Transcript? live, TranscriptionStatus status, bool summarizing,
      Map<String, double> cost, int chatMessages, BuildContext origin) {
    final tr = live ?? data?.transcript;
    final summary = tr == null ? null : _summaryOf(tr);
    final costUnknown = ref.read(recordingUnknownCostProvider(widget.recordingId)).valueOrNull ?? const <String>{};
    RecordingMoreMenu.show(
      context,
      origin: origin,
      title: r.title,
      state: RecordingMenuState(
        hasTranscript: data != null,
        hasSummary: summary != null && !summary.isEmpty,
        isTranscribing: status.state == TranscriptionState.transcribing || status.state == TranscriptionState.importing,
        isSummarizing: summarizing,
        isTagging: _tagsKey.currentState?.tagging ?? false,
        hasSpeakers: data != null && data.segments.isNotEmpty,
        totalCost: cost.total,
        costUnknown: costUnknown.isNotEmpty,
        chatMessages: chatMessages,
      ),
      actions: RecordingMenuActions(
        rename: (o) => _rename(r, origin: o),
        moveToFolder: (o) => _moveToFolder(r, origin: o),
        addTags: (o) => _tagsKey.currentState?.showAddTags(origin: o),
        renameSpeakers: (o) => data != null ? _pickSpeakerToRename(data, origin: o) : null,
        summarize: (o) => _summarize(data, origin: o),
        transcribe: (o) => _transcribeAgain(r, data != null, origin: o),
        transcribeWith: (o) => _transcribeWith(o, r, data != null),
        suggestTags: (_) => _tagsKey.currentState?.runAutoTag(),
        detailsAndCost: (o) =>
            showCostTray(context, byOperation: cost, unknown: costUnknown, phone: _phone.costRows, origin: o),
        clearChat: (_) => confirmClearChat(context, ref, widget.recordingId),
        delete: (o) => _delete(r, origin: o),
      ),
    );
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final recordingAsync = ref.watch(recordingProvider(widget.recordingId));
    final recording = recordingAsync.valueOrNull;
    final transcriptAsync = ref.watch(transcriptProvider(widget.recordingId));
    final data = transcriptAsync.valueOrNull;
    final live = ref.watch(liveTranscriptProvider(widget.recordingId)).valueOrNull;
    final status = ref.watch(transcriptionStatusProvider(widget.recordingId));
    final task = ref.watch(backgroundTranscriptionProvider)[widget.recordingId];
    // Changes once per finished chunk, not per upload tick (D2).
    final partial = ref.watch(partialTranscriptProvider(widget.recordingId));
    final links = data == null ? null : SpeakerMatchService.of(data.transcript);
    final summaryTask = ref.watch(backgroundSummaryProvider)[widget.recordingId];
    final cost = ref.watch(recordingCostProvider(widget.recordingId)).valueOrNull ?? const <String, double>{};
    final costUnknown = ref.watch(recordingUnknownCostProvider(widget.recordingId)).valueOrNull ?? const <String>{};
    final settings = ref.watch(settingsProvider).valueOrNull;
    final models = ref.watch(allModelsProvider);

    if (recording != null) _ensurePlayer(recording);
    if (!transcriptAsync.isLoading) {
      _decideInitialTab(data, live);
      _handleInitialDeepLink(data);
    }
    _measureHeader();

    // A finished summary job: refresh the cost, let the row go, offer View.
    if (summaryTask != null && summaryTask.isComplete) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(backgroundSummaryProvider.notifier).dismissTask(widget.recordingId);
        if (summaryTask.error == null && _tabs.index != RecordingTab.summary.index) {
          _toast(
            'Summary ready',
            kind: ToastKind.ai,
            action: ToastAction('View', () => _tabs.animateTo(RecordingTab.summary.index, duration: HoloMotion.tabFade)),
          );
        }
      });
    }

    if (recordingAsync.hasValue && recording == null && !_deleting) {
      // Deleted elsewhere while open.
      return HoloScreenBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: [
                RecordingTopBar(title: '', showTitle: false, onBack: () => context.pop(), trailing: const []),
                const Spacer(),
                Text('This recording is gone.', style: holo.textStyles.secondary),
                const Spacer(),
              ],
            ),
          ),
        ),
      );
    }

    final media = MediaQuery.of(context);
    final topChrome = media.padding.top + _topBar;
    final isChat = _tabs.index == RecordingTab.chat.index;
    final hasTranscript = data != null;
    final isTranscribing = status.state == TranscriptionState.transcribing || status.state == TranscriptionState.importing;
    // In the cloud, or on the phone (stopped on the Summary tab).
    final summarizing = (summaryTask != null && !summaryTask.isComplete) ||
        live?.summaryStatus == SummaryStatus.running ||
        ref.watch(roughNotesProvider.select((m) => m[widget.recordingId]?.isRunning ?? false));
    // Only the chat fields this page shows: a streamed answer chunk changes
    // none of them, so it rebuilds the chat alone, not the page and every
    // opened tab (E5). The chat tab watches the whole state itself.
    final chatState = hasTranscript
        ? ref.watch(chatViewModelProvider(widget.recordingId).select((a) {
            final s = a.valueOrNull;
            return s == null ? null : (messages: s.messages.length, isSending: s.isSending, model: s.selectedModel);
          }))
        : null;
    final showComposer = isChat && hasTranscript;
    _focusComposerForAsk(showComposer);
    final composerHeight = showComposer ? _composerHeight + HoloSpace.s3 : 0.0;
    final bottomChrome = (_modes.select ? RecordingSelectBar.height : composerHeight) + media.padding.bottom + (showComposer ? media.viewInsets.bottom : 0);
    final listPadding = EdgeInsets.only(top: topChrome + _headerHeight + _tabsHeight, bottom: bottomChrome + HoloSpace.s4);

    final tr = live ?? data?.transcript;
    final summaryStruct = tr == null ? null : _summaryOf(tr);
    final hasSummary = summaryStruct != null && !summaryStruct.isEmpty;

    final transcriptionModel = settings?.defaultTranscriptionModel ?? AppConstants.transcriptionModels.first.id;
    final ctaModel = AppConstants.transcriptionModels.where((m) => m.id == transcriptionModel).firstOrNull;
    final ctaEstimate = recording == null
        ? null
        : aboutCostSentence(
            ApiPricing.calculateTranscriptionCost(recording.durationMs ~/ 1000, model: transcriptionModel),
            'for this recording',
          );

    final player = _player;

    return HoloScreenBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_modes.back()) return;
            // Back closes the keyboard first, but only a field you type in
            // has one: a tapped transcript line focuses its read-only
            // SelectableText, and Back then did nothing visible (issue C).
            // Once the keyboard is hidden (Android's Back hides it and leaves
            // the cursor in the box), Back or ← leaves at once: dropping only
            // the cursor looked like a Back that did nothing (A1).
            final scope = FocusScope.of(context);
            if (scope.hasFocus && !scope.hasPrimaryFocus && _typingFocused()) {
              scope.unfocus();
              if (MediaQuery.viewInsetsOf(context).bottom > 0) return;
            }
            if (_returnToChat()) return;
            context.pop();
          },
          child: Stack(
            // Wide screens: the bars' grounds run past the content column
            // (HoloBleed); off-screen overflow is never visible anyway.
            clipBehavior: Clip.none,
            children: [
              // 1 · the tab content (its own lazy lists; the header scrolls with it)
              Positioned.fill(
                child: DustDissolve(
                  controller: _dust,
                  duration: DustDissolve.detailDuration,
                  // A list whose content shrinks (Regenerate swaps the summary
                  // for the short "Rewriting" card) has its offset corrected
                  // without a scroll event: re-read it so the header follows
                  // (Q1 #11: a screen-high gap above the card).
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (_) {
                      _onAnyScroll();
                      return false;
                    },
                    child: QuietTabView(
                      controller: _tabs,
                      swipeable: !_modes.any,
                      children: [
                        ListView(
                          controller: _scroll[0],
                          // `.tabpanel`: 16 dp top, 20 dp sides.
                          padding: listPadding.add(const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s4, HoloSpace.s5, 0)),
                          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                          children: [
                            SummaryTab(
                              transcript: tr,
                              segments: data?.segments ?? const [],
                              hasTranscript: hasTranscript,
                              isTranscribing: isTranscribing,
                              task: summaryTask,
                              models: models,
                              onGenerate: () => _summarize(data, retry: tr?.summaryStatus == SummaryStatus.failed),
                              onAskFollowUp: _askFollowUp,
                              recordingId: widget.recordingId,
                            ),
                          ],
                        ),
                        if (player == null)
                          const SizedBox.shrink()
                        else
                          TranscriptTab(
                            data: data,
                            status: status,
                            task: task,
                            partial: partial,
                            links: links,
                            onMatchSpeakers: data == null || links == null ? null : () => _matchSpeakers(data, links),
                            controller: _scroll[1],
                            padding: listPadding,
                            // Top bar, mini-player, tabs and their 16 dp fade.
                            pinnedTop: topChrome + MiniPlayer.height + _tabsHeight + 16,
                            restAt: _restingOffset,
                            modes: _modes,
                            player: player,
                            deepLink: _deepLink,
                            onTranscribe: _startTranscription,
                            onTranscribeAgain: recording == null ? null : () => _transcribeAgain(recording, true),
                            onRetry: _retryTranscription,
                            onDismissFailure: () => ref.read(backgroundTranscriptionProvider.notifier).dismissFailure(widget.recordingId),
                            onRenameSpeaker: (id, cur) => data == null ? null : _renameSpeaker(data, id, cur),
                            previewing: _preview?.speaker,
                            onPreviewSpeaker: data == null ? null : (id) => _previewVoice(data, id),
                            onEditText: _editText,
                            onSplit: _split,
                            onMerge: _merge,
                            onCopyAll: () => data == null ? null : _copyAll(data),
                            ctaProviderLabel: ctaModel?.providerLabel ?? 'OpenAI',
                            ctaModelLabel: ctaModel?.displayName ?? transcriptionModel,
                            ctaEstimate: ctaEstimate,
                            voiceMatches: VoiceMatches.decode(data?.transcript.voiceMatches),
                            recordingId: widget.recordingId,
                            onTranscribeInCloud: recording == null || summarizing ? null : (b) => _phone.transcribeInCloud(recording, origin: b),
                            onStopTranscribing: () =>
                                ref.read(backgroundTranscriptionProvider.notifier).stopTranscription(widget.recordingId),
                            onPickModel: (o) => _transcribeWith(o, recording, hasTranscript),
                          ),
                        ChatTab(
                          recordingId: widget.recordingId,
                          recordingTitle: recording?.title ?? '',
                          controller: _scroll[2],
                          padding: listPadding,
                          // The "This chat" row pins under the tabs (and the mini-player, shown by then).
                          pinnedTop: topChrome + (player != null ? MiniPlayer.height : 0) + _tabsHeight,
                          segments: data?.segments ?? const [],
                          hasTranscript: hasTranscript,
                          isTranscribing: isTranscribing,
                          hasSummary: hasSummary,
                          onCite: _onCite,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // 2 · header (player card, title, meta, tags) + the pinned tabs
              ValueListenableBuilder<double>(
                valueListenable: _offset,
                builder: (context, offset, _) => Positioned(
                  top: topChrome - offset,
                  left: 0,
                  right: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.deferToChild,
                    onVerticalDragStart: _headerDragStart,
                    onVerticalDragUpdate: _headerDragUpdate,
                    onVerticalDragEnd: _headerDragEnd,
                    onVerticalDragCancel: _headerDragCancel,
                    child: AnimatedOpacity(
                      opacity: _deleting ? 0 : 1,
                      duration: HoloMotion.xs,
                      // The header can grow without this screen rebuilding
                      // (tag chips, Stop tagging on their own providers):
                      // measure again, or the tabs cover its last row (QA4
                      // 1.1.9: Stop tagging under the tab bar).
                      child: NotificationListener<SizeChangedLayoutNotification>(
                        onNotification: (_) {
                          _measureHeader();
                          return true;
                        },
                        child: SizeChangedLayoutNotifier(
                      child: RecordingHeader(
                        key: _headerKey,
                        recording: recording,
                        player: player,
                        playerHidden: _miniShown(offset),
                        bars: _bars,
                        segments: data?.segments ?? const [],
                        hasTranscript: hasTranscript,
                        cost: cost,
                        costUnknown: costUnknown.isNotEmpty,
                        editMode: _modes.edit,
                        tagsKey: _tagsKey,
                        gist: data?.transcript.gist,
                        onRename: recording == null ? null : (ctx) => _rename(recording, origin: ctx),
                        onCost: (ctx) =>
                            showCostTray(context, byOperation: cost, unknown: costUnknown, phone: _phone.costRows, origin: ctx),
                      ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // 2b · the tabs scroll with the header, then pin under the top
              // bar (and under the mini-player while it shows): `.tabs` sticky.
              ValueListenableBuilder<double>(
                valueListenable: _offset,
                builder: (context, offset, child) {
                  final pinnedAt = topChrome + (_miniShown(offset) ? MiniPlayer.height : 0);
                  return Positioned(
                    top: math.max(pinnedAt, topChrome - offset + _headerHeight),
                    left: 0,
                    right: 0,
                    child: child!,
                  );
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.deferToChild,
                  onVerticalDragStart: _headerDragStart,
                  onVerticalDragUpdate: _headerDragUpdate,
                  onVerticalDragEnd: _headerDragEnd,
                  onVerticalDragCancel: _headerDragCancel,
                  child: RecordingTabsBar(controller: _tabs, height: _tabsHeight),
                ),
              ),

              // 3 · top bar: back · title (once scrolled under) · share · ⋮ / Done
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _offset,
                  builder: (context, offset, _) => RecordingTopBar(
                    title: recording?.title ?? '',
                    showTitle: offset > 180,
                    veilProgress: ScrollBlurHeader.progressFor(offset),
                    onBack: () => Navigator.of(context).maybePop(),
                    trailing: _modes.edit
                        ? [
                            HoloTextButton(
                              label: 'Done',
                              onTap: () {
                                _modes.exitEdit();
                                if (_editedInSession) _toast('Transcript saved');
                              },
                            ),
                          ]
                        : [
                            RecordingBarIcon(
                              icon: HoloIcons.share,
                              label: 'Export or share',
                              onTap: recording == null
                                  ? null
                                  : () => showExportTray(
                                        context,
                                        recording: recording,
                                        data: data,
                                        transcribing: isTranscribing,
                                        onTranscribe: _startTranscription,
                                        onCopyTranscript: data == null ? null : () => _copyAll(data),
                                        onCopySummary: hasSummary ? () => _copySummary(tr) : null,
                                      ),
                            ),
                            Builder(
                              builder: (ctx) => RecordingBarIcon(
                                icon: HoloIcons.more,
                                label: 'More',
                                onTap: recording == null
                                    ? null
                                    : () => _showMore(recording, data, live, status, summarizing, cost,
                                        chatState?.messages ?? 0, ctx),
                              ),
                            ),
                          ],
                  ),
                ),
              ),

              // 4 · mini-player bar once the card has scrolled away (flat,
              // full width, overlays the top of the scroll area)
              if (player != null)
                Positioned(
                  top: topChrome,
                  left: 0,
                  right: 0,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _offset,
                    builder: (context, offset, child) {
                      final show = _miniShown(offset);
                      return IgnorePointer(
                        ignoring: !show,
                        child: AnimatedOpacity(
                          opacity: show ? 1 : 0,
                          duration: context.motionDuration(HoloMotion.s),
                          curve: HoloMotion.out,
                          child: AnimatedScale(
                            scale: show || context.reduceMotion ? 1 : .98,
                            duration: HoloMotion.s,
                            curve: HoloMotion.out,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: MiniPlayer(player: player, onExpand: _expandPlayer),
                  ),
                ),

              // 5 · bottom bars: chat composer / selection bar
              if (showComposer)
                // `.composer-wrap`: 12 dp sides.
                Positioned(
                  left: HoloSpace.s3,
                  right: HoloSpace.s3,
                  bottom: media.viewInsets.bottom + media.padding.bottom + HoloSpace.s3,
                  child: ToastAnchor(
                    // Laid out from the Chat tab's first frame (the list
                    // reserves its room at once) and faded in with the tab
                    // instead of popping in after it (Q2 #2).
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: context.reduceMotion ? 1 : 0, end: 1),
                      duration: HoloMotion.s,
                      curve: HoloMotion.out,
                      builder: (context, v, child) => Opacity(opacity: v, child: child),
                      child: AnimatedOpacity(
                        opacity: _deleting ? 0 : 1,
                        duration: HoloMotion.xs,
                        child: ChatComposer(
                          key: _composerKey,
                          isSending: chatState?.isSending ?? false,
                          // A transcript with no lines has nothing to ask about.
                          enabled: hasTranscript && !isTranscribing && data.segments.isNotEmpty,
                          disabledHint: data.segments.isEmpty && !isTranscribing ? 'No speech to ask about' : 'Chat opens when the transcript is ready',
                          cloudLock: ref.watch(cloudLockProvider),
                          focusNode: _composerFocus,
                          initialText: _ask,
                          draftKey: ChatDrafts.recordingKey(widget.recordingId),
                          transcriptChars: data.transcript.fullText.length,
                          model: chatState?.model,
                          onModelChanged: (m) => ref.read(chatViewModelProvider(widget.recordingId).notifier).selectModel(m),
                          onSend: (text) async {
                            setState(() => _ask = null);
                            if (!await ensureDataUseConsent(context)) {
                              // Declined: nothing sent; the question goes back in the field.
                              if (mounted) setState(() => _ask = text);
                              return;
                            }
                            if (!mounted) return;
                            ref.read(chatViewModelProvider(widget.recordingId).notifier).sendMessage(text);
                          },
                          onStop: () => ref.read(chatViewModelProvider(widget.recordingId).notifier).stop(),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_modes.select && data != null)
                Positioned(
                  left: HoloSpace.screenSide,
                  right: HoloSpace.screenSide,
                  bottom: media.padding.bottom + HoloSpace.s3,
                  child: ToastAnchor(
                    child: RecordingSelectBar(
                      count: _modes.selectedIds.length,
                      total: data.segments.length,
                      onClose: _modes.exitSelect,
                      onSelectAll: () => _modes.selectAll(data.segments.map((s) => s.id)),
                      onCopy: _modes.selectedIds.isEmpty ? null : () => _copySelected(data),
                      clipFrom: _clipSpeakerName(data),
                      onSaveClip: (origin) => _saveSelectedAsClip(data, origin),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
