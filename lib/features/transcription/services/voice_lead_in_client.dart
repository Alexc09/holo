import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'package:holo/core/api/transcription_client.dart';
import 'package:holo/core/config/api_provider.dart';
import 'package:holo/core/config/provider_facts.dart';
import 'package:holo/features/voices/models/voice_models.dart';
import 'package:holo/features/voices/services/lead_in_mapper.dart';
import 'package:holo/features/voices/services/voice_audio.dart';
import 'package:holo/features/voices/services/voice_labels.dart';
import 'package:holo/features/voices/services/voice_lead_in.dart';
import 'package:holo/features/voices/voice_limits.dart';

import 'speaker_linker.dart';
import 'transcription_service.dart' show AudioPreparationException;

/// Voice profiles in the transcription pipeline: how the picked people reach
/// the provider ([voiceStrategyFor]) and how their labels come back as
/// [VoiceLabels] (`vp:<id>`, `vpx:<ids>`), which the speaker linker keeps
/// as they are and [VoiceLabelFinalizer] turns into named speakers.

/// Providers whose voices are switched off: the people picked for a
/// recording are ignored and it is transcribed as if nobody was picked. One
/// line to change when a live trial says a provider can't use them.
const Set<ApiProvider> kVoicesOffFor = {};

/// Whether picked people are used at all with [provider] (see
/// [kVoicesOffFor]); [voiceStrategyFor] says how.
bool voicesOnFor(ApiProvider provider) => !kVoicesOffFor.contains(provider);

/// "Too many people picked for Gemini. Pick fewer." The lead-in doesn't fit
/// in one request, or more people than the provider takes.
String tooManyVoicesMessage(String providerLabel) => 'Too many people picked for $providerLabel. Pick fewer.';

/// [VoiceStrategy.leadIn]: every piece of the recording is sent with the
/// people's voice samples in front ([VoiceLeadIn.prependTo]), and the reply
/// is mapped back to the piece alone with the known voices labelled
/// ([LeadInMapper]). The chunk length and upload size shrink by the lead-in,
/// so lead-in + piece stays within the provider's limits.
class VoiceLeadInClient implements TranscriptionClient {
  VoiceLeadInClient._(this.inner, this.leadIn, this.maxChunkSeconds,
      {required this.workDir, required this.extension, this.prependForTest});

  /// Wraps [inner], or null when the lead-in leaves no room for the
  /// recording ([VoiceChunking.effectiveMaxChunkSeconds]): too many people
  /// for this provider ([tooManyVoicesMessage]). [extension] is the format
  /// the pieces are rebuilt in (`.wav` for a provider that transcodes to WAV
  /// anyway, else AAC `.m4a`); they go to [workDir].
  static VoiceLeadInClient? wrap(
    TranscriptionClient inner,
    VoiceLeadIn leadIn, {
    required String workDir,
    String extension = '.m4a',
    @visibleForTesting Future<void> Function(String chunkPath, String outPath)? prependForTest,
  }) {
    final max = VoiceChunking.effectiveMaxChunkSeconds(inner.maxChunkSeconds, leadIn.plan.seconds);
    if (max == null) return null;
    return VoiceLeadInClient._(inner, leadIn, max,
        workDir: workDir, extension: extension, prependForTest: prependForTest);
  }

  /// Stands in for the ffmpeg [VoiceLeadIn.prependTo] in tests.
  final Future<void> Function(String chunkPath, String outPath)? prependForTest;

  final TranscriptionClient inner;
  final VoiceLeadIn leadIn;
  final String workDir;
  final String extension;

  @override
  final int maxChunkSeconds;

  /// Lead-in audio in requests that were answered, for the usage log.
  double sentSeconds = 0;

  /// Size of the lead-in in the rebuilt pieces: 16-bit PCM at 24 kHz, or
  /// AAC at 64 kbps.
  int get leadInBytes => (leadIn.plan.seconds * (extension == '.wav' ? 48000 : 8000)).ceil();

  @override
  int get maxUploadBytes => inner.maxUploadBytes - leadInBytes;

  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;

  static int _seq = 0;

  /// The lead-in + [sourcePath], then whatever [inner] needs on top. Both
  /// temp files go when the upload is disposed.
  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) async {
    // Unique per run: some providers convert into a shared folder by name.
    final out = p.join(workDir, 'vp_${DateTime.now().microsecondsSinceEpoch}_${_seq++}$extension');
    Future<void> deleteOut() async {
      final f = File(out);
      if (await f.exists()) await f.delete();
    }

    try {
      final fake = prependForTest;
      fake != null ? await fake(sourcePath, out) : await leadIn.prependTo(sourcePath, outPath: out);
    } on VoiceAudioException catch (e) {
      await deleteOut();
      throw AudioPreparationException(e.message);
    }
    final PreparedAudio prepared;
    try {
      prepared = await inner.prepareUpload(out);
    } catch (_) {
      await deleteOut();
      rethrow;
    }
    return PreparedAudio(prepared.path, onDispose: () async {
      await prepared.dispose();
      await deleteOut();
    });
  }

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    final raw = await inner.transcribe(filePath, onUploadProgress: onUploadProgress);
    sentSeconds += leadIn.plan.seconds;
    return LeadInMapper.apply(raw, leadIn.plan);
  }

  /// Where a Gemini turn must end even if the voice goes on: the middle of
  /// every silence in the lead-in (after each clip, and before the
  /// recording). Without these, a person's sample and their first words in
  /// the recording come back as one turn across the cut.
  static List<double> turnBreaks(LeadInPlan plan) => [
        for (var i = 0; i < plan.spans.length; i++)
          (plan.spans[i].end + (i + 1 < plan.spans.length ? plan.spans[i + 1].start : plan.seconds)) / 2,
      ];
}

/// One person's voice reference for [VoiceReferencesClient].
typedef VoiceReference = ({String profileId, String path});

/// [VoiceStrategy.nativeReferences] (OpenAI): every request carries one
/// clip per person as `known_speaker_references[]`, named `vp1`…`vp4`;
/// those names come back as [VoiceLabels.person]. Speakers it doesn't know
/// keep the provider's letters (joined across pieces by the linker). Not a
/// [SpeakerReferenceTranscriptionClient] on purpose: the in-recording
/// two-wave references are off when people are picked.
class VoiceReferencesClient implements TranscriptionClient {
  VoiceReferencesClient(this.inner, List<VoiceReference> references)
      : _known = [
          for (var i = 0; i < references.length; i++) SpeakerReference(name: nameFor(i), filePath: references[i].path),
        ],
        _labels = {
          for (var i = 0; i < references.length; i++) nameFor(i): VoiceLabels.person(references[i].profileId),
        };

  final SpeakerReferenceTranscriptionClient inner;
  final List<SpeakerReference> _known;
  final Map<String, String> _labels;

  /// The name sent for the [i]th person (never a real name: those stay on
  /// the phone).
  static String nameFor(int i) => 'vp${i + 1}';

  /// Longest reference sent: OpenAI refuses an AAC m4a of exactly 10.0 s
  /// although it says 1.2–10.0 s (live test 2026-11-21), so cut to 9.5 s.
  static int get maxReferenceMs => speechFactsOf(ApiProvider.openai).maxReferenceMs!;

  /// The person's clearest clip: the longest one (null without clips).
  static ProfileClip? clearestClip(List<ProfileClip> clips) {
    ProfileClip? best;
    for (final c in clips) {
      if (best == null || c.durationMs > best.durationMs) best = c;
    }
    return best;
  }

  /// One reference per person in [workDir]: the clearest clip, cut to its
  /// first [maxReferenceMs] when longer. [clipPath] finds a clip's file.
  static Future<List<VoiceReference>> prepare(
    List<VoicePerson> people, {
    required String workDir,
    required Future<String> Function(ProfileClip clip) clipPath,
  }) async {
    final out = <VoiceReference>[];
    for (final person in people) {
      final clip = clearestClip(person.clips);
      if (clip == null) continue;
      final source = await clipPath(clip);
      final path = clip.durationMs <= maxReferenceMs
          ? source
          : (await VoiceAudio.trim(source,
                  startMs: 0, endMs: maxReferenceMs, outPath: p.join(workDir, 'ref_${out.length}.m4a')))
              .path;
      out.add((profileId: person.id, path: path));
    }
    return out;
  }

  /// True once a request refused the references (an HTTP 400) and was sent
  /// without them.
  bool referencesRejected = false;

  @override
  Future<TranscriptionResult> transcribe(String filePath, {void Function(double progress)? onUploadProgress}) async {
    TranscriptionResult raw;
    try {
      raw = await inner.transcribe(filePath, onUploadProgress: onUploadProgress, knownSpeakers: _known);
    } on TranscriptionException catch (e) {
      if (e.statusCode != 400) rethrow;
      // References refused: a plain request; the linker joins its speakers.
      referencesRejected = true;
      raw = await inner.transcribe(filePath, onUploadProgress: onUploadProgress);
    }
    return SpeakerLinker.relabel(raw, _labels);
  }

  @override
  Future<PreparedAudio> prepareUpload(String sourcePath) => inner.prepareUpload(sourcePath);

  @override
  int get maxChunkSeconds => inner.maxChunkSeconds;

  @override
  int get maxConcurrentRequests => inner.maxConcurrentRequests;

  @override
  int get maxUploadBytes => inner.maxUploadBytes;
}
