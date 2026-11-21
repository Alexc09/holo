// The pick in "Any known speakers?" (who_is_in.dart): who is ticked, last
// time's pick, the recording's length for the cost line, and the cap a
// speech provider puts on the number of people.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../models/voice_models.dart';
import '../providers/voice_providers.dart';

/// The pick, shared by the step's body and its pinned footer.
class WhoPick extends ChangeNotifier {
  WhoPick(this.recordingId);
  final String recordingId;

  final Set<String> picked = {};
  int? recordingSec;
  bool _started = false;

  /// Pre-ticks last time's pick (Transcribe again, Retry) and reads the
  /// recording's length for the cost line, once.
  void load(ProviderContainer c, int? cap) {
    if (_started) return;
    _started = true;
    unawaited(() async {
      try {
        final pick = await c.read(voiceRepositoryProvider).getRecordingPick(recordingId);
        final rec = await c.read(databaseProvider).getRecording(recordingId);
        picked.addAll(cap == null ? pick : pick.take(cap));
        recordingSec = rec == null ? null : rec.durationMs ~/ 1000;
      } catch (_) {}
      notifyListeners();
    }());
  }

  void toggle(String id, int? cap) {
    if (!picked.remove(id)) {
      if (cap != null && picked.length >= cap) return;
      picked.add(id);
    }
    notifyListeners();
  }

  /// The ticked people who still exist, in list order.
  List<String> idsIn(List<VoicePerson> people) => [
        for (final p in people)
          if (picked.contains(p.id)) p.id,
      ];
}
