// The recording page as the Help demos for pages 4, 5 and 7 show it (D26),
// laid out on the 384 × 683 DemoPhone: the page scrolled past its header,
// the way it looks once you've scrolled to the transcript (from the top the
// header is ~404 dp of player card, title and tags before the tabs, so on a
// 683 dp phone the lines would start near its bottom).
//
// From the top, exactly as the real screen lays it out at that scroll
// (transcript_viewer_screen): the top bar (back · title · share · ⋮, title
// shown and the veil full once scrolled), the mini-player (52) under it, the
// sticky tabs (48 + their 16 dp fade), and behind them the tab's list, whose
// panel starts 16 below the tabs' top edge at the header-collapsed offset
// ([panelTop]), so the Transcript tab's Search · Select · Edit row sits
// under the tabs and the speaker chips show first.
//
// Real widgets: RecordingTopBar + RecordingBarIcon, MiniPlayerBar,
// RecordingTabsBar (QuietTabs), TranscriptToolsRow, SpeakerChipRow,
// SpeakerChip, EditableSegmentTile.

import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/transcript_context.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../transcription/screens/transcript_viewer_screen.dart' show RecordingBarIcon, RecordingTabsBar, RecordingTopBar;
import '../../transcription/widgets/audio_player_bar.dart' show MiniPlayer, MiniPlayerBar;
import '../../transcription/widgets/editable_segment_tile.dart';
import '../../transcription/widgets/transcript_tab.dart' show SpeakerChip, SpeakerChipRow, TranscriptToolsRow;

/// The page's chrome over [body] (the tab content, laid out from the top of
/// the stage: start it at [panelTop]).
class DemoRecordingPage extends StatelessWidget {
  const DemoRecordingPage({
    super.key,
    required this.tabs,
    required this.playing,
    required this.position,
    required this.duration,
    required this.body,
    this.title = 'Weekly sync',
    this.tabBarKey,
  });

  final TabController tabs;
  final bool playing;
  final ValueNotifier<Duration> position;
  final Duration duration;
  final Widget body;
  final String title;

  /// Keys the tab bar (its 48 dp row is the top of it; the fade follows).
  final GlobalKey? tabBarKey;

  /// transcript_viewer_screen's `_tabsHeight`.
  static const double tabsHeight = 48;

  /// Where the tabs pin: under the top bar and the mini-player.
  static const double tabsTop = HoloSpace.topBar + MiniPlayer.height;

  /// Where the tab's panel starts at the header-collapsed offset: the list's
  /// top padding (top bar + header + tabs) less the offset (the header),
  /// plus the panel's own 16 (`.tabpanel`).
  static const double panelTop = HoloSpace.topBar + tabsHeight + HoloSpace.s4;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: body),
        Positioned(
          top: HoloSpace.topBar,
          left: 0,
          right: 0,
          child: MiniPlayerBar(playing: playing, position: position, duration: duration, onToggle: () {}, onExpand: () {}),
        ),
        Positioned(top: tabsTop, left: 0, right: 0, child: KeyedSubtree(key: tabBarKey, child: RecordingTabsBar(controller: tabs, height: tabsHeight))),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: RecordingTopBar(
            title: title,
            showTitle: true,
            veilProgress: 1,
            onBack: () {},
            trailing: [
              RecordingBarIcon(icon: HoloIcons.share, label: 'Export or share', onTap: () {}),
              RecordingBarIcon(icon: HoloIcons.more, label: 'More', onTap: () {}),
            ],
          ),
        ),
      ],
    );
  }
}

/// The Transcript tab's panel as transcript_tab lays it out: 20 dp sides,
/// the tool row, the legend chips, 12, then the lines.
class DemoTranscriptPanel extends StatelessWidget {
  const DemoTranscriptPanel({super.key, required this.chips, required this.lines, this.top = DemoRecordingPage.panelTop, this.tail = const []});

  final List<Widget> chips;
  final List<Widget> lines;

  /// What follows the lines (the list's end padding).
  final List<Widget> tail;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(HoloSpace.s5, top, HoloSpace.s5, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TranscriptToolsRow(onSearch: () {}, onSelect: () {}, onEdit: () {}),
            if (chips.isNotEmpty) SpeakerChipRow(children: chips),
            const SizedBox(height: HoloSpace.s3),
            ...lines,
            ...tail,
          ],
        ),
      );
}

/// A legend chip for [s]'s speaker, as transcript_tab builds it.
Widget demoChip(TranscriptSegment s, Color color, {Key? key, ValueNotifier<String?>? previewing}) => SpeakerChip(
      key: key,
      name: s.speakerLabel,
      label: TranscriptContext.displayName(s),
      color: color,
      onTap: () {},
      speakerId: s.speakerId,
      previewing: previewing,
      onPreview: previewing == null ? null : (_) {},
    );

/// A transcript line, as transcript_tab builds it outside any mode.
Widget demoLine(
  TranscriptSegment s,
  Color color, {
  Key? key,
  bool nowPlaying = false,
  bool playing = false,
  ValueNotifier<String?>? previewing,
}) =>
    EditableSegmentTile(
      key: key,
      segment: s,
      speakerColor: color,
      editMode: false,
      selectMode: false,
      isSelected: false,
      searchQuery: '',
      nowPlaying: nowPlaying,
      playing: playing,
      previewing: previewing,
      onSpeakerLongPress: previewing == null ? null : () {},
      onTapTimestamp: () {},
      onLongPressSelect: () {},
      onToggleSelect: () {},
      onTextEdited: (_) {},
      onSpeakerTap: () {},
    );
