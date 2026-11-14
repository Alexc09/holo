// Help demo: in search, set a Tag filter, type a question and tap Ask holo:
// the Ask page opens and answers at once in that tag. Then New question,
// and select and delete past questions ("Ask across recordings", 1.1.3).
//
// Laid out on the 384 × 683 DemoPhone, as home_screen and library_chat_screen
// lay out their pages: search (the bar, then the search body), and on the
// Ask pages the top bar, on the New question page the "Look in" chips with
// the line under them and the page text, in a conversation the pinned read
// line, on Past questions the list, and the composer 12 dp from the bottom
// (not on Past questions). The stage shows [_view] dp of the phone (a little
// smaller) and glides (500 ms) between the top of the phone (bars, chips,
// lists) and the bottom (composer, toast).
// - Search with an empty box: the filter chips, the "Ask holo / Across all
//   recordings, with sources" card, "Your questions across recordings · 3
//   questions" and recent searches. When Tag is cut off at the edge (large
//   text) the finger first drags the chips along to show it.
// - Tag ▾: the Tag list rises from the bottom edge (showHoloContextSheet:
//   260 ms on the drawer curve, the strong scrim with it): Any tag ✓, then
//   each tag with its count (budget · 3 recordings, clients, hiring, …; the
//   list runs on below the stage). budget: the list sinks (200 ms); the chip
//   turns into "budget" with Clear beside it, the card says "Across
//   recordings tagged #budget, with sources" and the three are listed.
// - The question is typed into the search box (no keyboard: the short stage
//   has no room for it). The Ask row follows: "Ask holo: “What did we…”" /
//   "Across recordings tagged #budget, with sources", the scope chips under
//   it with budget picked, then Just “Budget review”; under them
//   "Searching…" until the typing settles, then "No matches for “…”" (no
//   line holds the whole question).
// - A tap on the Ask row pushes the Ask page (the app's page change: search
//   fades out in the first 40 %, the page fades in from t .2, rising 8 dp
//   from .985, 260 ms), and it sends at once (no Send tap): the question
//   rises in (300 ms, 12 dp), the pinned line says what it searches, then,
//   once the three are chosen (under the read-all limit: all of them, no
//   picking call), two lines: "Read all 3 recordings tagged #budget ›" and,
//   muted, "Follow-ups use these 3" with New question beside it (under it
//   when it doesn't fit); the composer asks "Ask a follow-up". The answer
//   streams in, then shows its source numbers, two source cards from two
//   recordings and the model · cost line.
// - New question: the clean page, budget still picked ("Searches 3
//   recordings tagged #budget"), with "Past questions (3)". A tap opens Past
//   questions (the app swaps the page in place): "4 questions · $… so far"
//   and the three conversations, newest first.
// - Holding one (500 ms, the row pressed to .98) starts selecting: the
//   checkboxes slide in (300 ms), the row tints (160 ms), the chevrons go
//   and the bar becomes ✕ · "1 selected" · Delete. A tap on a second row:
//   "2 selected". Delete: the two rows go, the bar is back, and "Deleted 2
//   questions" comes up 24 dp above the bottom with Undo (its ring drains
//   over the toast's 5 s); the stage glides down to it and back up to the
//   one question left.
// - The loop then fades back to the start (400 ms).
//
// Real widgets: HomeSearchBar and HomeSearchResults (the filter chips, the
// Ask holo card and row, the scope chips, Just “…”, the Your questions row,
// recent searches, the hits and the empty states), LibraryLookInChips (with
// LibraryScope's coverage, readParts and hints), HoloIconButton,
// HoloTextButton, HoloIcon, SmallEmptyState, UserBubble, AiAnswer
// (CitationMarker, SourcesList), ChatComposer (model chip, send/stop),
// GlassSurface, HoloGrabHandle and the toast ([DemoToast]). Stand-ins for
// library_chat_screen's private parts: the top bar, the select bar, the
// coverage line, the pinned read bar, the Past questions entry, header and
// rows; holo_context_sheet's sheet and rows (a route in the app); the page
// change; the list's stick-to-the-end scroll (laid out from the clock, no
// ScrollController); the rise-in and the typing. The chips' drag moves only
// search's own chip row (its ScrollPosition), never the Help page.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/constants.dart';
import '../../../core/utils/pricing.dart';
import '../../../core/widgets/full_screen_overlay.dart' show HoloGrabHandle;
import '../../../core/widgets/glass_surface.dart';
import '../../../core/widgets/glass_toasts.dart' show ToastKind;
import '../../../core/widgets/holo_icon.dart';
import '../../chat/services/library_ask.dart';
import '../../chat/widgets/chat_bubbles.dart';
import '../../chat/widgets/chat_composer.dart';
import '../../chat/widgets/citation_layout.dart';
import '../../chat/widgets/library_scope_chips.dart';
import '../../home/widgets/home_empty_state.dart' show SmallEmptyState;
import '../../home/widgets/home_formatting.dart' show SearchHit, formatDay, plural;
import '../../home/widgets/home_search.dart' show HomeSearchResults, SearchFilters;
import '../../home/widgets/home_top_bar.dart' show HomeSearchBar;
import '../../settings/widgets/settings_kit.dart' show HoloIconButton;
import '../../transcription/widgets/transcript_states.dart' show HoloTextButton;
import 'chat_demo.dart' show DemoFind;
import 'demo_kit.dart';

class AskDemo extends StatelessWidget {
  const AskDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: in search, a finger taps Tag and picks budget. It types “What did we decide on the budget?”, and '
      'the row under the box says Ask holo, Across recordings tagged #budget, with sources. One tap opens Ask across '
      'recordings and it answers right away, with sources from two recordings, under the line Read all 3 recordings '
      'tagged #budget, Follow-ups use these 3. New question opens a clean page with Past questions (3). There it '
      'holds one question and taps another, 2 selected, then Delete: Deleted 2 questions, with Undo.';

  static const question = 'What did we decide on the budget?';

  @override
  Widget build(BuildContext context) => DemoLoop(
    period: const Duration(milliseconds: _T.period),
    keyFrame: _T.keyFrame,
    active: active,
    semanticsLabel: semantics,
    builder: (context, clock) => _Stage(clock: clock),
  );
}

/// The timeline (ms). Taps land 120 ms after the finger goes down.
abstract final class _T {
  static const period = 16500;
  static const sheetIn = 260.0, sheetOut = 200.0, glide = 500.0, pageIn = 260.0;
  static const swipeDown = 750.0, swipeEnd = 1150.0; // the chips dragged along (only when they run past the edge)
  static const tagDown = 1900.0, tagUp = tagDown + 120; // the Tag list opens
  static const budgetDown = 2800.0, budgetUp = budgetDown + 120; // picked; the list sinks
  static const typeA = 3500.0, typeB = 4600.0, searched = typeB + 300; // typed in search
  static const askDown = 5500.0, askUp = askDown + 120; // Ask holo: “…”: the Ask page, sent at once
  static const chosen = askUp + 500; // the three are chosen: the read line
  static const glide1 = 6300.0; // down to the answer and the composer
  static const streamA = 6400.0, streamB = 7400.0, answered = 7550.0;
  static const glide2 = 8300.0; // up to the pinned line
  static const newDown = 9300.0, newUp = newDown + 120; // the clean page
  static const pastDown = 10300.0, pastUp = pastDown + 120; // Past questions
  static const holdDown = 11100.0, holdUp = holdDown + 500; // held: selecting, 1 selected
  static const tapDown = 12200.0, tapUp = tapDown + 120; // 2 selected
  static const deleteDown = 13000.0, deleteUp = deleteDown + 120; // deleted; the toast
  static const glide3 = deleteUp; // down to the toast
  static const glide4 = 14600.0; // back up to the list
  static const resetA = 15700.0, resetB = 16100.0;

  /// Reduced motion: search narrowed to #budget with the question typed,
  /// the finger on its Ask holo row.
  static const keyFrame = askDown + 60;
}

/// How much of the phone the stage shows, and the two windows on it.
const double _view = 520;
const double _topUp = 0;
final double _topDown = DemoPhone.screen.height - _view;

final _model = AppConstants.availableModels.firstWhere((m) => m.id == AppConstants.defaultChatModel);

const _budget = LibraryScope.filters(tag: 'budget');
const _folders = ['Default', 'Work', 'Personal'];

/// As the Tag ▾ list gives them (by name).
const _tagCounts = {'budget': 3, 'clients': 6, 'hiring': 5, 'roadmap': 4, 'travel': 2};

const _answer =
    'You agreed to keep the Q4 budget at \$40,000 and move \$5,000 from travel to hiring.\n'
    'Megan will send the updated budget sheet by Friday.';

const _sources = [
  CitedLine(
    number: 1,
    segmentId: 412,
    orderIndex: 41,
    startMs: (12 * 60 + 40) * 1000,
    speakerId: 'B',
    speaker: 'Jake',
    text: 'Let’s keep the total at forty thousand and move five from travel to hiring.',
    recordingId: 'budget-review',
    recordingTitle: 'Budget review',
  ),
  CitedLine(
    number: 2,
    segmentId: 977,
    orderIndex: 63,
    startMs: (21 * 60 + 5) * 1000,
    speakerId: 'A',
    speaker: 'Megan',
    text: 'I’ll send the updated budget sheet by Friday.',
    recordingId: 'q4-planning',
    recordingTitle: 'Q4 planning',
  ),
];

/// Three recordings' transcripts, about 70,000 characters (the composer's
/// estimate and the answer's cost).
const _scopeChars = 70000;
final double _cost = ApiPricing.calculateChatCost(_model.id, _scopeChars ~/ 4 + 400, 300);

/// Search's recent searches.
const _recent = ['budget', 'Megan'];

/// The three recordings tagged #budget, newest first (search's hits for the
/// Tag filter), and their tags.
final _budgetHits = [
  for (final r in [
    demoRecording('budget-review', 'Budget review', folder: 'Work', minutes: 34, hour: 10),
    demoRecording('q4-planning', 'Q4 planning', folder: 'Work', minutes: 41, daysAgo: 2, hour: 14),
    demoRecording('vendor-call', 'Vendor call', folder: 'Work', minutes: 16, daysAgo: 5, hour: 11),
  ])
    SearchHit(recording: r, inTitle: false, lines: const [], bullets: const []),
];
const _hitTags = {
  'budget-review': ['budget', 'clients'],
  'q4-planning': ['budget', 'roadmap'],
  'vendor-call': ['budget'],
};

/// The earlier conversations, newest first (each one's first question, its
/// scope label, days ago, its questions and their cost), before this one.
final _earlier = [
  (question: 'Who is joining the design team?', scope: 'hiring', daysAgo: 1, questions: 1, cost: _cost * .8),
  (question: 'What did clients ask for this month?', scope: 'Last 30 days', daysAgo: 3, questions: 2, cost: _cost * 2.6),
];

/// Past questions' rows: this one (from New question on), then [_earlier].
List<({String question, String sub})> _pastRows({required bool asked}) {
  final now = DateTime.now();
  String sub(String scope, int daysAgo, int questions) => [
    scope,
    formatDay(DateTime(now.year, now.month, now.day - daysAgo, 10), now: now),
    if (questions > 1) '$questions questions',
  ].join(' · ');
  return [
    if (asked) (question: AskDemo.question, sub: sub(_budget.label, 0, 1)),
    for (final e in _earlier) (question: e.question, sub: sub(e.scope, e.daysAgo, e.questions)),
  ];
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  final _searchKey = GlobalKey();
  final _chipsKey = GlobalKey();
  final _budgetRow = GlobalKey();
  final _newKey = GlobalKey();
  final _pastKey = GlobalKey();
  final _holdRow = GlobalKey();
  final _tapRow = GlobalKey();
  final _barKey = GlobalKey();

  /// How far search's filter chips run past the edge before a filter is set,
  /// their end padding included (up to that, Tag is in view and the finger
  /// needs no drag). Measured after layout.
  double _chipsOver = 0;
  bool get _chipsCut => _chipsOver > HoloSpace.homeSide;

  /// 0 = the top of the phone, 1 = the bottom.
  static double _down(DemoClock t) {
    double g(double at) => t.span(at, at + _T.glide, Curves.easeInOutCubic);
    if (t.ms < _T.glide2) return g(_T.glide1);
    if (t.ms < _T.glide3) return 1 - g(_T.glide2);
    if (t.ms < _T.glide4) return g(_T.glide3);
    return 1 - g(_T.glide4);
  }

  /// Search's filter chip row (HomeSearchResults' horizontal ListView).
  ScrollPosition? _chips() {
    final root = _searchKey.currentContext;
    if (root is! Element) return null;
    ScrollPosition? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is ScrollableState) {
        final s = e.state as ScrollableState;
        if (axisDirectionToAxis(s.widget.axisDirection) == Axis.horizontal) {
          found = s.position;
          return;
        }
      }
      e.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  /// After layout: the finger's drag scrolls the chip row along with it
  /// (the row only; the Help page never moves). The reduced-motion still
  /// leaves it at the start.
  void _syncChips(DemoClock t) {
    if (!mounted || t.still) return;
    final p = _chips();
    if (p == null || !p.hasContentDimensions) return;
    if (t.ms < _T.swipeDown) _chipsOver = p.maxScrollExtent;
    final to = _chipsCut ? _chipsOver * t.span(_T.swipeDown, _T.swipeEnd, HoloMotion.inOut) : 0.0;
    if ((p.pixels - to).abs() > .5) p.jumpTo(to.clamp(0.0, p.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    const screen = DemoPhone.screen;
    // At the end Past questions fades back to where the loop starts.
    final reset = t.span(_T.resetA, _T.resetB);
    if (t.ms < _T.askUp) WidgetsBinding.instance.addPostFrameCallback((_) => _syncChips(t));

    Widget phone(DemoClock c, {required bool keyed}) => DemoPhone(
      top: _topUp + (_topDown - _topUp) * _down(c),
      view: _view,
      child: SizedBox.fromSize(
        size: screen,
        child: _Screen(
          clock: c,
          searchKey: keyed ? _searchKey : null,
          chipsKey: keyed ? _chipsKey : null,
          budgetRow: keyed ? _budgetRow : null,
          newKey: keyed ? _newKey : null,
          pastKey: keyed ? _pastKey : null,
          holdRow: keyed ? _holdRow : null,
          tapRow: keyed ? _tapRow : null,
          barKey: keyed ? _barKey : null,
        ),
      ),
    );

    bool isText(Widget w, String s) => w is Text && w.data == s;
    // The Ask row's chevron: the first › in search (the chips' are ▾).
    bool isAskChevron(Widget w) => w is HoloIcon && w.icon == HoloIcons.chevRight;

    return ExcludeFocus(
      child: Stack(
        children: [
          if (reset <= 0)
            phone(t, keyed: true)
          else ...[
            phone(DemoClock(0, still: t.still), keyed: false),
            Opacity(opacity: 1 - reset, child: phone(t, keyed: true)),
          ],
          Positioned.fill(
            child: DemoFingerLayer(
              clock: t,
              moves: [
                // The chips run past the edge: drag them along to show Tag
                // (the finger stays on the Folder chip as it moves).
                if (_chipsCut)
                  FingerMove(
                    from: DemoFind(_searchKey, (w) => isText(w, 'Folder'), nudge: const Offset(10, 110)),
                    to: DemoFind(_searchKey, (w) => isText(w, 'Folder'), nudge: const Offset(10, 0)),
                    inA: 200,
                    moveA: 300,
                    moveB: 650,
                    downA: _T.swipeDown,
                    holdB: _T.swipeDown,
                    dragTo: DemoFind(_searchKey, (w) => isText(w, 'Folder'), nudge: const Offset(10, 0)),
                    dragA: _T.swipeDown,
                    dragB: _T.swipeEnd,
                    outA: _T.swipeEnd,
                  ),
                // Tag ▾, in search.
                FingerMove(
                  from: DemoFind(_searchKey, (w) => isText(w, 'Tag'), nudge: const Offset(-30, 120)),
                  to: DemoFind(_searchKey, (w) => isText(w, 'Tag')),
                  inA: 1400,
                  moveA: 1450,
                  moveB: 1800,
                  downA: _T.tagDown,
                  outA: _T.tagUp + 100,
                ),
                // budget, in the Tag list (its right side: the name stays readable).
                FingerMove(
                  from: DemoAnchor.key(_budgetRow, nudge: const Offset(110, 80)),
                  to: DemoAnchor.key(_budgetRow, nudge: const Offset(90, 0)),
                  inA: 2350,
                  moveA: 2450,
                  moveB: 2700,
                  downA: _T.budgetDown,
                  outA: _T.budgetUp + 100,
                ),
                // Ask holo: “…” (by its chevron: the question stays readable).
                FingerMove(
                  from: DemoFind(_searchKey, isAskChevron, nudge: const Offset(-40, 120)),
                  to: DemoFind(_searchKey, isAskChevron, nudge: const Offset(-34, 4)),
                  inA: 4800,
                  moveA: 4900,
                  moveB: 5300,
                  downA: _T.askDown,
                  outA: _T.askUp + 100,
                ),
                // New question.
                FingerMove(
                  from: DemoAnchor.key(_newKey, nudge: const Offset(-20, 110)),
                  to: DemoAnchor.key(_newKey),
                  inA: 8800,
                  moveA: 8900,
                  moveB: 9200,
                  downA: _T.newDown,
                  outA: _T.newUp + 100,
                ),
                // Past questions (3) (toward its end: the count stays readable).
                FingerMove(
                  from: DemoAnchor.key(_pastKey, nudge: const Offset(90, 110)),
                  to: DemoAnchor.key(_pastKey, nudge: const Offset(80, 0)),
                  inA: 9800,
                  moveA: 9900,
                  moveB: 10200,
                  downA: _T.pastDown,
                  outA: _T.pastUp + 100,
                ),
                // Hold the second question (toward its end, off the text).
                FingerMove(
                  from: DemoAnchor.key(_holdRow, nudge: const Offset(110, 110)),
                  to: DemoAnchor.key(_holdRow, nudge: const Offset(120, 0)),
                  inA: 10650,
                  moveA: 10700,
                  moveB: 11000,
                  downA: _T.holdDown,
                  holdB: _T.holdUp,
                  outA: _T.holdUp + 100,
                ),
                // Tap the third.
                FingerMove(
                  from: DemoAnchor.key(_tapRow, nudge: const Offset(120, 90)),
                  to: DemoAnchor.key(_tapRow, nudge: const Offset(120, 0)),
                  inA: 11900,
                  moveA: 11950,
                  moveB: 12100,
                  downA: _T.tapDown,
                  outA: _T.tapUp + 100,
                ),
                // Delete (on its bin, so the word stays readable).
                FingerMove(
                  from: DemoFind(_barKey, _isDelete, nudge: const Offset(-40, 110)),
                  to: DemoFind(_barKey, _isDelete, nudge: const Offset(-34, 0)),
                  inA: 12550,
                  moveA: 12600,
                  moveB: 12900,
                  downA: _T.deleteDown,
                  outA: _T.deleteUp + 100,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

bool _isDelete(Widget w) => w is Text && w.data == 'Delete';

/// The phone at [clock]: search until the Ask row's tap, then the Ask
/// pages. Keys go to the layer the finger uses.
class _Screen extends StatelessWidget {
  const _Screen({
    required this.clock,
    this.searchKey,
    this.chipsKey,
    this.budgetRow,
    this.newKey,
    this.pastKey,
    this.holdRow,
    this.tapRow,
    this.barKey,
  });

  final DemoClock clock;
  final GlobalKey? searchKey, chipsKey, budgetRow, newKey, pastKey, holdRow, tapRow, barKey;

  @override
  Widget build(BuildContext context) {
    final t = clock;
    // HoloPageTransition (push): the page underneath is covered in the
    // first 40 %, the new one fades in from t .2, rising 8 dp from .985.
    final p = t.span(_T.askUp, _T.askUp + _T.pageIn, Curves.linear);
    final cover = const Interval(0, .4, curve: HoloMotion.out).transform(p);
    final enter = const Interval(.2, 1, curve: HoloMotion.nav).transform(p);
    final ask = _Ask(
      clock: t,
      chipsKey: chipsKey,
      newKey: newKey,
      pastKey: pastKey,
      holdRow: holdRow,
      tapRow: tapRow,
      barKey: barKey,
    );
    if (p >= 1) return ask;
    return Stack(
      children: [
        Opacity(opacity: 1 - cover, child: _Search(clock: t, searchKey: searchKey, budgetRow: budgetRow)),
        if (enter > 0)
          Opacity(
            opacity: enter,
            child: Transform.translate(
              offset: Offset(0, 8 * (1 - enter)),
              child: Transform.scale(scale: .985 + .015 * enter, child: ask),
            ),
          ),
      ],
    );
  }
}

/// Search (home_screen's search: HomeSearchBar over HomeSearchBody, here
/// HomeSearchResults fed fixture data) at [clock]: the empty box, the Tag
/// list, the budget filter, then the question typed.
class _Search extends StatelessWidget {
  const _Search({required this.clock, this.searchKey, this.budgetRow});
  final DemoClock clock;
  final GlobalKey? searchKey, budgetRow;

  @override
  Widget build(BuildContext context) {
    final t = clock;
    final h = context.holo;
    final picked = t.after(_T.budgetUp);
    final typed = t.after(_T.typeA)
        ? AskDemo.question.substring(0, (AskDemo.question.length * t.span(_T.typeA, _T.typeB, Curves.linear)).round())
        : '';
    final q = typed.trim();
    // HomeSearchBody's filters, and the Ask row following them.
    final filters = picked ? const SearchFilters(tag: 'budget') : const SearchFilters();
    final scope = picked ? _budget : const LibraryScope.all();

    // The Tag list: rises 260 ms, sinks 200 ms after the pick.
    final tagSheet = t.ms < _T.budgetUp
        ? t.span(_T.tagUp, _T.tagUp + _T.sheetIn, HoloMotion.drawer)
        : 1 - t.span(_T.budgetUp, _T.budgetUp + _T.sheetOut, HoloMotion.out);

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HomeSearchBar(query: typed, onChanged: (_) {}, onSubmitted: (_) {}, onClose: () {}),
            Expanded(
              child: KeyedSubtree(
                key: searchKey,
                child: HomeSearchResults(
                  query: q,
                  filters: filters,
                  recent: _recent,
                  // The filter alone lists its three; no line holds the
                  // whole question.
                  hits: picked && q.isEmpty ? _budgetHits : const [],
                  tagsFor: picked ? _hitTags : const {},
                  speakerOrder: const {},
                  // Each keystroke searches again: "Searching…" until it settles.
                  waiting: q.isNotEmpty && t.ms < _T.searched,
                  askTitle: 'Budget review',
                  justTitle: 'Budget review',
                  askScope: scope,
                  askScopes: libraryScopeOptions(filters: picked ? _budget : null),
                  onAskScope: (_) {},
                  onAskJust: () {},
                  askedAcross: _earlier.fold<int>(0, (n, e) => n + e.questions),
                  onOpenAskHistory: () {},
                  onAskNew: (_) {},
                  onPickFolder: () {},
                  onPickSpeaker: () {},
                  onPickTag: () {},
                  onClearFilters: () {},
                  onClearFiltersFromEmpty: () {},
                  onClearRecent: () {},
                  onPickRecent: (_) {},
                  onAsk: () {},
                  onOpen: (_) {},
                  onLine: (_, _) {},
                ),
              ),
            ),
          ],
        ),
        if (tagSheet > 0) ...[
          Positioned.fill(
            child: ColoredBox(color: h.scrimStrong.withValues(alpha: h.scrimStrong.a * tagSheet)),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: FractionalTranslation(
              translation: Offset(0, 1 - tagSheet),
              child: _Sheet(
                title: 'Tag',
                rows: [
                  _SheetRow(icon: HoloIcons.tag, label: 'Any tag', selected: !picked),
                  for (final e in _tagCounts.entries)
                    _SheetRow(
                      key: e.key == 'budget' ? budgetRow : null,
                      icon: HoloIcons.tag,
                      label: e.key,
                      sub: plural(e.value, 'recording'),
                      selected: picked && e.key == 'budget',
                      press: e.key == 'budget' && t.within(_T.budgetDown, _T.budgetUp + 120) ? 1 : 0,
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The Ask screen (library_chat_screen) at [clock], from search's Ask row:
/// the question sent at once in #budget.
class _Ask extends StatelessWidget {
  const _Ask({
    required this.clock,
    this.chipsKey,
    this.newKey,
    this.pastKey,
    this.holdRow,
    this.tapRow,
    this.barKey,
  });

  final DemoClock clock;
  final GlobalKey? chipsKey, newKey, pastKey, holdRow, tapRow, barKey;

  @override
  Widget build(BuildContext context) {
    final t = clock;
    const scope = _budget;
    // The conversation page, from the Ask row's tap until New question.
    final talking = t.within(_T.askUp, _T.newUp);
    final answered = t.after(_T.answered);
    final sending = talking && !answered;
    final asked = t.after(_T.newUp);
    final pastPage = t.after(_T.pastUp);
    // Selecting on Past questions: from the hold until Delete.
    final selecting = t.within(_T.holdUp, _T.deleteUp);
    final deleted = t.after(_T.deleteUp);
    final selected = <int>{if (t.after(_T.holdUp)) 1, if (t.after(_T.tapUp)) 2};

    final hint = talking ? 'Ask a follow-up' : scope.askHint;

    final List<Widget> page = pastPage
        ? [
            Expanded(
              child: _Past(
                clock: t,
                selecting: selecting,
                selected: selected,
                deleted: deleted,
                holdRow: holdRow,
                tapRow: tapRow,
              ),
            ),
          ]
        : talking
        ? [
            _ReadBar(scope: scope, chosen: t.after(_T.chosen), newKey: newKey),
            Expanded(
              child: _Messages(clock: t, answered: answered),
            ),
          ]
        : [
            KeyedSubtree(
              key: chipsKey,
              child: LibraryLookInChips(
                folders: _folders,
                tagCounts: _tagCounts,
                selected: scope,
                onSelect: _ignore,
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s5),
              ),
            ),
            _CoverageLine(text: scope.coverage(_tagCounts['budget']!)),
            Expanded(child: _Clean(past: _pastRows(asked: asked).length, pastKey: pastKey)),
          ];

    final toast = deleted ? t.span(_T.deleteUp, _T.deleteUp + 320) : 0.0;

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selecting)
              KeyedSubtree(key: barKey, child: _SelectBar(count: selected.length))
            else
              _TopBar(title: pastPage ? 'Past questions' : 'Ask across recordings', menu: pastPage),
            ...page,
            if (!pastPage)
              Padding(
                padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s2, HoloSpace.s3, HoloSpace.s3),
                child: ChatComposer(
                  isSending: sending,
                  enabled: true,
                  hint: hint,
                  estimateWhat: 'per question across these recordings',
                  transcriptChars: _scopeChars,
                  model: _model,
                  onModelChanged: (_) {},
                  onSend: (_) {},
                  onStop: () {},
                ),
              ),
          ],
        ),
        // The toast host: 24 dp above the bottom (no composer to sit above).
        DemoToastSlot(
          bottom: HoloSpace.s6,
          child: DemoToast(
            message: 'Deleted ${plural(2, 'question')}',
            kind: ToastKind.delete,
            undo: true,
            t: toast,
            // The Undo ring drains over the toast's 5 s.
            ring: 1 - t.span(_T.deleteUp, _T.deleteUp + 5000, Curves.linear),
          ),
        ),
      ],
    );
  }
}

void _ignore(LibraryScope _) {}

/// library_chat_screen `_TopBar`: Back, the title, and on Past questions ⋮.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.title, this.menu = false});
  final String title;
  final bool menu;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: HoloSpace.topBar),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s2),
        child: Row(
          children: [
            HoloIconButton(icon: HoloIcons.back, semanticLabel: 'Back', onTap: () {}),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: h.textStyles.barTitle),
              ),
            ),
            if (menu) HoloIconButton(icon: HoloIcons.more, semanticLabel: 'Past questions options', onTap: () {}),
          ],
        ),
      ),
    );
  }
}

/// library_chat_screen `_SelectBar`: ✕, "2 selected", Delete.
class _SelectBar extends StatelessWidget {
  const _SelectBar({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final ink = count == 0 ? h.textSubtle : h.dangerInk;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: HoloSpace.topBar),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HoloSpace.s1, HoloSpace.s2, HoloSpace.s1, HoloSpace.s2),
        child: Row(
          children: [
            HoloIconButton(icon: HoloIcons.close, semanticLabel: 'Stop selecting', onTap: () {}),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s2),
                child: Text.rich(
                  HoloType.tabularDigits('$count selected', h.textStyles.barTitle),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            Container(
              key: const ValueKey('ask-delete'),
              constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HoloIcon(HoloIcons.trash, size: 20, color: ink),
                  const SizedBox(width: HoloSpace.s2),
                  Text('Delete', style: h.textStyles.secondary.copyWith(fontWeight: FontWeight.w600, height: 1.2, color: ink)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// library_chat_screen `_CoverageLine`: "Searches all 48 recordings".
class _CoverageLine extends StatelessWidget {
  const _CoverageLine({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s5, 0, HoloSpace.s5, HoloSpace.s1),
      child: Text.rich(HoloType.tabularDigits(text, h.textStyles.caption.copyWith(color: h.textMuted))),
    );
  }
}

/// library_chat_screen `_ReadBar`, on two lines: what it read ("Read all 3
/// recordings tagged #budget ›", the › joined to the last word) and, muted,
/// "Follow-ups use these 3", with New question right of the last line when
/// it fits, else on its own row. Before the three are chosen, what it
/// searches (no ›, no second line).
class _ReadBar extends StatelessWidget {
  const _ReadBar({required this.scope, required this.chosen, this.newKey});
  final LibraryScope scope;
  final bool chosen;
  final GlobalKey? newKey;

  /// Joins the last two words ("these\u00A03") so a wrap never leaves the
  /// count alone on a line.
  static String _keepLastPair(String s) {
    final i = s.lastIndexOf(' ');
    return i < 0 ? s : '${s.substring(0, i)}\u00A0${s.substring(i + 1)}';
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    final parts = chosen ? scope.readParts(read: 3, of: 3, picked: false) : null;
    final what = parts?.what ?? scope.coverage(3);
    final followStyle = t.secondary.copyWith(color: h.textSubtle);

    final whatText = Text.rich(
      TextSpan(children: [
        HoloType.tabularDigits(what, t.secondary),
        // The no-break space keeps the chevron on the last word's line.
        if (chosen) ...[
          const TextSpan(text: '\u00A0'),
          WidgetSpan(alignment: PlaceholderAlignment.middle, child: HoloIcon(HoloIcons.chevRight, size: 16, color: h.textMuted)),
        ],
      ]),
      key: const ValueKey('ask-read-line'),
    );
    final first = chosen
        ? Container(
            constraints: const BoxConstraints(minHeight: HoloSpace.touchTargetMin),
            alignment: const AlignmentDirectional(-1, .4),
            padding: const EdgeInsetsDirectional.only(end: HoloSpace.s3),
            child: whatText,
          )
        : Padding(padding: const EdgeInsetsDirectional.only(top: HoloSpace.s3, end: HoloSpace.s3), child: whatText);
    final follow = parts == null
        ? null
        : Text.rich(HoloType.tabularDigits(_keepLastPair(parts.followUps), followStyle), key: const ValueKey('ask-read-follow'));
    final button = KeyedSubtree(
      key: newKey,
      child: HoloTextButton(label: 'New question', icon: HoloIcons.plus, onTap: () {}),
    );

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: HoloSpace.s5, end: HoloSpace.s2),
      child: LayoutBuilder(builder: (context, box) {
        // Does the last line fit beside New question on one row?
        final scaler = MediaQuery.textScalerOf(context);
        final dir = Directionality.of(context);
        double width(String text, TextStyle style) {
          final p = TextPainter(text: TextSpan(text: text, style: style), textScaler: scaler, textDirection: dir, maxLines: 1)
            ..layout();
          final w = p.width;
          p.dispose();
          return w;
        }

        // HoloTextButton: 12 dp sides, a 20 dp icon, an 8 dp gap, a 14/600 label.
        final buttonWidth =
            2 * HoloSpace.s3 + 20 + HoloSpace.s2 + width('New question', t.secondary.copyWith(fontWeight: FontWeight.w600, height: 1.2));
        final lastWidth = follow != null ? width(parts!.followUps, followStyle) : width(what, t.secondary) + HoloSpace.s3;
        final beside = lastWidth + HoloSpace.s2 + buttonWidth <= box.maxWidth;
        final buttonRow = Row(mainAxisAlignment: MainAxisAlignment.end, children: [button]);
        Widget besideButton(Widget text) => Row(children: [Expanded(child: text), const SizedBox(width: HoloSpace.s2), button]);

        if (follow == null) {
          return beside ? besideButton(first) : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, buttonRow]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            first,
            if (beside)
              besideButton(follow)
            else ...[
              Padding(padding: const EdgeInsetsDirectional.only(top: HoloSpace.s1, end: HoloSpace.s3), child: follow),
              buttonRow,
            ],
          ],
        );
      }),
    );
  }
}

/// The clean New question page (library_chat_screen `_askBody`): Past
/// questions (N) when there are any, then what a new question does.
class _Clean extends StatelessWidget {
  const _Clean({required this.past, this.pastKey});
  final int past;
  final GlobalKey? pastKey;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        maxHeight: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s2, HoloSpace.s5, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (past > 0)
                // `_PastEntry`.
                Padding(
                  padding: const EdgeInsets.only(top: HoloSpace.s1),
                  child: KeyedSubtree(
                    key: pastKey,
                    child: Container(
                      key: const ValueKey('ask-past-entry'),
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s4, vertical: HoloSpace.s2),
                      decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.panel)),
                      child: Row(
                        children: [
                          HoloIcon(HoloIcons.history, size: 20, color: h.textMuted),
                          const SizedBox(width: HoloSpace.s3),
                          Expanded(
                            child: Text.rich(
                              HoloType.tabularDigits('Past questions ($past)', h.textStyles.body.copyWith(fontWeight: FontWeight.w600)),
                            ),
                          ),
                          HoloIcon(HoloIcons.chevRight, size: 18, color: h.textMuted),
                        ],
                      ),
                    ),
                  ),
                ),
              const SmallEmptyState(
                title: 'Ask across your recordings',
                body:
                    'A new question searches again, so new recordings are included. '
                    'Follow-ups stick to the recordings the first answer read.',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Past questions (library_chat_screen `_pastBody`): "4 questions · $… so
/// far", then each conversation, newest first. Row 1 is held (selecting
/// starts with it), row 2 tapped; Delete takes both.
class _Past extends StatelessWidget {
  const _Past({
    required this.clock,
    required this.selecting,
    required this.selected,
    required this.deleted,
    this.holdRow,
    this.tapRow,
  });
  final DemoClock clock;
  final bool selecting, deleted;
  final Set<int> selected;
  final GlobalKey? holdRow, tapRow;

  @override
  Widget build(BuildContext context) {
    final t = clock;
    final type = context.holo.textStyles;
    final rows = _pastRows(asked: true);
    final questions = 1 + (deleted ? 0 : _earlier.fold<int>(0, (n, e) => n + e.questions));
    final cost = _cost + (deleted ? 0 : _earlier.fold<double>(0, (n, e) => n + e.cost));
    final header = '${plural(questions, 'question')} · ${ApiPricing.formatCost(cost)} so far';
    // The checkboxes slide in (300 ms) once the hold starts selecting.
    final slide = t.span(_T.holdUp, _T.holdUp + 300);
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        maxHeight: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s2, HoloSpace.s5, HoloSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: HoloSpace.s3),
                child: Text.rich(HoloType.tabularDigits(header, type.caption), textAlign: TextAlign.center),
              ),
              for (var i = 0; i < rows.length; i++)
                if (!deleted || !selected.contains(i))
                  Padding(
                    padding: const EdgeInsets.only(bottom: HoloSpace.s2),
                    child: KeyedSubtree(
                      key: i == 1 ? holdRow : (i == 2 ? tapRow : null),
                      child: _PastRow(
                        key: ValueKey('ask-past-row-$i'),
                        question: rows[i].question,
                        sub: rows[i].sub,
                        selecting: selecting,
                        slide: slide,
                        selected: selected.contains(i),
                        tint: switch (i) {
                          1 => t.span(_T.holdUp, _T.holdUp + 160),
                          2 => t.span(_T.tapUp, _T.tapUp + 160),
                          _ => 0,
                        },
                        press: switch (i) {
                          1 => t.pulse(_T.holdDown, _T.holdDown + 90, _T.holdUp, _T.holdUp + 120),
                          2 => t.pulse(_T.tapDown, _T.tapDown + 90, _T.tapUp, _T.tapUp + 120),
                          _ => 0,
                        },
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

/// library_chat_screen `_PastRow`: the first question, then scope · day
/// (· N questions). While selecting a checkbox leads ([slide] 0 → 1 is its
/// slide-in) and the selected row tints ([tint]); [press] is its press
/// (1 → .98).
class _PastRow extends StatelessWidget {
  const _PastRow({
    super.key,
    required this.question,
    required this.sub,
    required this.selecting,
    required this.slide,
    required this.selected,
    required this.tint,
    required this.press,
  });
  final String question, sub;
  final bool selecting, selected;
  final double slide, tint, press;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final t = h.textStyles;
    return Transform.scale(
      scale: 1 - .02 * press,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.fromLTRB(HoloSpace.s4, HoloSpace.s3, HoloSpace.s3, HoloSpace.s3),
        decoration: BoxDecoration(
          color: Color.lerp(h.surface, Color.alphaBlend(h.accentSoft, h.surface), selecting && selected ? tint : 0),
          borderRadius: BorderRadius.circular(HoloRadius.panel),
        ),
        child: Row(
          children: [
            if (selecting)
              ClipRect(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: slide,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: HoloSpace.s3),
                    child: HoloIcon(
                      selected ? HoloIcons.checkboxOn : HoloIcons.checkbox,
                      size: 24,
                      color: selected ? h.accentText : h.textSubtle,
                      checkColor: h.background,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(question, maxLines: 3, overflow: TextOverflow.ellipsis, style: t.body.copyWith(fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text.rich(HoloType.tabularDigits(sub, t.caption)),
                ],
              ),
            ),
            if (!selecting) ...[
              const SizedBox(width: HoloSpace.s2),
              HoloIcon(HoloIcons.chevRight, size: 18, color: h.textMuted),
            ],
          ],
        ),
      ),
    );
  }
}

/// The conversation (library_chat_screen `_threadBody`): the question and
/// the answer (streaming, then finished), each rising in. As the app's
/// ListView sticking to the end: top-aligned while it fits, bottom-aligned
/// once it is taller than the list.
class _Messages extends StatelessWidget {
  const _Messages({required this.clock, required this.answered});
  final DemoClock clock;
  final bool answered;

  @override
  Widget build(BuildContext context) {
    final t = clock;
    final h = context.holo;
    // Each speaker's colour on their own recording's page (Jake speaks
    // second in Budget review, Megan first in Q4 planning).
    final colors = {_sources[0].colorKey: h.speakerColorAt(1), _sources[1].colorKey: h.speakerColorAt(0)};

    Widget rise(double at, Widget child) {
      final r = t.span(at, at + 300);
      return Opacity(
        opacity: r,
        child: Transform.translate(offset: Offset(0, 12 * (1 - r)), child: child),
      );
    }

    final streamed = _answer.substring(0, (_answer.length * t.span(_T.streamA, _T.streamB, Curves.linear)).round());
    final items = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: HoloSpace.s4),
        child: rise(_T.askUp, const UserBubble(text: AskDemo.question)),
      ),
      if (t.after(_T.streamA - 200))
        Padding(
          padding: const EdgeInsets.only(bottom: HoloSpace.s4),
          child: rise(
            _T.streamA - 200,
            answered
                ? AiAnswer(
                    speakerColors: colors,
                    text: _answer,
                    sources: _sources,
                    onCite: (_) {},
                    model: _model.displayName,
                    costUsd: _cost,
                    onReport: (_) {},
                  )
                : AiAnswer(speakerColors: colors, text: streamed, sources: const [], onCite: (_) {}, streaming: true),
          ),
        ),
    ];

    return ClipRect(
      child: CustomSingleChildLayout(
        delegate: const _StickToEnd(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s5, HoloSpace.s3, HoloSpace.s5, HoloSpace.s4),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
        ),
      ),
    );
  }
}

/// Top-aligned while the child fits, else its end at the bottom.
class _StickToEnd extends SingleChildLayoutDelegate {
  const _StickToEnd();

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(minWidth: constraints.maxWidth, maxWidth: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(0, math.min(0, size.height - childSize.height));

  @override
  bool shouldRelayout(_StickToEnd oldDelegate) => false;
}

/// holo_context_sheet's `_ContextSheet`: a glass card 8 dp from the sides
/// and the bottom, r28, the grab handle, the small uppercase title, then
/// the rows.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.title, required this.rows});
  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HoloSpace.s2, 0, HoloSpace.s2, HoloSpace.s2),
      child: GlassSurface(
        strong: true,
        borderRadius: BorderRadius.circular(28),
        shadow: h.shadowFloating,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HoloSpace.s2, 0, HoloSpace.s2, HoloSpace.s2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const HoloGrabHandle(top: HoloSpace.s3),
              Padding(
                padding: const EdgeInsets.fromLTRB(HoloSpace.s3, HoloSpace.s3, HoloSpace.s3, HoloSpace.s1),
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: h.textStyles.sectionLabel.copyWith(letterSpacing: 12 * .06),
                ),
              ),
              ...rows,
            ],
          ),
        ),
      ),
    );
  }
}

/// holo_context_sheet's `_ContextRow`: icon · label (+ sub) · ✓, 55 dp;
/// [press] is its row press (1 → .985).
class _SheetRow extends StatelessWidget {
  const _SheetRow({super.key, required this.icon, required this.label, this.sub, this.selected = false, this.press = 0});
  final HoloIcons icon;
  final String label;
  final String? sub;
  final bool selected;
  final double press;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final type = h.textStyles;
    return Transform.scale(
      scale: 1 - (1 - HoloMotionFixes.rowPressScale) * press,
      child: Container(
        constraints: const BoxConstraints(minHeight: 55),
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3, vertical: HoloSpace.s2),
        decoration: BoxDecoration(color: selected ? h.accentSoft : null, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            HoloIcon(icon, size: 20, color: h.textMuted),
            const SizedBox(width: HoloSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: type.secondary.copyWith(color: h.text, fontWeight: FontWeight.w500),
                  ),
                  if (sub != null)
                    Text(
                      sub!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: type.caption.copyWith(fontWeight: FontWeight.w400),
                    ),
                ],
              ),
            ),
            if (selected) ...[const SizedBox(width: HoloSpace.s2), HoloIcon(HoloIcons.check, size: 20, color: h.accentText)],
          ],
        ),
      ),
    );
  }
}
