// Help demo: pull down at the top of Home to search (D17), as the app does
// it: the whole list (greeting, folders, header, rows) follows the finger
// under the bar while the cue rises from the bar's edge; letting go past the
// line switches to the search screen at once (no fade, HomeScreen swaps its
// body); typing "launch" shows the Ask holo row, "Searching…" with
// skeletons while transcripts are searched (250 ms after the last key), then
// the hits; the back arrow switches back to Home.
//
// Real widgets: Home as [DemoHome] lays it out (HomeTopBar, HomeGreeting,
// FolderChipRail, ListHeader, RecordingListTile rows, the Record pill),
// PullSearchCue driven through its PullToSearch notifiers, HomeSearchBar and
// HomeSearchResults (the search body's chips, recent searches, Ask holo row,
// count line, skeletons and hits, fed fixture lines ranked by the real
// rankSearchHits). Stand-ins: the text caret (the real field is never
// focused here: focus would raise the keyboard on the Help page; the caret
// is drawn where the field's text ends) and the keyboard itself (left out:
// it is the phone's, not holo's). Shown: the top of the phone (DemoPhone).

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../chat/widgets/library_scope_chips.dart';
import '../../home/widgets/home_formatting.dart';
import '../../home/widgets/home_search.dart';
import '../../home/widgets/home_top_bar.dart' show HomeSearchBar;
import '../../home/widgets/pull_search_cue.dart';
import 'demo_home.dart';
import 'demo_kit.dart';

class PullSearchDemo extends StatelessWidget {
  const PullSearchDemo({super.key, this.active = true});
  final bool active;

  static const semantics =
      'Animation: a finger pulls the Home list down until the circle fills and it says Release to search. '
      'On release search opens; typing launch shows the recordings and transcript lines that say it.';

  @override
  Widget build(BuildContext context) => DemoLoop(
        period: const Duration(milliseconds: 9200),
        keyFrame: 2300,
        active: active,
        semanticsLabel: semantics,
        builder: (context, clock) => _Stage(clock: clock),
      );
}

class _Stage extends StatefulWidget {
  const _Stage({required this.clock});
  final DemoClock clock;

  @override
  State<_Stage> createState() => _StageState();
}

class _StageState extends State<_Stage> {
  final _pull = PullToSearch(canStart: () => false, onOpen: () {});
  final _back = GlobalKey();

  static final _rows = <DemoHomeRow>[
    (demoRecording('p1', 'Weekly sync', minutes: 32), demoTranscript('p1', 'Launch moves to May 12 so QA gets a full week.')),
    (demoRecording('p2', 'Call with Sam', minutes: 9, hour: 8), demoTranscript('p2', 'Sam can start the design review on Monday.')),
    (demoRecording('p3', 'Lecture: memory', minutes: 47, daysAgo: 1), demoTranscript('p3', 'Sleep moves new memories into long-term storage.')),
  ];

  // What the transcripts say (the search scans these as the database would).
  static final _lines = <String, List<TranscriptSegment>>{
    'p1': [
      demoSegment(1, 'A', 'Megan', 42, 51, 'Let’s move the launch to May 12 so QA gets a full week.'),
      demoSegment(2, 'B', 'Ben', 65, 72, 'Then the launch email goes out that Monday morning.'),
    ],
    'p2': [
      demoSegment(3, 'A', 'Sam', 190, 199, 'Can the launch slide a week if the review runs long?'),
    ],
  };
  static final _summaries = <String, List<String>>{
    'p1': ['Launch moves to May 12 so QA gets a full week.'],
  };
  static const _speakers = {
    'p1': {'A': 0, 'B': 1},
    'p2': {'A': 0},
  };
  static const _recent = ['budget', 'Sam'];
  static const _query = 'launch';

  // Timeline (ms).
  static const _down = 600.0, _pullA = 700.0, _pullB = 2300.0, _release = 2450.0;
  static const _typeA = 3300.0, _typeB = 3960.0;
  static const _backDown = 7700.0, _home = _backDown + 120;

  // The cue animates its armed state from a listener it adds in its first
  // frame, so the still frame arms it one frame later.
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.clock;
    final searching = !t.still && t.within(_release, _home);
    final rtl = Directionality.of(context) == TextDirection.rtl;

    // List travel 0 → 96 dp (past the 80 dp line); the finger travels about
    // twice that (BouncingScrollPhysics damps the list).
    final pulled = t.ms < _release || t.still ? 96 * t.span(_pullA, _pullB, Curves.easeOut) : 0.0;
    _pull.distance.value = searching ? 0 : pulled;
    _pull.armed.value = _ready && !searching && pulled >= PullToSearch.threshold;

    final home = DemoHome(rows: _rows, pull: _pull, pulled: pulled);

    final Widget screen;
    if (!searching) {
      screen = home;
    } else {
      final typed = (_query.length * t.span(_typeA, _typeB, Curves.linear)).round();
      final q = _query.substring(0, typed);
      // HomeSearchBody: titles filter at once, transcript and summary hits
      // land 250 ms after the last key (plus the query itself).
      final lastKey = _typeA + (_typeB - _typeA) * typed / _query.length;
      final loaded = typed == _query.length && t.after(lastKey + 250 + 90);
      final hits = rankSearchHits(
        recordings: _rows.map((r) => r.$1).toList(),
        query: q,
        linesByRecording: loaded ? _match(_lines, (s) => s.segmentText, q) : const {},
        summaryLinesByRecording: loaded ? _match(_summaries, (s) => s, q) : const {},
      );
      screen = Column(
        children: [
          Stack(
            children: [
              HomeSearchBar(query: q, onChanged: (_) {}, onSubmitted: (_) {}, onClose: () {}),
              // The ← (HomeBarButton, 48 dp): the bar pads 4 dp left, 16 right.
              Positioned(
                left: rtl ? null : HoloSpace.s1,
                right: rtl ? HoloSpace.s4 : null,
                top: (HoloSpace.topBar - HoloSpace.touchTarget) / 2,
                width: HoloSpace.touchTarget,
                height: HoloSpace.touchTarget,
                child: SizedBox(key: _back),
              ),
              Positioned.fill(child: _Caret(text: q, on: (t.ms ~/ 500).isEven || t.within(_typeA, _typeB + 500))),
            ],
          ),
          Expanded(
            child: HomeSearchResults(
              query: q,
              filters: const SearchFilters(),
              recent: _recent,
              hits: hits,
              tagsFor: const {},
              speakerOrder: _speakers,
              waiting: q.isNotEmpty && !loaded,
              askTitle: askHoloTarget(hits, _rows.map((r) => r.$1).toList())?.title,
              justTitle: askHoloTarget(hits, _rows.map((r) => r.$1).toList())?.title,
              onPickFolder: () {},
              onPickSpeaker: () {},
              onPickTag: () {},
              onClearFilters: () {},
              onClearFiltersFromEmpty: () {},
              onClearRecent: () {},
              onPickRecent: (_) {},
              onAsk: () {},
              askScopes: libraryScopeOptions(),
              onAskScope: (_) {},
              onAskJust: () {},
              onOpen: (_) {},
              onLine: (_, _) {},
            ),
          ),
        ],
      );
    }

    return Stack(
      children: [
        Positioned.fill(child: DemoPhone(child: screen)),
        // The pull: the finger takes hold on the greeting and moves down.
        Positioned.fill(
          child: DemoAnchored(
            from: const DemoAnchor.at(.62, .3),
            to: DemoAnchor.at(.62, .3, nudge: Offset(0, 96 * 2.05 * .9375)),
            travel: t.still ? 1 : t.span(_pullA, _pullB, Curves.easeOut),
            child: DemoFinger(
              mark: t.still,
              opacity: t.span(300, 500) * (1 - t.span(_release, _release + 200)),
              press: t.span(_down, _down + 100) * (1 - t.span(_release - 60, _release + 60)),
            ),
          ),
        ),
        Positioned.fill(
          child: DemoFingerLayer(
            clock: t,
            moves: [
              FingerMove(
                from: DemoAnchor.key(_back, nudge: const Offset(30, 60)),
                to: DemoAnchor.key(_back),
                inA: _backDown - 700,
                moveA: _backDown - 600,
                moveB: _backDown - 120,
                downA: _backDown,
                outA: _backDown + 260,
              ),
            ],
          ),
        ),
      ],
    );
  }

  static Map<String, List<T>> _match<T>(Map<String, List<T>> all, String Function(T) text, String q) {
    final ql = q.toLowerCase();
    return {
      for (final e in all.entries)
        if (e.value.any((x) => text(x).toLowerCase().contains(ql))) e.key: e.value.where((x) => text(x).toLowerCase().contains(ql)).toList(),
    };
  }
}

/// The field's caret, drawn where HomeSearchBar's text ends: the bar's
/// 4 dp start padding (16 at the end), the 48 dp back button, the field's
/// 2 dp ring and its 16 dp left padding (HomeSearchBar pads left, not start).
class _Caret extends StatelessWidget {
  const _Caret({required this.text, required this.on});
  final String text;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final style = h.textStyles.body.copyWith(fontSize: 15);
    final start = rtl ? HoloSpace.s4 + HoloSpace.touchTarget + 2 : HoloSpace.s1 + HoloSpace.touchTarget + 2 + HoloSpace.s4;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: start),
      child: Row(
        children: [
          Opacity(opacity: 0, child: Text(text, maxLines: 1, style: style)),
          Opacity(
            opacity: on ? 1 : 0,
            child: Container(width: 2, height: 20, color: Theme.of(context).textSelectionTheme.cursorColor ?? h.accent),
          ),
        ],
      ),
    );
  }
}
