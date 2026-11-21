import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:holo/core/utils/constants.dart';

import '../../../core/api/transcription_client.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/usage_logger.dart';
import '../../home/providers/recordings_provider.dart';
import '../../local_ai/providers/ai_place.dart' show cloudTranscriptionModel;
import '../../local_ai/services/local_ai.dart' show isLocalTranscriptionModel;
import '../../settings/providers/settings_provider.dart';
import '../../voices/models/voice_models.dart';
import '../../voices/providers/voice_providers.dart';
import 'speech_pipeline.dart';
import 'voice_lead_in_client.dart' show voicesOnFor;

/// Steps of one transcription job that need no manager state. Moved out of
/// the transcription manager.

/// The people picked for [recordingId] (its stored pick), without deleted
/// ones or people with no clips; empty when nobody was picked, voices are
/// off for [provider] ([voicesOnFor]) or the pick can't be read.
Future<List<VoicePerson>> pickedPeople(Ref ref, String recordingId, ApiProvider provider) async {
  if (!voicesOnFor(provider)) return const [];
  try {
    final row = await ref.read(databaseProvider).getRecording(recordingId);
    final ids = VoicePick.decode(row?.voicePick);
    if (ids.isEmpty) return const [];
    final people = await ref.read(voiceRepositoryProvider).getPeopleByIds(ids);
    return [for (final person in people) if (person.clips.isNotEmpty) person];
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] could not read the voice pick: $e');
    return const [];
  }
}

/// The usage rows of one finished transcription: the audio sent (the
/// lead-in counts too), the Gemini voice-name requests and the speaker
/// matching, each only when it ran. A failed log is only printed.
Future<void> logTranscriptionUsage(AppDatabase db,
    {required String model,
    required Recording recording,
    required SpeechPipeline speech,
    required TranscriptionResult result,
    required String linkModel}) async {
  final names = speech.names;
  // The transcript is saved at this point; a failed cost log must not
  // turn the row into "Couldn't transcribe".
  try {
    // The lead-in is billed as audio too: count what was sent.
    final durationSec = recording.durationMs ~/ 1000 + speech.extraSentSeconds.round();
    await UsageLogger.speech(db, model: model, audioSeconds: durationSec, recordingId: recording.id);
  } catch (e) {
    if (kDebugMode) debugPrint('[Transcription] usage log failed: $e');
  }
  // Gemini voice names: the general-model requests (audio of every
  // piece + the clips), logged under speaker matching.
  if (names != null && (names.namesInputTokens > 0 || names.namesOutputTokens > 0)) {
    try {
      await UsageLogger.text(db, UsageOp.speakerLink,
          billedModel: names.namesModel,
          inputTokens: names.namesInputTokens,
          outputTokens: names.namesOutputTokens,
          recordingId: recording.id);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] voice names usage log failed: $e');
    }
  }
  // One log for the speaker matching, only when the linker really ran.
  if (result.linkInputTokens > 0 || result.linkOutputTokens > 0) {
    try {
      await UsageLogger.text(db, UsageOp.speakerLink,
          billedModel: linkModel,
          inputTokens: result.linkInputTokens,
          outputTokens: result.linkOutputTokens,
          recordingId: recording.id);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] speaker_link usage log failed: $e');
    }
  }
}

/// The speech model a job runs. A stale id (a model dropped by a later
/// build) falls back to the default (Gemini since 1.1.2). A phone job runs
/// the phone's model; a cloud job with the phone picked (Both, its models
/// not downloaded) runs the cloud model picked last. [model]: this job's
/// own cloud model ("Re-transcribe in the cloud").
Future<String> jobSpeechModel(SettingsState settings, {required bool onDevice, String? model}) async => onDevice
    ? AppConstants.transcriptionModelLocal
    : model ??
        (isLocalTranscriptionModel(settings.defaultTranscriptionModel)
            ? await cloudTranscriptionModel()
            : AppConstants.transcriptionModels.any((m) => m.id == settings.defaultTranscriptionModel)
                ? settings.defaultTranscriptionModel
                : AppConstants.defaultTranscriptionModel);
