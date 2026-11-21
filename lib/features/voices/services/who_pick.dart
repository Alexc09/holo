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

/// What a tap on a person in the picker did.
enum PickTap { ticked, unticked, overLimit }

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
      } catch (e) {
        // Nothing pre-ticked and no cost line; the picker still works.
        if (kDebugMode) debugPrint('[WhoPick] last pick not loaded: $e');
      }
      notifyListeners();
    }());
  }

  /// The person last tapped while the speech provider's limit ([cap]) was
  /// already reached (OpenAI: 4), so they weren't ticked. Cleared by the
  /// next tick or untick. The picker uses it to explain the limit and the
  /// ways forward (D3.4).
  String? overLimitTap;

  /// Ticks or unticks [id]. Past [cap] nobody more is ticked: the tap is
  /// kept in [overLimitTap] instead.
  PickTap toggle(String id, int? cap) {
    final PickTap result;
    if (picked.remove(id)) {
      result = PickTap.unticked;
    } else if (cap != null && picked.length >= cap) {
      result = PickTap.overLimit;
    } else {
      picked.add(id);
      result = PickTap.ticked;
    }
    overLimitTap = result == PickTap.overLimit ? id : null;
    notifyListeners();
    return result;
  }

  /// The ticked people who still exist, in list order.
  List<String> idsIn(List<VoicePerson> people) => [
        for (final p in people)
          if (picked.contains(p.id)) p.id,
      ];
}
