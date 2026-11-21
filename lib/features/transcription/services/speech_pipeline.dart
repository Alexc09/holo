import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/api/gemini_client.dart';
import '../../../core/api/text_model_client.dart';
import '../../../core/api/transcription_client.dart';
import '../../../core/config/api_provider.dart';
import '../../../core/config/provider_keys.dart';
import '../../../core/local_ai/local_transcription_client.dart';
import '../../chat/services/chat_service.dart';
import '../../voices/models/voice_models.dart';
import '../../voices/services/phone_voice_labels.dart';
import '../../voices/services/voice_lead_in.dart';
import '../../voices/voice_limits.dart';
import 'gemini_voice_names_client.dart';
import 'speaker_linker.dart';
import 'voice_lead_in_client.dart';

/// More people picked than [provider] can take ([maxVoicePeopleFor]), or a
/// lead-in that leaves no room for the recording: the job fails with
/// [tooManyVoicesMessage]. Nothing is left on disk.
class TooManyVoicesException implements Exception {
  const TooManyVoicesException();

  @override
  String toString() => 'TooManyVoicesException';
}

/// Lead-in maker ([VoiceLeadIn.build]; tests stand in for FFmpeg).
typedef LeadInBuilder = Future<VoiceLeadIn> Function(List<LeadInPersonInput> people, {required String workDir});

/// Reference maker ([VoiceReferencesClient.prepare]).
typedef ReferencePreparer = Future<List<VoiceReference>> Function(
  List<VoicePerson> people, {
  required String workDir,
  required Future<String> Function(ProfileClip clip) clipPath,
});

/// What one transcription job sends through: the client chain, the names
/// of the people it carries, and the speaker linker. [dispose] deletes the
/// run's lead-in and reference clips.
class SpeechPipeline {
  SpeechPipeline._({
    required this.client,
    required this.inner,
    this.voiceNames,
    this.leadIn,
    this.leadInClient,
    this.names,
    this.references,
    this.linker,
    this.voiceDir,
  });

  /// What TranscriptionService gets: [leadInClient], [names], the phone's
  /// client naming the people, a [VoiceReferencesClient] over [inner], or
  /// [inner] itself.
  final TranscriptionClient client;

  /// The provider's own client.
  final TranscriptionClient inner;

  /// Profile id → name of the people actually sent; null without voices.
  final Map<String, String>? voiceNames;

  final VoiceLeadIn? leadIn;
  final VoiceLeadInClient? leadInClient;

  /// Gemini: the general model that names the voices.
  final GeminiVoiceNamesClient? names;

  /// OpenAI: one clip per person, prepared (may be empty, then unused).
  final List<VoiceReference>? references;

  /// Joins speakers across chunks; null when the tag model has no key.
  final SpeakerLinker? linker;

  /// The run's voice folder, when voices were prepared.
  final Directory? voiceDir;

  /// Lead-in audio sent so far (billed as audio too).
  double get extraSentSeconds => leadInClient?.sentSeconds ?? 0;

  /// Deletes the lead-in and reference clips. Never throws.
  Future<void> dispose() => cleanUpVoices(leadIn, voiceDir);

  /// Deletes a run's lead-in and reference clips. Never throws.
  static Future<void> cleanUpVoices(VoiceLeadIn? leadIn, Directory? dir) async {
    try {
      await leadIn?.dispose();
      if (dir != null && await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      if (kDebugMode) debugPrint('[Transcription] voice clean-up: $e');
    }
  }
}

/// Builds the client chain for a job with [people] picked (empty: the
/// provider's client as it is) on [provider] ([voiceStrategyFor]):
/// - lead-in (Meta, Deepgram): the clips go in front of every piece
///   ([VoiceLeadInClient]); the provider client gets the lead-in's silences
///   as turn breaks;
/// - native references (OpenAI): one clip per person as known speakers
///   ([VoiceReferencesClient]), when the client takes references;
/// - names from the general model (Gemini): [GeminiVoiceNamesClient.flash]
///   over a [GeminiClient];
/// - on the phone: the phone's client matches each person's clips to the
///   speakers itself ([LocalTranscriptionClient.withVoices]); nothing is
///   sent and nothing costs.
/// [speech] makes the provider client with the given turn breaks.
/// [workDir] (asked only when there are voices) is where the run's clips go.
/// A clip that can't be read: no voices rather than no transcript. Throws
/// [TooManyVoicesException] when the people don't fit.
///
/// With [linkModel] and [keys], also the [SpeakerLinker] (null when that
/// model has no key), whose requests stop with [stop].
Future<SpeechPipeline> buildSpeechPipeline({
  required List<VoicePerson> people,
  required ApiProvider provider,
  required TranscriptionClient Function(List<double> turnBreaks) speech,
  required Future<String> Function() workDir,
  required Future<String> Function(ProfileClip clip) clipPath,
  LeadInBuilder buildLeadIn = VoiceLeadIn.build,
  ReferencePreparer prepareReferences = VoiceReferencesClient.prepare,
  String? linkModel,
  ProviderKeys? keys,
  TranscriptionStop? stop,
}) async {
  final strategy = people.isEmpty ? null : voiceStrategyFor(provider);
  final maxPeople = maxVoicePeopleFor(provider);
  if (maxPeople != null && people.length > maxPeople) throw const TooManyVoicesException();

  Directory? voiceDir;
  VoiceLeadIn? leadIn;
  List<VoiceReference>? references;
  List<VoiceNamesPerson>? namesPeople;
  List<({String profileId, List<String> clipPaths})>? phonePeople;
  try {
    if (strategy != null) {
      voiceDir = Directory(await workDir());
      try {
        switch (strategy) {
          case VoiceStrategy.leadIn:
            leadIn = await buildLeadIn([
              for (final person in people)
                LeadInPersonInput(
                  profileId: person.id,
                  name: person.name,
                  clipPaths: [for (final c in person.clips) await clipPath(c)],
                ),
            ], workDir: voiceDir.path);
          case VoiceStrategy.nativeReferences:
            references = await prepareReferences(people, workDir: voiceDir.path, clipPath: clipPath);
          case VoiceStrategy.namesFromGeneralModel:
            namesPeople = [
              for (final person in people)
                (
                  profileId: person.id,
                  name: person.name,
                  clipPaths: [for (final c in person.clips) await clipPath(c)],
                ),
            ];
          case VoiceStrategy.onPhone:
            phonePeople = [
              for (final person in people)
                (profileId: person.id, clipPaths: [for (final c in person.clips) await clipPath(c)]),
            ];
        }
      } catch (e) {
        // A clip that can't be read: transcribed without voices rather
        // than not at all.
        if (kDebugMode) debugPrint('[Transcription] voices not used: $e');
        leadIn = null;
        references = null;
        namesPeople = null;
        phonePeople = null;
      }
    }
    final voiceLeadIn = leadIn;

    final inner = speech(voiceLeadIn == null ? const [] : VoiceLeadInClient.turnBreaks(voiceLeadIn.plan));
    VoiceLeadInClient? leadInClient;
    if (voiceLeadIn != null) {
      leadInClient = VoiceLeadInClient.wrap(inner, voiceLeadIn,
          workDir: voiceDir!.path,
          // Meta converts every piece to WAV anyway: no AAC step between.
          extension: provider == ApiProvider.meta ? '.wav' : '.m4a');
      if (leadInClient == null) throw const TooManyVoicesException();
    }
    final names = namesPeople != null && namesPeople.isNotEmpty && inner is GeminiClient
        ? GeminiVoiceNamesClient.flash(inner, namesPeople)
        : null;
    final phone = phonePeople;
    final phoneNames = phone != null && phone.isNotEmpty && inner is LocalTranscriptionClient
        ? inner.withVoices(PhoneVoiceRequest(people: phone, labelFor: phoneVoiceLabel))
        : null;
    final refs = references;
    final TranscriptionClient client = leadInClient ??
        names ??
        phoneNames ??
        (refs != null && refs.isNotEmpty && inner is SpeakerReferenceTranscriptionClient
            ? VoiceReferencesClient(inner, refs)
            : inner);
    // Names for the people actually sent, or matched on the phone (profile
    // id → name).
    final voiceNames = leadInClient != null || names != null || phoneNames != null || client is VoiceReferencesClient
        ? {for (final person in people) person.id: person.name}
        : null;

    // Joins speakers across chunks (long recordings) with the user's tag
    // model; null when that model's key is missing. Known voices keep
    // their labels and are shown to it by name.
    final linkProvider = linkModel == null ? null : ChatService.providerOf(linkModel);
    final linker = linkModel != null && linkProvider != null && keys != null && keys.hasForModel(linkModel, linkProvider)
        ? SpeakerLinker(
            model: linkModel,
            voiceNames: voiceNames ?? const {},
            send: (prompt) async {
              await stop?.throwIfStopped();
              final r = await ChatService().sendMessage(prompt, '', [], model: linkModel, keys: keys);
              // The linker's usage row has no cache columns yet, so its cache
              // tokens are priced at the input rate, as before caching was.
              return (text: r.text, inputTokens: r.promptTokens, outputTokens: r.outputTokens);
            },
          )
        : null;

    return SpeechPipeline._(
      client: client,
      inner: inner,
      voiceNames: voiceNames,
      leadIn: leadIn,
      leadInClient: leadInClient,
      names: names,
      references: references,
      linker: linker,
      voiceDir: voiceDir,
    );
  } catch (_) {
    await SpeechPipeline.cleanUpVoices(leadIn, voiceDir);
    rethrow;
  }
}
