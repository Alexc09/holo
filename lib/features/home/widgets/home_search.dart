import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/pref_keys.dart';
import '../../../core/database/app_database.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/markdown_text.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloPressable;
import '../../../core/widgets/glass_toasts.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/holo_logo.dart';
import '../../../core/widgets/skeleton.dart';
import '../../chat/services/library_ask.dart';
import '../../chat/widgets/library_scope_chips.dart';
import '../../library/services/folder_service.dart';
import '../../transcription/services/summary_service.dart';
import '../../transcription/providers/phone_ai_view.dart' show cloudLockProvider;
import '../../transcription/providers/tag_provider.dart';
import '../../transcription/widgets/cloud_lock.dart' show CloudLockCard;
import '../providers/recordings_provider.dart';
import 'holo_context_sheet.dart';
import 'home_empty_state.dart';
import 'home_formatting.dart';

/// Recent searches (≤ 5, newest first) in prefs.
///
/// Only what the user meant is kept, never keystroke fragments:
/// - [remember] with `used: true` (submitted from the keyboard, a result or
///   "Ask holo" opened) always saves, even a single letter.
/// - Leaving search with a query (`used: false`, and only after the query sat
///   unchanged for a moment, see [settled]) saves it only when it is at least
///   2 characters and not the start of an entry already in the list ("ri"
///   left over from backspacing "risk").
/// - Within one app session an entry replaces any session entry it extends
///   or that extends it ("ri" ↔ "risk"), so refining a search keeps one entry.
class RecentSearches {
  /// The current list, for widgets that show it.
  static final ValueNotifier<List<String>> list = ValueNotifier(const []);

  /// Entries saved during this app session (lower-cased).
  static final Set<String> _session = {};

  /// How long a query must sit unchanged before leaving search saves it.
  static const settled = Duration(milliseconds: 1500);

  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return list.value = prefs.getStringList(PrefKeys.recentSearches) ?? const [];
  }

  static Future<List<String>> remember(String query, {bool used = true}) async {
    final q = query.trim();
    if (q.isEmpty) return load();
    final ql = q.toLowerCase();
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(PrefKeys.recentSearches) ?? const <String>[];
    if (!used && (q.length < 2 || saved.any((x) => x.toLowerCase() != ql && x.toLowerCase().startsWith(ql)))) {
      return list.value = saved;
    }
    bool replaced(String x) {
      final xl = x.toLowerCase();
      return xl == ql || (_session.contains(xl) && (ql.startsWith(xl) || xl.startsWith(ql)));
    }

    final next = [q, ...saved.where((x) => !replaced(x))].take(5).toList();
    _session.add(ql);
    await prefs.setStringList(PrefKeys.recentSearches, next);
    return list.value = next;
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(PrefKeys.recentSearches);
    _session.clear();
    list.value = const [];
  }

  @visibleForTesting
  static void debugResetSession() => _session.clear();
}

class SearchFilters {
  const SearchFilters({this.folder, this.speaker, this.tag});
  final String? folder;
  final String? speaker;
  final String? tag;
  bool get active => folder != null || speaker != null || tag != null;
  SearchFilters copyWith({Object? folder = _k, Object? speaker = _k, Object? tag = _k}) => SearchFilters(
    folder: folder == _k ? this.folder : folder as String?,
    speaker: speaker == _k ? this.speaker : speaker as String?,
    tag: tag == _k ? this.tag : tag as String?,
  );
  static const _k = Object();
}

/// The search body: before typing, recent searches and the
/// Folder / Speaker / Tag chips; while typing, titles at once and transcript
/// + summary hits after 250 ms, grouped per recording with the match marked,
/// and an "Ask holo: …" row that asks across recordings (scope chips under
/// it) or, with "Just “…”", the one recording as before.
class HomeSearchBody extends ConsumerStatefulWidget {
  const HomeSearchBody({
    super.key,
    required this.query,
    required this.recordings,
    required this.onPickRecent,
    required this.onOpenRecording,
    required this.onOpenLine,
    required this.onAsk,
    required this.onAskAcross,
    this.onOpenAskHistory,
    this.onAskNew,
  });

  final String query;
  final List<Recording> recordings;
  final ValueChanged<String> onPickRecent;
  final ValueChanged<String> onOpenRecording;
  final void Function(String recordingId, int segmentIndex, String query) onOpenLine;
  /// "Just “<title>”": that one recording's Chat, question filled in.
  final void Function(String recordingId, String question) onAsk;

  /// The Ask row: the library chat, question filled in, looking in [scope].
  final void Function(String question, LibraryScope scope) onAskAcross;

  /// Before typing, once anything was asked across recordings: the library
  /// chat with no question, to read past answers or follow one up.
  final VoidCallback? onOpenAskHistory;

  /// With no question typed: the "Ask holo" card, a clean Ask page (no
  /// question) looking in the search filters' scope (all without filters).
  final ValueChanged<LibraryScope>? onAskNew;

  @override
  ConsumerState<HomeSearchBody> createState() => _HomeSearchBodyState();
}

class _HomeSearchBodyState extends ConsumerState<HomeSearchBody> {
  SearchFilters _filters = const SearchFilters();

  /// The Ask row's scope chip the user tapped; null follows the filters
  /// (their chip when any is set, else All). Changing a filter resets it.
  LibraryScopeKind? _askPick;
  List<String> _recent = const [];
  Timer? _debounce;
  String _loadedFor = '';
  bool _loading = false;
  Map<String, List<TranscriptSegment>> _lines = const {};
  Map<String, List<String>> _summaryLines = const {};

  /// recordingId → speaker id → position by first appearance (colour index).
  Map<String, Map<String, int>> _speakerOrder = const {};

  /// The "Said by" speaker and the recordings they speak in. With a speaker
  /// picked, search shows only those recordings, typed or not.
  (String, Set<String>)? _speakerIn;

  @override
  void initState() {
    super.initState();
    RecentSearches.list.addListener(_onRecent);
    RecentSearches.load();
    _schedule();
  }

  void _onRecent() {
    if (mounted) setState(() => _recent = RecentSearches.list.value);
  }

  /// Opening a result remembers the query it was found with.
  void _used(String q) => unawaited(RecentSearches.remember(q));

  @override
  void didUpdateWidget(HomeSearchBody old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _schedule();
  }

  @override
  void dispose() {
    RecentSearches.list.removeListener(_onRecent);
    _debounce?.cancel();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    final q = widget.query.trim();
    if (q.isEmpty) {
      setState(() {
        _lines = const {};
        _summaryLines = const {};
        _speakerOrder = const {};
        _loadedFor = '';
        _loading = false;
      });
      final speaker = _filters.speaker;
      if (speaker != null) _loadSpeakerIn(speaker);
      return;
    }
    // Title and tag hits show at once, so who speaks where must be known
    // first; _run refreshes it with the lines.
    final speaker = _filters.speaker;
    if (speaker != null && _speakerIn?.$1 != speaker) _loadSpeakerIn(speaker);
    setState(() => _loading = true);
    // Titles filter in memory at once; the transcript LIKE scan waits 250 ms.
    _debounce = Timer(const Duration(milliseconds: 250), () => _run(q));
  }

  Future<void> _run(String q) async {
    final db = ref.read(databaseProvider);
    final speaker = _filters.speaker;
    final results = await Future.wait([
      db.searchSegments(q.toLowerCase(), speakerLabel: speaker),
      db.searchSummaryTexts(q.toLowerCase()),
      if (speaker != null) db.getRecordingIdsWithSpeaker(speaker),
    ]);
    if (!mounted || widget.query.trim() != q) return;
    final segments = results[0] as List<TranscriptSegment>;
    final summaries = results[1] as Map<String, ({String? summaryJson, String? summary})>;
    final speakerIn = speaker == null ? null : (speaker, results[2] as Set<String>);
    // The matching summary lines (overview, points, decisions, actions).
    final ql = q.toLowerCase();
    final summaryLines = <String, List<String>>{};
    for (final MapEntry(key: rid, value: t) in summaries.entries) {
      final s = SummaryParser.fromStored(summaryJson: t.summaryJson, summaryText: t.summary);
      if (s == null) continue;
      // Plain text, one overview line at a time: snippets never show the
      // model's markdown ("…**", "# Overview"; Q3 #5).
      final all = [
        for (final x in [...s.overview.split('\n'), ...s.points, ...s.decisions, ...s.actions.map((a) => a.text)])
          stripMarkdown(x),
      ];
      final matching = all.where((x) => x.isNotEmpty && x.toLowerCase().contains(ql)).toList();
      if (matching.isNotEmpty) summaryLines[rid] = matching;
    }
    final transcriptIds = segments.map((s) => s.transcriptId).toSet();
    // transcriptId → recordingId; orphans (recording gone) are left out.
    final byTranscript = await db.getRecordingIdsForTranscripts(transcriptIds);
    // Speaker colours follow first appearance in the WHOLE transcript (F1).
    final firstSeen = await db.getSpeakerOrderForTranscripts(byTranscript.keys.toSet());
    final speakerOrder = <String, Map<String, int>>{
      for (final MapEntry(key: tid, value: rid) in byTranscript.entries)
        rid: HoloTheme.speakerOrder(firstSeen[tid] ?? const []),
    };
    if (!mounted || widget.query.trim() != q) return;
    final lines = <String, List<TranscriptSegment>>{};
    for (final s in segments) {
      final rid = byTranscript[s.transcriptId];
      if (rid != null) lines.putIfAbsent(rid, () => []).add(s);
    }
    setState(() {
      _lines = lines;
      _summaryLines = summaryLines;
      _speakerOrder = speakerOrder;
      if (speakerIn != null && _filters.speaker == speakerIn.$1) _speakerIn = speakerIn;
      _loadedFor = q;
      _loading = false;
    });
  }

  /// "Said by": which recordings [speaker] speaks in (the same speaker label
  /// the transcript lines are filtered by).
  Future<void> _loadSpeakerIn(String speaker) async {
    final ids = await ref.read(databaseProvider).getRecordingIdsWithSpeaker(speaker);
    if (!mounted || _filters.speaker != speaker) return;
    setState(() => _speakerIn = (speaker, ids));
  }

  /// The recordings the filters let through. [tagsBy]: every recording's
  /// tags, null while they load (then a tag filter lets none through).
  List<Recording> _filtered(Map<String, List<String>>? tagsBy) => widget.recordings.where((r) {
    if (_filters.folder != null && r.folder != _filters.folder) return false;
    if (_filters.tag != null) {
      if (tagsBy == null || !(tagsBy[r.id] ?? const []).contains(_filters.tag)) return false;
    }
    return true;
  }).toList();

  /// New filters; the Ask row follows them again (a scope chip tapped
  /// before is let go).
  void _setFilters(SearchFilters f) => setState(() {
        _filters = f;
        _askPick = null;
      });

  Future<void> _pickFolder() async {
    final folders = ref.read(folderProvider).folders;
    await showHoloContextSheet(
      context,
      title: 'Folder',
      items: [
        ContextSheetItem(
          icon: HoloIcons.library,
          label: 'Any folder',
          selected: _filters.folder == null,
          onTap: () => _setFilters(_filters.copyWith(folder: null)),
        ),
        for (final f in folders)
          ContextSheetItem(
            icon: HoloIcons.folder,
            label: f,
            selected: _filters.folder == f,
            onTap: () => _setFilters(_filters.copyWith(folder: f)),
          ),
      ],
    );
  }

  Future<void> _pickSpeaker() async {
    final speakers = await ref.read(databaseProvider).getDistinctSpeakerLabels();
    if (!mounted) return;
    await showHoloContextSheet(
      context,
      title: 'Said by',
      items: [
        ContextSheetItem(
          icon: HoloIcons.users,
          label: 'Anyone',
          selected: _filters.speaker == null,
          onTap: () {
            _setFilters(_filters.copyWith(speaker: null));
            _schedule();
          },
        ),
        for (final s in speakers)
          ContextSheetItem(
            icon: HoloIcons.users,
            label: TranscriptContext.nameFor(s, s),
            selected: _filters.speaker == s,
            onTap: () {
              _setFilters(_filters.copyWith(speaker: s));
              _schedule();
            },
          ),
      ],
    );
  }

  Future<void> _pickTag() async {
    final tags = ref.read(tagCountsProvider).valueOrNull ?? const <String, int>{};
    await showHoloContextSheet(
      context,
      title: 'Tag',
      items: [
        ContextSheetItem(
          icon: HoloIcons.tag,
          label: 'Any tag',
          selected: _filters.tag == null,
          onTap: () => _setFilters(_filters.copyWith(tag: null)),
        ),
        for (final e in tags.entries)
          ContextSheetItem(
            icon: HoloIcons.tag,
            label: e.key,
            sub: plural(e.value, 'recording'),
            selected: _filters.tag == e.key,
            onTap: () => _setFilters(_filters.copyWith(tag: e.key)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.query.trim();
    final browsing = q.isEmpty && !_filters.active;
    // watch, not read: read alone leaves an unwatched stream loading (null),
    // which filtered every recording out.
    final tagsBy = browsing ? null : ref.watch(tagsByRecordingProvider).valueOrNull;
    final filtered = browsing ? widget.recordings : _filtered(tagsBy);
    final tagsFor = browsing
        ? const <String, List<String>>{}
        : <String, List<String>>{
            for (final r in filtered) r.id: tagsBy?[r.id] ?? const <String>[],
          };
    final speakerIn = _speakerIn?.$1 == _filters.speaker ? _speakerIn?.$2 : null;
    // "Said by" lets through only the recordings that speaker speaks in, for
    // title, tag and summary matches too (none while that is loading).
    final saidBy = _filters.speaker == null
        ? filtered
        : [for (final r in filtered) if (speakerIn?.contains(r.id) ?? false) r];
    final hits = browsing
        ? const <SearchHit>[]
        : q.isEmpty
            // Filters alone: every recording they let through, in list order.
            ? [for (final r in saidBy) SearchHit(recording: r, inTitle: false, lines: const [], bullets: const [])]
            : rankSearchHits(
                recordings: saidBy,
                query: q,
                linesByRecording: _loadedFor == q ? _lines : const {},
                summaryLinesByRecording: _loadedFor == q ? _summaryLines : const {},
                tagsByRecording: tagsFor,
              );
    final waiting = (q.isNotEmpty && (_loading || _loadedFor != q)) || (_filters.speaker != null && speakerIn == null);
    // Whether anything is transcribed at all (the Ask row and its chips).
    final readable = ref.watch(_readableRecordingsProvider).valueOrNull;
    final askTarget = askHoloTarget(hits, widget.recordings, readable: readable);
    final filterScope = _filters.active
        ? LibraryScope.filters(folder: _filters.folder, tag: _filters.tag, speaker: _filters.speaker)
        : null;
    final askScope = switch (_askPick ?? (filterScope != null ? LibraryScopeKind.filters : LibraryScopeKind.all)) {
      LibraryScopeKind.filters => filterScope ?? const LibraryScope.all(),
      LibraryScopeKind.days7 => const LibraryScope.days(7),
      LibraryScopeKind.days30 => const LibraryScope.days(30),
      LibraryScopeKind.all => const LibraryScope.all(),
    };
    // "Just “…”" stays inside what the search is narrowed to: the filters and
    // a Last 7 / 30 days chip. With a speaker filter only hits count (who
    // speaks where is known only for them). Hidden when nothing there is
    // transcribed.
    final since = askScope.since(ref.read(clockProvider)());
    bool inWindow(Recording r) => since == null || !r.createdAt.isBefore(since);
    final justTarget = askHoloTarget(
      [for (final h in hits) if (inWindow(h.recording)) h],
      _filters.speaker != null ? const [] : [for (final r in filtered) if (inWindow(r)) r],
      readable: readable,
    );
    final askedAcross = ref.watch(_libraryQuestionCountProvider).valueOrNull ?? 0;
    return HomeSearchResults(
      query: q,
      filters: _filters,
      recent: _recent,
      hits: hits,
      tagsFor: tagsFor,
      speakerOrder: _speakerOrder,
      waiting: waiting,
      askTitle: askTarget?.title,
      justTitle: justTarget?.title,
      askScope: askScope,
      askScopes: libraryScopeOptions(filters: filterScope),
      onAskScope: (s) => setState(() => _askPick = s.kind),
      onPickFolder: _pickFolder,
      onPickSpeaker: _pickSpeaker,
      onPickTag: _pickTag,
      onClearFilters: () {
        _setFilters(const SearchFilters());
        _schedule();
      },
      onClearFiltersFromEmpty: () => _setFilters(const SearchFilters()),
      onClearRecent: () async {
        await RecentSearches.clear();
      },
      onPickRecent: widget.onPickRecent,
      onAsk: () {
        if (askTarget == null) {
          // The question stays in the search field.
          showHoloToast(context, 'Nothing to ask yet', kind: ToastKind.info, sub: 'Transcribe a recording first, then ask holo about it');
          return;
        }
        _used(q);
        widget.onAskAcross(q, askScope);
      },
      onAskJust: justTarget == null
          ? null
          : () {
              _used(q);
              widget.onAsk(justTarget.id, q);
            },
      askedAcross: widget.onOpenAskHistory == null ? 0 : askedAcross,
      onOpenAskHistory: widget.onOpenAskHistory,
      onAskNew: widget.onAskNew,
      onOpen: (hit) {
        _used(q);
        widget.onOpenRecording(hit.recording.id);
      },
      onLine: (hit, s) {
        _used(q);
        widget.onOpenLine(hit.recording.id, s.orderIndex, q);
      },
    );
  }
}

/// How many questions were asked across recordings (search's "Your
/// questions across recordings" row), live while search is open.
final _libraryQuestionCountProvider =
    StreamProvider.autoDispose<int>((ref) => ref.watch(databaseProvider).watchLibraryQuestionCount());

/// Recordings with words in their transcript, live: the ones Ask can read.
final _readableRecordingsProvider =
    StreamProvider.autoDispose<Set<String>>((ref) => ref.watch(databaseProvider).watchRecordingIdsWithText());

/// Which recording "Just “…”" under the Ask row opens (its Chat, question
/// filled in; the Ask row itself asks across recordings since 1.1.3): the best hit
/// that has a transcript, else the newest transcribed recording. Never one
/// without a transcript, whose Chat can't answer; null when none has one.
///
/// [readable]: the recordings whose transcript has words (a silent one's is
/// empty, "No speech found"); null while it loads, then `isTranscribed`
/// alone decides.
Recording? askHoloTarget(List<SearchHit> hits, List<Recording> recordings, {Set<String>? readable}) {
  bool ok(Recording r) => r.isTranscribed && (readable == null || readable.contains(r.id));
  for (final h in hits) {
    if (ok(h.recording)) return h.recording;
  }
  Recording? newest;
  for (final r in recordings) {
    if (ok(r) && (newest == null || r.createdAt.isAfter(newest.createdAt))) newest = r;
  }
  return newest;
}

/// What the search body shows, from its data (HomeSearchBody works the data
/// out; the Help demo feeds fixture data): the Folder / Speaker / Tag chips,
/// then recent searches (or "Search everything") before typing, or the
/// "Ask holo" row, the count line and the hits while there is a query.
class HomeSearchResults extends StatelessWidget {
  const HomeSearchResults({
    super.key,
    required this.query,
    required this.filters,
    required this.recent,
    required this.hits,
    required this.tagsFor,
    required this.speakerOrder,
    required this.waiting,
    required this.onPickFolder,
    required this.onPickSpeaker,
    required this.onPickTag,
    required this.onClearFilters,
    required this.onClearFiltersFromEmpty,
    required this.onClearRecent,
    required this.onPickRecent,
    required this.onAsk,
    required this.onOpen,
    required this.onLine,
    this.askTitle,
    this.askScope = const LibraryScope.all(),
    this.askScopes = const [],
    this.onAskScope,
    this.onAskJust,
    this.justTitle,
    this.askedAcross = 0,
    this.onOpenAskHistory,
    this.onAskNew,
  });

  /// Trimmed.
  final String query;
  final SearchFilters filters;
  final List<String> recent;
  final List<SearchHit> hits;
  final Map<String, List<String>> tagsFor;

  /// recordingId → speaker id → colour index.
  final Map<String, Map<String, int>> speakerOrder;

  /// Transcript hits for [query] are still loading.
  final bool waiting;
  final VoidCallback onPickFolder;
  final VoidCallback onPickSpeaker;
  final VoidCallback onPickTag;
  final VoidCallback onClearFilters;
  final VoidCallback onClearFiltersFromEmpty;
  final VoidCallback onClearRecent;
  final ValueChanged<String> onPickRecent;

  /// null: nothing to ask about.
  final VoidCallback? onAsk;
  final ValueChanged<SearchHit> onOpen;
  final void Function(SearchHit hit, TranscriptSegment line) onLine;

  /// The title of the recording "Just “…”" asks ([askHoloTarget]); null
  /// when nothing is transcribed yet.
  final String? askTitle;

  /// Where the Ask row looks, and the chips to change it (none when empty).
  final LibraryScope askScope;
  final List<LibraryScope> askScopes;
  final ValueChanged<LibraryScope>? onAskScope;

  /// "Just “[justTitle]”": the one recording's Chat; null hides it.
  final VoidCallback? onAskJust;

  /// The recording "Just “…”" asks: the best transcribed hit inside the
  /// filters and the days chip, else the newest there; null hides the row.
  final String? justTitle;

  /// Questions asked across recordings so far; with [onOpenAskHistory], a
  /// row before typing reopens them (0 hides it).
  final int askedAcross;
  final VoidCallback? onOpenAskHistory;

  /// Before typing, an "Ask holo" card (where the typed question's Ask row
  /// goes, so nothing moves) opens a clean Ask page looking in the filters
  /// (all recordings without any); null hides it. With filters it shows
  /// while some recording matches them.
  final ValueChanged<LibraryScope>? onAskNew;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final q = query;
    final children = <Widget>[_chips(context)];

    if (q.isEmpty && !filters.active) {
      if (onAskNew != null) {
        children.add(_AskRow(query: null, target: askTitle, scope: const LibraryScope.all(), onTap: () => onAskNew!(const LibraryScope.all())));
      }
      if (askedAcross > 0 && onOpenAskHistory != null) {
        children.add(_AskHistoryRow(count: askedAcross, onTap: onOpenAskHistory!));
      }
      if (recent.isEmpty) {
        children.add(
          const SmallEmptyState(
            title: 'Search everything',
            body: 'Find recordings by title or tag, or any word that was said.',
          ),
        );
      } else {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s3, HoloSpace.s2, 0),
            child: Row(
              children: [
                Expanded(child: Text('RECENT SEARCHES', style: type.sectionLabel)),
                HoloPressable(
                  semanticLabel: 'Clear recent searches',
                  onTap: onClearRecent,
                  scale: .96,
                  focusRadius: HoloRadius.pill,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
                    alignment: Alignment.center,
                    child: Text(
                      'Clear',
                      style: type.secondary.copyWith(color: h.accentText, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        for (final r in recent) {
          children.add(
            HoloPressable(
              semanticLabel: 'Search again for $r',
              onTap: () => onPickRecent(r),
              scale: HoloMotionFixes.rowPressScale,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.homeSide),
                child: Row(
                  children: [
                    HoloIcon(HoloIcons.history, size: 18, color: h.textSubtle),
                    const SizedBox(width: HoloSpace.s3),
                    Expanded(
                      child: Text(r, maxLines: 1, overflow: TextOverflow.ellipsis, style: type.body),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
      }
      return ListView(padding: const EdgeInsets.only(bottom: 120), children: children);
    }

    final nLines = hits.fold<int>(0, (n, x) => n + x.lines.length);

    if (q.isNotEmpty) {
      children.add(_AskRow(query: q, target: askTitle, scope: askScope, onTap: onAsk));
      if (askTitle != null) {
        if (onAskScope != null && askScopes.isNotEmpty) {
          children.add(LibraryScopeChips(
            options: askScopes,
            selected: askScope,
            onSelect: onAskScope!,
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
          ));
        }
        if (onAskJust != null && justTitle != null) children.add(_AskJustRow(title: justTitle!, onTap: onAskJust!));
      }
    } else if (onAskNew != null && (hits.isNotEmpty || waiting)) {
      // Filters, nothing typed: the card asks in them.
      final scope = LibraryScope.filters(folder: filters.folder, tag: filters.tag, speaker: filters.speaker);
      children.add(_AskRow(query: null, target: askTitle, scope: scope, onTap: () => onAskNew!(scope)));
    }

    if (hits.isEmpty && !waiting && q.isNotEmpty && askTitle != null) {
      // r11: the live Ask row above still answers the question, so no big
      // "No matches" empty state under it; the count line says it instead.
      // The filters' own Clear sits in the chip row.
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s2, HoloSpace.homeSide, HoloSpace.s1),
          child: Semantics(
            liveRegion: true,
            child: Text(
              filters.active ? 'No recordings in these filters contain “$q”' : 'No recordings contain “$q”',
              style: type.caption.copyWith(fontWeight: FontWeight.w400),
            ),
          ),
        ),
      );
    } else if (hits.isEmpty && !waiting) {
      children.add(
        SmallEmptyState(
          title: q.isNotEmpty ? 'No matches for “$q”' : 'Nothing matches these filters',
          body: q.isNotEmpty
              ? 'Check the spelling, or try a word someone said in the recording.'
              : 'Try another folder, speaker or tag.',
          actionLabel: filters.active ? 'Clear filters' : null,
          onAction: filters.active ? onClearFiltersFromEmpty : null,
        ),
      );
    } else {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s2, HoloSpace.homeSide, HoloSpace.s1),
          child: Semantics(
            liveRegion: true,
            child: Text(
              waiting && hits.isEmpty
                  ? 'Searching…'
                  : '${plural(hits.length, 'recording')}${q.isNotEmpty && !waiting && nLines > 0 ? ' · ${plural(nLines, 'transcript line')}' : ''}',
              style: type.caption.copyWith(fontWeight: FontWeight.w400),
            ),
          ),
        ),
      );
      if (waiting && hits.isEmpty) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s3, HoloSpace.homeSide, 0),
            child: SkeletonGroup(
              children: [
                for (var i = 0; i < 4; i++)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLine.heading(widthFactor: const [.62, .48, .70, .54][i]),
                      const SizedBox(height: HoloSpace.s2),
                      SkeletonLine(widthFactor: const [.84, .72, .90, .66][i]),
                    ],
                  ),
              ],
            ),
          ),
        );
      }
      // Typed searches show the best 20; filters alone list them all.
      for (var i = 0; i < hits.length && (q.isEmpty || i < 20); i++) {
        children.add(
          _HitNode(
            hit: hits[i],
            query: q,
            tags: tagsFor[hits[i].recording.id] ?? const [],
            first: i == 0,
            speakerOrder: speakerOrder[hits[i].recording.id] ?? const {},
            onOpen: () => onOpen(hits[i]),
            onLine: (s) => onLine(hits[i], s),
          ),
        );
      }
    }
    return ListView(padding: const EdgeInsets.only(bottom: 120), children: children);
  }

  Widget _chips(BuildContext context) {
    final h = context.holo;
    Widget chip(HoloIcons ic, String label, String? value, VoidCallback onTap) {
      final on = value != null;
      return HoloPressable(
        semanticLabel: on ? '$label: $value' : label,
        onTap: onTap,
        scale: .96,
        focusRadius: HoloRadius.pill,
        // `.chip`: a 44 tap target whose fill is 36 tall (4 px transparent
        // border top and bottom); icon, label and chevron 18, 6 apart.
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 36, maxWidth: 180),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4),
            decoration: BoxDecoration(
              color: on ? h.pill : h.surface,
              borderRadius: BorderRadius.circular(HoloRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HoloIcon(ic, size: 18, color: on ? h.onPill : h.textMuted),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    value ?? label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: h.textStyles.secondary.copyWith(
                      color: on ? h.onPill : h.textMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                HoloIcon(HoloIcons.chevDown, size: 18, color: on ? h.onPill : h.textMuted),
              ],
            ),
          ),
        ),
      );
    }

    // r11: a Wrap, not a sideways list, so no chip runs off the screen edge
    // (Tag was cut off at 412 dp); narrow screens and large text get a
    // second line.
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s2, HoloSpace.homeSide, HoloSpace.s1),
      child: Wrap(
        spacing: HoloSpace.s2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          chip(HoloIcons.folder, 'Folder', filters.folder, onPickFolder),
          chip(HoloIcons.users, 'Speaker', filters.speaker == null ? null : TranscriptContext.nameFor(filters.speaker!, filters.speaker!), onPickSpeaker),
          chip(HoloIcons.tag, 'Tag', filters.tag, onPickTag),
          if (filters.active)
            HoloPressable(
              semanticLabel: 'Clear filters',
              onTap: onClearFilters,
              scale: .96,
              focusRadius: HoloRadius.pill,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HoloIcon(HoloIcons.close, size: 16, color: h.textSubtle),
                    const SizedBox(width: 4),
                    Text('Clear', style: h.textStyles.caption.copyWith(color: h.textSubtle)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Ask holo: “q”": accent-tinted panel with a 1 px
/// accent@24 % inset ring, 60 dp, always live while there is a query. The
/// line under it says where it looks: "Across all recordings, with
/// sources"; with nothing transcribed it says so. Before typing ([query]
/// null) it reads just "Ask holo".
class _AskRow extends ConsumerWidget {
  const _AskRow({required this.query, required this.target, required this.scope, required this.onTap});
  final String? query;
  final String? target;
  final LibraryScope scope;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 1.1.8: no cloud key for Ask (or AI runs on this phone only): the row
    // says so; the Ask page it opens explains, with Add key. Never in the
    // cloud (1.1.7).
    final lock = ref.watch(cloudLockProvider);
    final locked = lock != null;
    final h = context.holo;
    final type = h.textStyles;
    final t = target;
    final query = this.query;
    final ask = query == null ? 'Ask holo' : 'Ask holo: $query';
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s4, HoloSpace.s1),
      child: HoloPressable(
        semanticLabel: t == null
            ? '$ask. Transcribe a recording first to ask about it'
            : locked
                ? '$ask. ${CloudLockCard.titleFor(lock, ask: true)}'
                : '$ask. ${scope.across}, with sources',
        onTap: onTap,
        scale: .98,
        focusRadius: HoloRadius.panel,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s2, HoloSpace.s3, HoloSpace.s2),
          decoration: BoxDecoration(
            color: Color.alphaBlend(h.accent.withValues(alpha: .09), h.background),
            borderRadius: BorderRadius.circular(HoloRadius.panel),
            border: Border.all(color: h.accent.withValues(alpha: .24)),
          ),
          child: Row(
            children: [
              const HoloLogo(size: 22, gradient: true),
              const SizedBox(width: HoloSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Only the query ellipsizes; "Ask holo:" and the closing
                    // quote always show. When large text leaves the query under
                    // ~5 characters of room, it moves to its own line.
                    if (query == null)
                      Text('Ask holo', style: type.rowTitle.copyWith(height: 1.3))
                    else
                      LayoutBuilder(
                        builder: (context, c) {
                          final style = type.rowTitle.copyWith(height: 1.3);
                          final prefix = Text('Ask holo: ', maxLines: 1, softWrap: false, style: style);
                          final rest = Row(
                            children: [
                              Flexible(
                                child: Text('“$query', maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                              ),
                              Text('”', maxLines: 1, softWrap: false, style: style),
                            ],
                          );
                          final tp = TextPainter(
                            text: TextSpan(text: 'Ask holo: “abcd…”', style: style),
                            textDirection: Directionality.of(context),
                            textScaler: MediaQuery.textScalerOf(context),
                            maxLines: 1,
                          )..layout();
                          final fits = tp.width <= c.maxWidth;
                          tp.dispose();
                          if (fits) {
                            return Row(
                              children: [
                                prefix,
                                Expanded(child: rest),
                              ],
                            );
                          }
                          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [prefix, rest]);
                        },
                      ),
                    () {
                      final style = type.caption.copyWith(fontWeight: FontWeight.w400, color: h.textMuted);
                      if (t == null) return Text('Transcribe a recording first to ask about it', style: style);
                      if (lock != null) return Text(CloudLockCard.titleFor(lock, ask: true), style: style);
                      // One text run that wraps, so large text can't cut it
                      // into "Across all… , with sources".
                      return Text('${scope.across}, with sources', maxLines: 2, overflow: TextOverflow.ellipsis, style: style);
                    }(),
                  ],
                ),
              ),
              HoloIcon(HoloIcons.chevRight, size: 20, color: h.accentText),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Just “Weekly sync”" under the scope chips: asks only the best-matching
/// recording, in its own Chat (the Ask row's job before 1.1.3).
/// Before typing: "Your questions across recordings · 3 questions", which
/// opens the library chat with no question, to read the answers again or
/// follow one up.
class _AskHistoryRow extends StatelessWidget {
  const _AskHistoryRow({required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final sub = plural(count, 'question');
    return HoloPressable(
      semanticLabel: 'Your questions across recordings, $sub',
      onTap: onTap,
      scale: HoloMotionFixes.rowPressScale,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.homeSide, vertical: HoloSpace.s2),
        child: Row(
          children: [
            HoloIcon(HoloIcons.chat, size: 20, color: h.accentText),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Your questions across recordings', style: type.body.copyWith(fontWeight: FontWeight.w600)),
                  Text.rich(HoloType.tabularDigits(sub, type.caption.copyWith(fontWeight: FontWeight.w400))),
                ],
              ),
            ),
            HoloIcon(HoloIcons.chevRight, size: 20, color: h.accentText),
          ],
        ),
      ),
    );
  }
}

class _AskJustRow extends StatelessWidget {
  const _AskJustRow({required this.title, required this.onTap});
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final name = title.trim().isEmpty ? 'Untitled' : title;
    final style = h.textStyles.secondary.copyWith(color: h.accentText, fontWeight: FontWeight.w600);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
        child: HoloPressable(
          semanticLabel: 'Ask just “$name”, in its own chat',
          onTap: onTap,
          scale: .96,
          focusRadius: HoloRadius.pill,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text('Just “$name', maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
                Text('”', maxLines: 1, softWrap: false, style: style),
                const SizedBox(width: 2),
                HoloIcon(HoloIcons.chevRight, size: 16, color: h.accentText),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HitNode extends StatelessWidget {
  const _HitNode({
    required this.hit,
    required this.query,
    required this.tags,
    required this.first,
    required this.speakerOrder,
    required this.onOpen,
    required this.onLine,
  });
  final SearchHit hit;
  final String query;
  final List<String> tags;
  final bool first;
  final Map<String, int> speakerOrder;
  final VoidCallback onOpen;
  final ValueChanged<TranscriptSegment> onLine;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    final r = hit.recording;
    final meta = StringBuffer('${formatDay(r.createdAt)} · ${formatDuration(r.durationMs)} · ${r.folder}');
    if (tags.isNotEmpty) meta.write(' · ${tags.join(', ')}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!first)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HoloSpace.homeSide),
            child: ColoredBox(color: h.line, child: const SizedBox(height: 1)),
          ),
        HoloPressable(
          semanticLabel: '${r.title}, $meta',
          onTap: onOpen,
          scale: HoloMotionFixes.rowPressScale,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.fromLTRB(HoloSpace.homeSide, HoloSpace.s3, HoloSpace.homeSide, HoloSpace.s2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HighlightedText(text: r.title, query: query, style: type.rowTitle, maxLines: 1),
                const SizedBox(height: 2),
                Text(
                  meta.toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.caption.copyWith(fontWeight: FontWeight.w400),
                ),
              ],
            ),
          ),
        ),
        // The kids: a 1.5 px rail on the left, speaker
        // hits, then "Summary" snippets, then "N more matches ›".
        if (hit.lines.isNotEmpty || hit.bullets.isNotEmpty || hit.more > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: HoloSpace.s2),
            child: Stack(
              children: [
                Positioned(
                  left: HoloSpace.homeSide + 3,
                  top: 8,
                  bottom: 16,
                  child: Container(
                    width: 1.5,
                    decoration: BoxDecoration(color: h.line, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: HoloSpace.homeSide + 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final s in hit.lines.take(3))
                        _Kid(
                          semantics:
                              '${TranscriptContext.displayName(s)} at ${TranscriptContext.timestamp(s.startMs)}: ${s.segmentText}',
                          onTap: () => onLine(s),
                          leading: Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: h.speakerInk(h.speakerColorAt(speakerOrder[s.speakerId] ?? 0)),
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: h.speakerColorAt(speakerOrder[s.speakerId] ?? 0).withValues(alpha: .18),
                                    spreadRadius: 3,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          who: TranscriptContext.displayName(s),
                          time: TranscriptContext.timestamp(s.startMs),
                          text: snippetAround(s.segmentText, query),
                          query: query,
                        ),
                      for (final b in hit.bullets.take(2))
                        _Kid(
                          semantics: 'Summary: $b',
                          onTap: onOpen,
                          leading: const Padding(
                            padding: EdgeInsets.only(top: 1),
                            child: SizedBox(width: 14, child: Center(child: HoloLogo(size: 14, gradient: true))),
                          ),
                          who: 'Summary',
                          text: snippetAround(b, query),
                          query: query,
                        ),
                      if (hit.more > 0)
                        HoloPressable(
                          semanticLabel: '${plural(hit.more, 'more match', 'more matches')} in this recording',
                          onTap: hit.lines.isNotEmpty ? () => onLine(hit.lines.first) : onOpen,
                          scale: .98,
                          focusRadius: HoloRadius.pill,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 44),
                            padding: const EdgeInsets.fromLTRB(HoloSpace.s2, 0, HoloSpace.homeSide, 0),
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    '${plural(hit.more, 'more match', 'more matches')} in this recording',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: type.caption.copyWith(color: h.accentText, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                HoloIcon(HoloIcons.chevRight, size: 16, color: h.accentText),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One kid row (`.hs-kid`): leading glyph · who [· time] · a 2-line snippet.
class _Kid extends StatelessWidget {
  const _Kid({
    required this.semantics,
    required this.onTap,
    required this.leading,
    required this.who,
    this.time,
    required this.text,
    required this.query,
  });
  final String semantics;
  final VoidCallback onTap;
  final Widget leading;
  final String who;
  final String? time;
  final String text;
  final String query;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return HoloPressable(
      semanticLabel: semantics,
      onTap: onTap,
      scale: HoloMotionFixes.rowPressScale,
      focusRadius: HoloRadius.control,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.fromLTRB(HoloSpace.s2, HoloSpace.s2, HoloSpace.homeSide, HoloSpace.s2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            leading,
            const SizedBox(width: HoloSpace.s2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          who,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type.caption.copyWith(color: h.textMuted, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (time != null) ...[
                        const SizedBox(width: HoloSpace.s2),
                        Text(
                          time!,
                          style: HoloType.tabular(
                            type.caption,
                          ).copyWith(color: h.textMuted, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 1),
                  HighlightedText(
                    text: text,
                    query: query,
                    style: type.secondary.copyWith(color: h.textMuted),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Text with every occurrence of [query] tinted `highlight`.
class HighlightedText extends StatelessWidget {
  const HighlightedText({super.key, required this.text, required this.query, required this.style, this.maxLines});
  final String text;
  final String query;
  final TextStyle style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style);
    final lower = text.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (true) {
      final i = lower.indexOf(q, start);
      if (i < 0) {
        spans.add(TextSpan(text: text.substring(start)));
        break;
      }
      if (i > start) spans.add(TextSpan(text: text.substring(start, i)));
      spans.add(
        TextSpan(
          text: text.substring(i, i + q.length),
          style: TextStyle(backgroundColor: h.highlight, fontWeight: FontWeight.w600, color: h.text),
        ),
      );
      start = i + q.length;
    }
    return Text.rich(
      TextSpan(children: spans),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}
