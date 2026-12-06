import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/utils/content_direction.dart';
import '../../../core/utils/duration_formatter.dart';
import '../../home/widgets/home_formatting.dart' as home_fmt;
import '../providers/recording_page_providers.dart';
import '../widgets/audio_player_bar.dart';
import '../widgets/recording_player.dart';
import '../widgets/local_recording_notes.dart';
import '../widgets/tag_chips.dart';

/// The recording page's header: player card, title, meta line, tags and
/// the gist. It scrolls with the active tab, under the top bar.
class RecordingHeader extends StatelessWidget {
  const RecordingHeader({
    super.key,
    required this.recording,
    required this.player,
    this.playerHidden = false,
    required this.bars,
    required this.segments,
    required this.hasTranscript,
    required this.cost,
    this.costUnknown = false,
    required this.editMode,
    required this.tagsKey,
    this.gist,
    required this.onRename,
    required this.onCost,
  });

  final Recording? recording;

  /// The one-line gist ("Ask across recordings" reads it first), shown
  /// read-only under the tags; nothing when there is none.
  final String? gist;
  final RecordingPlayer? player;

  /// The card has scrolled under the top bar and the mini-player stands in
  /// for it: keep it out of the accessibility tree (Q1 #21).
  final bool playerHidden;
  final List<double> bars;
  final List<TranscriptSegment> segments;
  final bool hasTranscript;
  final Map<String, double> cost;
  final bool costUnknown;
  final bool editMode;
  final GlobalKey<TagChipsState> tagsKey;
  final void Function(BuildContext origin)? onRename;
  final void Function(BuildContext origin) onCost;

  String _meta(Recording r) {
    final speakers = <String>{for (final s in segments) s.speakerId}.length;
    final parts = <String>[
      // "Today, 11:20 AM", "Yesterday, …", "Nov 4, 6:05 PM",
      // the same as the home rows.
      '${home_fmt.formatDay(r.createdAt)}, ${home_fmt.formatTime(r.createdAt)}',
      DurationFormat.length(Duration(milliseconds: r.durationMs)),
      if (speakers > 0) '$speakers speaker${speakers == 1 ? '' : 's'}',
      r.folder,
    ];
    // `.d-meta span::before`: a 20 px-wide centred "·" (en spaces either side).
    return parts.join('\u2002·\u2002');
  }

  @override
  Widget build(BuildContext context) {
    final holo = context.holo;
    final t = holo.textStyles;
    final r = recording;
    final total = cost.total;
    return Padding(
      // `.player` sits right under the 64 dp bar; `.d-head` adds 20 above the title.
      // Bottom 16: `.tabs { margin-top: 16px }`.
      padding: const EdgeInsets.fromLTRB(HoloSpace.screenSide, 0, HoloSpace.screenSide, HoloSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The "$X spent ›" link lives in the player's controls row (user
          // request: in the tag row it read like a tag).
          if (player != null)
            ExcludeSemantics(
              excluding: playerHidden,
              child: PlayerCard(player: player!, bars: bars, cost: total, costUnknown: costUnknown, onCost: onCost),
            ),
          const SizedBox(height: HoloSpace.s5),
          // `.d-head` / `.d-tags`: 20 dp sides (the player card keeps 16).
          if (r != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s1),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Builder(
                  builder: (ctx) => Semantics(
                    header: true,
                    button: editMode,
                    hint: editMode ? 'Tap to rename' : null,
                    child: GestureDetector(
                      onTap: editMode && onRename != null ? () => onRename!(ctx) : null,
                      behavior: HitTestBehavior.opaque,
                      child: SizedBox(
                        width: double.infinity,
                        child: Text(
                        r.title,
                        // Q3 #11: an Arabic/Hebrew title reads right-to-left
                        // from the right edge (hence the full-width box).
                        textDirection: contentDirection(r.title),
                        style: t.dialogTitle.copyWith(
                          decoration: editMode ? TextDecoration.underline : null,
                          decorationColor: holo.textSubtle,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: HoloSpace.s2), // `.d-head` gap
                Text.rich(HoloType.tabularDigits(_meta(r), t.meta)),
                // No audio file, so no player card: the cost link sits under
                // the meta line instead (still always shown, $0.00 too).
                if (player == null) CostLink(total: total, unknown: costUnknown, onTap: onCost),
                const SizedBox(height: HoloSpace.s3),
                TagChips(
                  key: tagsKey,
                  recordingId: r.id,
                  // No lines, nothing to tag from: no Suggest tags / Retag.
                  hasTranscript: hasTranscript && segments.isNotEmpty,
                ),
                if (gist?.trim().isNotEmpty ?? false) ...[
                  const SizedBox(height: HoloSpace.s2),
                  // User content: may be right-to-left; wraps, at most 3 lines.
                  SizedBox(
                    width: double.infinity,
                    child: Text(
                      gist!.trim(),
                      key: const ValueKey('recording-gist'),
                      textDirection: contentDirection(gist!.trim()),
                      style: t.secondary,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                // Phone AI (1.1.8): auto-tag skipped, the tags model isn't
                // on the phone; or a phone tag run cut off by an app kill.
                // Nothing in the cloud.
                LocalRecordingNotes(
                  recordingId: r.id,
                  onRetag: hasTranscript && segments.isNotEmpty ? () => tagsKey.currentState?.runAutoTag() : null,
                ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
