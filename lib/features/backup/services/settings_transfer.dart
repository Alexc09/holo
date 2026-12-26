import 'dart:io';
import 'dart:convert';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/config/api_config.dart';
import '../../../core/config/custom_models.dart';
import '../../../core/config/pref_keys.dart';
import '../../../core/utils/constants.dart';
import '../../local_ai/providers/ai_place.dart' show alignPicksToAiPlace;
import '../../local_ai/services/local_ai.dart' show isLocalSummaryModel, isLocalTagModel;
import '../../recording/services/audio_recorder_service.dart' show RecordingQuality;
import 'backup_errors.dart';
import 'backup_saver.dart';

/// The settings file: "Export settings" / "Import settings", and the
/// `settings.json` inside a full backup.
class SettingsTransfer {
  // The key strings double as JSON field names in exported settings files, so
  // they are literal here (not PrefKeys) and must never change.
  //
  // F1 ADDS NEW PREF KEYS HERE: one line in `_settingsKeys` and the matching
  // default in `_settingsDefaults` (the default decides the exported type:
  // bool / int / double / String / List<String>).
  static const _settingsKeys = [
    'bedrock_region',
    'default_chat_model',
    'default_summary_model',
    'auto_transcribe',
    'storage_folder',
    'auto_tag',
    'default_tag_model',
    'custom_models',
    'configured_tags',
    'allow_ai_suggested_tags',
    'max_concurrent_chunks',
    'summary_prompt',
    'tag_prompt',
    'app_theme_mode',
    // Added with the holo redesign (N32)
    'default_transcription_model',
    'custom_folders',
    'folder_order',
    'sort_order',
    // holo redesign prefs (F1). Deliberately NOT exported: data_use_consent /
    // data_use_consent_at (per install), recent_searches (device-local),
    // key_status_* (device- and key-specific health from D2).
    'reduce_transparency',
    'auto_summary',
    'folder_last_used',
    // Providers picked in onboarding (P1). The Gemini / OpenRouter / Anthropic keys live
    // in secure storage like the others and are never exported, and so do the
    // keys of OpenAI-compatible custom models (`custom_models` holds their
    // base URL, never a key).
    'voice_provider',
    'text_provider',
    // Settings › Language for AI notes (1.1.3); '' = same as the recording.
    'summary_language',
    // Voice profiles (v9): ask who was in a recording when it stops.
    'ask_who_was_speaking',
    // Storage & backup › Recording quality (E9): 'standard' / 'high'.
    'recording_quality',
    // Chat model menu › Save on follow-up questions (E10).
    'save_on_follow_ups',
    // Settings › Prompts › Rough notes prompt (1.1.8); '' = the default.
    // Deliberately NOT exported (per phone, like keys):
    // ai_place and the phone AI settings, GPU check, model downloads,
    // mobile-data switch and per-recording phone notes. Applying a file
    // puts its speech and tag picks in line with this phone's Where AI runs
    // instead ([alignPicksToAiPlace]).
    'rough_notes_prompt',
    // Settings › Prompts › Local tagging prompt (1.1.9); '' = the default.
    'local_tag_prompt',
    // Settings › Local inference › Long recordings (1.1.9): true = First 15
    // minutes only.
    'local_tags_first_part_only',
  ];

  static Map<String, Object> get _settingsDefaults => {
        'bedrock_region': 'ap-southeast-1',
        'default_chat_model': AppConstants.defaultChatModel,
        'default_summary_model': AppConstants.defaultSummaryModel,
        'auto_transcribe': false,
        'storage_folder': '',
        'auto_tag': true,
        'default_tag_model': AppConstants.defaultTagModel,
        'custom_models': const <String>[],
        'configured_tags': const <String>[],
        'allow_ai_suggested_tags': true, // on unless turned off (2026-11-11)
        'max_concurrent_chunks': 15,
        'summary_prompt': '',
        'tag_prompt': '',
        'app_theme_mode': 'pastel',
        'default_transcription_model': AppConstants.defaultTranscriptionModel,
        'custom_folders': const <String>[],
        'folder_order': const <String>[],
        'sort_order': 'newest',
        'reduce_transparency': false,
        'auto_summary': false,
        'voice_provider': 'gemini',
        'text_provider': 'gemini',
        'folder_last_used': '{}', // JSON map folder → last-used time, pairs with custom_folders
        'summary_language': '',
        'ask_who_was_speaking': true,
        'recording_quality': RecordingQuality.fallback.id,
        'save_on_follow_ups': true,
        'rough_notes_prompt': '',
        'local_tag_prompt': '',
        'local_tags_first_part_only': false,
      };

  /// Whether [value] can be saved for a setting whose default is [def]: a
  /// value of another type would break every later read of that setting. A
  /// list keeps its text entries.
  static bool _fitsDefault(Object? value, Object def) => switch (def) {
        bool() => value is bool,
        int() => value is int,
        double() => value is num,
        String() => value is String,
        _ => value is List,
      };

  static const _settingsFileVersion = 1;

  /// Exported, but kept as it is on this phone by Import settings (user,
  /// 2026-11-23): a file saved before a Recordings folder was picked would
  /// send new recordings back to holo's own storage. A full restore still
  /// applies it ("Everything on this phone … will be replaced").
  static const _keptByImportSettings = {'storage_folder'};

  /// The settings map written by "Export settings" and into `settings.json`
  /// inside a full backup.
  Future<Map<String, dynamic>> buildSettingsMap() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = <String, dynamic>{
      'version': _settingsFileVersion,
      'exported_at': DateTime.now().toIso8601String(),
    };
    for (final key in _settingsKeys) {
      final def = _settingsDefaults[key];
      Object? value;
      if (def is bool) {
        value = prefs.getBool(key);
      } else if (def is int) {
        value = prefs.getInt(key);
      } else if (def is double) {
        value = prefs.getDouble(key);
      } else if (def is List) {
        value = prefs.getStringList(key);
      } else {
        value = prefs.getString(key);
      }
      settings[key] = value ?? def;
    }
    return settings;
  }

  Future<String> exportSettings() async {
    await BackupSaver.deleteStaleBackups();
    final settings = await buildSettingsMap();
    final cacheDir = await getTemporaryDirectory();
    final dateStr = DateFormat('yyyyMMdd').format(DateTime.now());
    final outputPath = p.join(cacheDir.path, 'holo_settings_$dateStr.json');
    final file = File(outputPath);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(settings));
    return outputPath;
  }

  /// Model ids inside a settings file's `custom_models` entries.
  Iterable<String> _customModelIdsFrom(dynamic raw) {
    if (raw is! List) return const [];
    final ids = <String>[];
    for (final entry in raw) {
      if (entry is! String) continue;
      try {
        final decoded = jsonDecode(entry);
        if (decoded is Map<String, dynamic>) {
          final id = (decoded['id'] as String?)?.trim();
          if (id != null && id.isNotEmpty) ids.add(id);
        }
      } catch (_) {
        // Ignore malformed entries.
      }
    }
    return ids;
  }

  /// [data] with its custom models off the ids holo has built in since, and
  /// its own picks moved with them (as [CustomModelStore.load] does for this
  /// phone's). Done inside the file: a pick this phone keeps is never one of
  /// the file's models.
  static Map<String, dynamic> _withOwnCustomIds(Map<String, dynamic> data) {
    final raw = data[PrefKeys.customModels];
    if (raw is! List) return data;
    final (:entries, :moved) = CustomModelStore.moveTakenIds(raw.whereType<String>().toList());
    if (moved.isEmpty) return data;
    return {
      ...data,
      PrefKeys.customModels: entries,
      for (final key in PrefKeys.textModelPicks)
        if (moved.containsKey(data[key])) key: moved[data[key]],
    };
  }

  Future<void> importSettings(String jsonPath) async {
    final file = File(jsonPath);
    if (!file.existsSync()) {
      throw Exception('Settings file not found');
    }

    // A holo export is a JSON object with at least one known settings key
    // (exports always carry all of them; v1-era files had no `version`).
    // Broken JSON, other JSON, or a binary file is refused before anything
    // is written.
    Object? data;
    try {
      data = jsonDecode(await file.readAsString());
    } on FormatException {
      throw const SettingsImportException(SettingsImportException.notSettings);
    } on FileSystemException {
      // Not UTF-8 text (a binary file renamed .json): the read can't decode it.
      throw const SettingsImportException(SettingsImportException.notSettings);
    }
    if (data is! Map<String, dynamic> || !_settingsKeys.any(data.containsKey)) {
      throw const SettingsImportException(SettingsImportException.notSettings);
    }
    await applySettingsMap(data, keep: _keptByImportSettings);
  }

  /// The plain sentence shown under "Couldn’t import settings" for [e].
  static String settingsImportFailureReason(Object e) => switch (e) {
        SettingsImportException(:final message) => message,
        _ => 'The file couldn’t be read. Try again, or pick another file.',
      };

  /// Throws when [data] is from a version of holo this one can't read.
  static void checkVersion(Map<String, dynamic> data) {
    final version = data['version'] as int? ?? 0;
    if (version > _settingsFileVersion) {
      throw SettingsImportException(
        'This settings file was created by a newer version of the app (v$version). '
        'Please update the app to restore it.',
      );
    }
  }

  /// Keys are never in the file: an OpenAI-compatible model whose address
  /// has a key on this phone keeps it, any other shows "Needs a key"; keys
  /// of addresses no imported model uses are deleted.
  static Future<void> pruneCustomModelKeys() => CustomModelKeys.prune(CustomModelStore.models);

  /// Writes the known keys of an exported settings map into SharedPreferences.
  /// Unknown keys and values of the wrong type are ignored; model ids retired
  /// since the export are remapped.
  /// Keys in [keep] keep this phone's value. A value that can't be saved (a
  /// full phone) throws [FileSystemException]. [pruneKeys] off: the caller
  /// calls [pruneCustomModelKeys] once there is no way back (a deleted key
  /// can't be restored).
  Future<void> applySettingsMap(Map<String, dynamic> data, {Set<String> keep = const {}, bool pruneKeys = true}) async {
    checkVersion(data);

    data = _withOwnCustomIds(data);

    final prefs = await SharedPreferences.getInstance();
    // Custom model ids come from the file being imported, not the current
    // store — the imported defaults may reference models this device doesn't
    // have yet, and `custom_models` is restored in the same pass below.
    final validModelIds = {
      ...AppConstants.availableModels.map((m) => m.id),
      ..._customModelIdsFrom(data['custom_models']),
    };
    const modelKeys = {'default_chat_model', 'default_summary_model', 'default_tag_model'};

    final defaults = _settingsDefaults;
    for (final key in _settingsKeys) {
      if (!data.containsKey(key) || keep.contains(key)) continue;
      var value = data[key];
      final def = defaults[key]!;
      if (!_fitsDefault(value, def)) continue;

      // Files exported before a model-list upgrade carry retired ids. The
      // local models (Qwen's, LFM's) are valid for the tag and summary picks:
      // restored as saved, then put in line with this phone's Where AI runs
      // below.
      final isLocalPick = value is String &&
          (key == 'default_tag_model' && isLocalTagModel(value) ||
              key == 'default_summary_model' && isLocalSummaryModel(value));
      if (modelKeys.contains(key) && value is String && !validModelIds.contains(value) && !isLocalPick) {
        value = AppConstants.replacementModelId(
          value,
          key == 'default_chat_model'
              ? AppConstants.defaultChatModel
              : key == 'default_summary_model'
                  ? AppConstants.defaultSummaryModel
                  : AppConstants.defaultTagModel,
        );
      }

      // Only a quality holo knows is written: anything else (a later
      // build's id) keeps what this phone has, Standard when it has none.
      if (key == 'recording_quality' && !RecordingQuality.values.any((q) => q.id == value)) continue;
      // The region becomes part of the address the Bedrock key is sent to.
      if (key == 'bedrock_region' && ApiConfig.offeredBedrockRegion(value) == null) continue;

      final saved = switch (value) {
        final bool v => await prefs.setBool(key, v),
        final int v => def is double ? await prefs.setDouble(key, v.toDouble()) : await prefs.setInt(key, v),
        final double v => await prefs.setDouble(key, v),
        final String v => await prefs.setString(key, v),
        // `cast<String>()` throws lazily on the first non-String entry and
        // would abort the import half-way; drop foreign entries instead.
        final List v => await prefs.setStringList(key, v.whereType<String>().toList()),
        _ => true,
      };
      if (!saved) throw const FileSystemException('A setting could not be saved');
    }
    // Reload the in-memory registry now, before callers invalidate
    // `customModelsProvider` (it reads the registry synchronously, so it would
    // otherwise rebuild with the pre-import list until a restart).
    await CustomModelStore.load();
    if (pruneKeys) await pruneCustomModelKeys();
    // Where AI runs stays as it was on this phone: the file's speech and tag
    // picks follow it (never the cloud while it is On this phone; never the
    // phone where phone AI is off). Writes nothing for a cloud user with
    // cloud picks.
    await alignPicksToAiPlace();
  }
}
