// The real Home row ([RecordingListTile]) fed with fixture data: a small
// provider scope answers its two lookups (job status, "any key saved") so
// the demo never touches the database or the transcription queue.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/services/key_health.dart';
import '../../home/widgets/recording_list_tile.dart';
import '../../transcription/services/background_transcription_manager.dart';

/// Overrides the providers [RecordingListTile] watches. [transcribing] lists
/// recording ids that show "Transcribing" with [progress].
class DemoRowScope extends StatelessWidget {
  const DemoRowScope({super.key, required this.child, this.transcribing = const {}, this.progress = .4});

  final Widget child;
  final Set<String> transcribing;
  final double progress;

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        hasAnyKeyProvider.overrideWithValue(true),
        transcriptionStatusProvider.overrideWith(
          (ref, id) => transcribing.contains(id)
              ? TranscriptionStatus(state: TranscriptionState.transcribing, progress: progress)
              : const TranscriptionStatus(state: TranscriptionState.transcribed),
        ),
      ],
      child: child,
    );
  }
}

/// A frozen (no gestures, no semantics) Home row.
class DemoRow extends StatelessWidget {
  const DemoRow({super.key, required this.recording, this.transcript, this.divider = true});

  final Recording recording;
  final Transcript? transcript;
  final bool divider;

  @override
  Widget build(BuildContext context) =>
      RecordingListTile(
        recording: recording,
        brief: transcript == null ? null : TranscriptBrief.of(transcript!),
        frozen: true,
        showDivider: divider,
      );
}
