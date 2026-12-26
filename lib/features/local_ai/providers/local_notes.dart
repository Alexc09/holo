// Notes a recording shows about how its transcript and tags were made
// (mostly phone AI, 1.1.8), and which phone speech
// model made its transcript.
// - Tags skipped: auto-tag runs on the phone but the tags model isn't
//   downloaded yet [Download].
// - Little or no speech: the phone's speech to text knows Mandarin and
//   English only (X-ASR), so a recording in another language comes back
//   (nearly) empty, or as made-up English-looking words [Transcribe in the
//   cloud].
// - Speakers missed: speaker detection failed on the phone, so the
//   transcript has one speaker.
// - Voices missed: the user picked people for a cloud transcription, and
//   the request that names them failed for all or some parts.
// - Tags interrupted: holo was closed while a tag run on the phone worked
//   [Retag].
// Kept in SharedPreferences by recording id (PrefKeys.localRecordingNotes,
// PrefKeys.localSpeechModels), so holo's database stays as it is; per phone,
// never in backups.
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/local_ai/local_ai_settings.dart' show LocalAsrModel;
import '../services/common_english_words.dart';

enum LocalNote {
  /// Auto-tag skipped: the tags model isn't on the phone.
  tagsSkipped,

  /// A phone transcript with little or no text, or made-up English words
  /// ([localSpeechMissed]).
  littleSpeech,

  /// Speaker detection failed on the phone, so the transcript has one
  /// speaker (TranscriptionResult.speakersMissed).
  speakersMissed,

  /// The people picked for a cloud transcription couldn't be looked for in
  /// all of it (TranscriptionResult.voicesMissed).
  voicesMissed,

  /// holo was closed while a tag run on the phone worked: the old tags stay
  /// (set at the next start from markPhoneJob; goes when a tag run starts).
  tagsInterrupted,
}

/// The language check reads only recordings at least this long: a short
/// clip may hold a word or two and nothing is wrong.
const kLanguageCheckMinMs = 10000;

/// "(Nearly) empty": under one character per this many seconds of a long
/// enough recording (speech runs at about 4 Chinese or 12 English characters
/// a second, so real speech is far above it).
const kSparseSecondsPerChar = 2;

/// The made-up-English check needs at least this many Latin words to judge.
const kLanguageCheckMinWords = 20;

/// A phone transcript reads as (nearly) empty: no text, or under one
/// character per [kSparseSecondsPerChar] of a recording of
/// [kLanguageCheckMinMs] or more.
bool localSpeechSparse(Iterable<String> lines, int durationMs) {
  final chars = lines.fold(0, (sum, line) => sum + line.replaceAll(RegExp(r'\s'), '').length);
  final seconds = durationMs / 1000;
  return chars == 0 || (durationMs >= kLanguageCheckMinMs && chars < seconds / kSparseSecondsPerChar);
}

final _latinWord = RegExp(r"[A-Za-z0-9]+(?:'[A-Za-z]+)?");
final _cjkChar = RegExp(r'[぀-ヿ㐀-䶿一-鿿가-힯豈-﫿]');
final _digit = RegExp(r'[0-9]');
final _possessive = RegExp(r"'s$");

/// Words this short always count as known (names, jargon and initials then
/// don't count against a transcript).
const _shortWordLetters = 2;

/// Share of [words] that are common English: in [commonEnglishWords], or
/// with a number in them, or of one or two letters.
double commonEnglishShare(List<String> words) {
  if (words.isEmpty) return 1;
  var known = 0;
  for (final word in words) {
    final lower = word.toLowerCase();
    if (lower.length <= _shortWordLetters ||
        lower.contains(_digit) ||
        commonEnglishWords.contains(lower) ||
        commonEnglishWords.contains(lower.replaceAll(_possessive, '')) ||
        commonEnglishWords.contains(lower.replaceAll("'", ''))) {
      known++;
    }
  }
  return known / words.length;
}

/// A phone transcript of a language the phone's models don't know. Either
/// it is (nearly) empty ([localSpeechSparse]), or, on a recording of
/// [kLanguageCheckMinMs] or more, the models wrote it as made-up English: at
/// least [kLanguageCheckMinWords] Latin words, Chinese/Japanese/Korean under
/// `phoneAi.languageCheck.cjkShare` of the words and characters, and under
/// `minCommonEnglishShare` of the Latin words common English (app.json).
/// Real English and Mandarin-English speech sits near 90%; French written by
/// X-ASR near 30%.
bool localSpeechMissed(Iterable<String> lines, int durationMs) {
  final all = lines.toList();
  if (localSpeechSparse(all, durationMs)) return true;
  if (durationMs < kLanguageCheckMinMs) return false;
  final text = all.join(' ');
  final words = [for (final m in _latinWord.allMatches(text)) m.group(0)!];
  if (words.length < kLanguageCheckMinWords) return false;
  final check = appTuning.phoneAi.languageCheck;
  final cjk = _cjkChar.allMatches(text).length;
  if (cjk >= check.cjkShare * (cjk + words.length)) return false;
  return commonEnglishShare(words) < check.minCommonEnglishShare;
}

class LocalNotesNotifier extends StateNotifier<Map<String, Set<LocalNote>>> {
  LocalNotesNotifier() : super(const {}) {
    _loaded = _load();
  }

  late final Future<void> _loaded;

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(PrefKeys.localRecordingNotes);
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, Object?>;
      final out = <String, Set<LocalNote>>{
        for (final e in map.entries)
          e.key: {
            for (final n in (e.value as List? ?? const [])) ?LocalNote.values.asNameMap()[n],
          },
      }..removeWhere((_, notes) => notes.isEmpty);
      if (mounted) state = {...out, ...state};
    } catch (e) {
      // Unreadable (an edit by hand, an older format): start empty; the
      // notes are hints, a job sets them again.
      if (kDebugMode) debugPrint('[LocalNotes] unreadable: $e');
    }
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      PrefKeys.localRecordingNotes,
      jsonEncode({for (final e in state.entries) e.key: [for (final n in e.value) n.name]}),
    );
  }

  /// Shows ([on]) or hides [note] on recording [id].
  Future<void> set(String id, LocalNote note, bool on) async {
    await _loaded;
    if (!mounted || (state[id]?.contains(note) ?? false) == on) return;
    final notes = {...?state[id]};
    on ? notes.add(note) : notes.remove(note);
    state = {...state}..[id] = notes;
    if (notes.isEmpty) state = {...state}..remove(id);
    await _save();
  }

  /// Recordings whose phone transcript is in a language the phone doesn't
  /// know ([LocalNote.littleSpeech]). Re-tag all skips them, like auto-tag:
  /// their tags and gist would be invented.
  Future<Set<String>> missedSpeechIds() async {
    await _loaded;
    return {
      for (final e in state.entries)
        if (e.value.contains(LocalNote.littleSpeech)) e.key,
    };
  }

  /// A deleted recording: all its notes go.
  Future<void> clear(String id) async {
    await _loaded;
    if (!mounted || !state.containsKey(id)) return;
    state = {...state}..remove(id);
    await _save();
  }
}

final localNotesProvider =
    StateNotifierProvider<LocalNotesNotifier, Map<String, Set<LocalNote>>>((ref) => LocalNotesNotifier());

/// Which speech model on the phone made each recording's transcript (X-ASR
/// or SenseVoice; an older usage row only says 'this-phone'). Set by the
/// transcription job when a phone transcript is saved; cleared when the
/// recording is deleted or transcribed again in the cloud.
class LocalSpeechModelsNotifier extends StateNotifier<Map<String, LocalAsrModel>> {
  LocalSpeechModelsNotifier() : super(const {}) {
    _loaded = _load();
  }

  late final Future<void> _loaded;

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(PrefKeys.localSpeechModels);
      if (raw == null) return;
      final names = LocalAsrModel.values.asNameMap();
      final out = <String, LocalAsrModel>{
        for (final e in (jsonDecode(raw) as Map<String, Object?>).entries)
          e.key: ?names[e.value],
      };
      if (mounted) state = {...out, ...state};
    } catch (e) {
      // Unreadable: start empty; it only picks a label over the transcript.
      if (kDebugMode) debugPrint('[LocalSpeechModels] unreadable: $e');
    }
  }

  /// [model] made recording [id]'s transcript; null = not the phone (or
  /// gone).
  Future<void> set(String id, LocalAsrModel? model) async {
    await _loaded;
    if (!mounted || state[id] == model) return;
    state = model == null ? ({...state}..remove(id)) : {...state, id: model};
    await (await SharedPreferences.getInstance())
        .setString(PrefKeys.localSpeechModels, jsonEncode({for (final e in state.entries) e.key: e.value.name}));
  }
}

final localSpeechModelsProvider = StateNotifierProvider<LocalSpeechModelsNotifier, Map<String, LocalAsrModel>>(
    (ref) => LocalSpeechModelsNotifier());

/// The phone speech model of recording [recordingId]'s transcript, or null
/// (not transcribed on the phone). autoDispose: per recording.
final localSpeechModelProvider = Provider.autoDispose
    .family<LocalAsrModel?, String>((ref, recordingId) => ref.watch(localSpeechModelsProvider)[recordingId]);
