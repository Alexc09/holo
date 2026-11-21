import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/settings/providers/settings_provider.dart';
import '../config/api_provider.dart';
import '../config/pref_keys.dart';

export '../config/api_provider.dart' show ApiProvider;

enum KeyIssueKind {
  /// The service refused the key (401/403): wrong, revoked or expired.
  invalid,

  /// Bedrock only: the key is fine but model access isn't granted in the
  /// selected region. AWS words this "X is not available for this account",
  /// which reads like an entitlement problem but is a per-region grant.
  wrongRegion,
}

/// A provider rejected the stored key on a real request.
@immutable
class KeyIssue {
  final ApiProvider provider;
  final KeyIssueKind kind;

  /// The service's own error text (for a details view / logs).
  final String serverMessage;
  final int? statusCode;
  final DateTime at;

  /// Last 4 characters of the key that was rejected. The issue only applies
  /// while the stored key still ends this way, so editing the key clears it
  /// without the settings code having to know about key health.
  final String? keyTail;

  /// Bedrock region the request went to; a region change clears a
  /// wrong-region issue the same way.
  final String? region;

  const KeyIssue({
    required this.provider,
    required this.kind,
    required this.serverMessage,
    required this.at,
    this.statusCode,
    this.keyTail,
    this.region,
  });

  /// Home banner title: "OpenAI key stopped working".
  String get headline => switch (kind) {
        KeyIssueKind.invalid => '${provider.label} key stopped working',
        KeyIssueKind.wrongRegion => 'Bedrock isn’t set up in ${region ?? 'this region'}',
      };

  /// Home banner second line.
  String get detail => switch (kind) {
        KeyIssueKind.invalid => 'New transcripts and summaries wait until you update it.',
        KeyIssueKind.wrongRegion =>
          'Your key works, but model access isn’t turned on in ${region ?? 'this region'}. '
              'Pick the region where you enabled it.',
      };

  /// Settings key-row status ("Rejected · Fix").
  String get shortLabel => switch (kind) {
        KeyIssueKind.invalid => 'Rejected',
        KeyIssueKind.wrongRegion => 'Wrong region',
      };

  Map<String, dynamic> toJson() => {
        'provider': provider.id,
        'kind': kind.name,
        'message': serverMessage,
        'statusCode': statusCode,
        'at': at.toIso8601String(),
        'keyTail': keyTail,
        'region': region,
      };

  static KeyIssue? fromJson(Map<String, dynamic> json) {
    final provider = ApiProvider.fromId(json['provider'] as String?);
    final kind = KeyIssueKind.values.asNameMap()[json['kind']];
    final at = DateTime.tryParse(json['at'] as String? ?? '');
    if (provider == null || kind == null || at == null) return null;
    return KeyIssue(
      provider: provider,
      kind: kind,
      serverMessage: json['message'] as String? ?? '',
      statusCode: (json['statusCode'] as num?)?.toInt(),
      at: at,
      keyTail: json['keyTail'] as String?,
      region: json['region'] as String?,
    );
  }

  /// True while the stored key/region are still the ones that were rejected.
  bool appliesTo({required String currentKey, String? currentRegion}) {
    if (currentKey.isEmpty) return false;
    if (keyTail != null && keyTail != KeyHealth.tailOf(currentKey)) return false;
    if (kind == KeyIssueKind.wrongRegion &&
        region != null &&
        currentRegion != null &&
        region != currentRegion) {
      return false;
    }
    return true;
  }
}

/// Remembers which provider keys were rejected by a real request (401/403)
/// and forgets it on the next success.
///
/// Static, like `BackgroundWorkKeeper` and `CustomModelStore`, because the
/// reporters are the API clients, which hold no Riverpod ref. UI reads it
/// through [keyIssuesProvider].
class KeyHealth {
  KeyHealth._();

  /// Current issues by provider. Not filtered by key/region; use
  /// [keyIssuesProvider] for what the UI should show.
  static final ValueNotifier<Map<ApiProvider, KeyIssue>> issues =
      ValueNotifier(const {});

  static Future<void>? _loading;

  // Plain prefs (not secure storage): nothing secret is stored, and the
  // values are deliberately not in the settings export (device/key specific).
  static String _prefKey(ApiProvider p) => PrefKeys.keyStatus(p.id);

  static String tailOf(String key) {
    final k = key.trim();
    return k.length <= 4 ? k : k.substring(k.length - 4);
  }

  /// Reads persisted issues once. Safe to call repeatedly.
  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final loaded = <ApiProvider, KeyIssue>{};
      for (final p in ApiProvider.keyed) {
        final raw = prefs.getString(_prefKey(p));
        if (raw == null) continue;
        try {
          final issue = KeyIssue.fromJson(jsonDecode(raw) as Map<String, dynamic>);
          if (issue != null) loaded[p] = issue;
        } catch (_) {
          await prefs.remove(_prefKey(p));
        }
      }
      // Anything reported before the load finished wins over disk.
      issues.value = {...loaded, ...issues.value};
    } catch (_) {
      // No prefs (e.g. a test without a mock) — run in memory only.
    }
  }

  /// Decides between "the key is wrong" and "the key is fine, the region is
  /// wrong" from a 401/403 response. Returns null when [statusCode] isn't an
  /// auth failure at all.
  static KeyIssueKind? classify(ApiProvider provider, int? statusCode, String message) {
    if (statusCode != 401 && statusCode != 403) return null;
    if (provider == ApiProvider.bedrock && statusCode == 403) {
      final m = message.toLowerCase();
      // Verified 2026-09-10: same account + key + model id worked in
      // ap-southeast-1 and returned this in us-east-1.
      if (m.contains('not available for this account') ||
          m.contains('don\'t have access to the model') ||
          m.contains('do not have access to the model')) {
        return KeyIssueKind.wrongRegion;
      }
    }
    return KeyIssueKind.invalid;
  }

  /// Called by a client when a request came back 401/403. Ignores any other
  /// status. Never throws.
  static Future<void> reportRejected(
    ApiProvider provider, {
    required int? statusCode,
    required String serverMessage,
    String? apiKey,
    String? region,
  }) async {
    // An OpenAI-compatible model's key belongs to its address, not to a
    // provider row; its errors are told where they happen (toast, tray).
    // The phone has no key at all.
    if (provider.perModelKey || !provider.needsKey) return;
    final kind = classify(provider, statusCode, serverMessage);
    if (kind == null) return;
    await load();
    final issue = KeyIssue(
      provider: provider,
      kind: kind,
      serverMessage: serverMessage,
      statusCode: statusCode,
      at: DateTime.now(),
      keyTail: apiKey == null || apiKey.isEmpty ? null : tailOf(apiKey),
      region: provider == ApiProvider.bedrock ? region : null,
    );
    final previous = issues.value[provider];
    // Ten chunk workers failing at once report the same thing ten times.
    if (previous != null &&
        previous.kind == issue.kind &&
        previous.keyTail == issue.keyTail &&
        previous.region == issue.region &&
        previous.serverMessage == issue.serverMessage) {
      return;
    }
    issues.value = {...issues.value, provider: issue};
    await _persist(provider, issue);
  }

  /// Called by a client after any successful request with this provider's
  /// key. Cheap when nothing is recorded (an in-memory lookup).
  static Future<void> reportSuccess(ApiProvider provider) async {
    if (provider.perModelKey || !provider.needsKey) return;
    await load();
    if (!issues.value.containsKey(provider)) return;
    await clear(provider);
  }

  /// Forget the issue, e.g. after the user saved or re-verified the key.
  static Future<void> clear(ApiProvider provider) async {
    await load();
    if (issues.value.containsKey(provider)) {
      issues.value = Map.of(issues.value)..remove(provider);
    }
    await _persist(provider, null);
  }

  static Future<void> _persist(ApiProvider provider, KeyIssue? issue) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (issue == null) {
        await prefs.remove(_prefKey(provider));
      } else {
        await prefs.setString(_prefKey(provider), jsonEncode(issue.toJson()));
      }
    } catch (e) {
      // The notice still shows this session; it just won't survive a restart.
      if (kDebugMode) debugPrint('[KeyHealth] could not save the key notice: $e');
    }
  }

  /// Test hook: forget everything in memory and allow a fresh [load].
  @visibleForTesting
  static void resetForTest() {
    _loading = null;
    issues.value = const {};
  }
}

class _RawKeyIssuesNotifier extends Notifier<Map<ApiProvider, KeyIssue>> {
  @override
  Map<ApiProvider, KeyIssue> build() {
    void onChange() => state = KeyHealth.issues.value;
    KeyHealth.issues.addListener(onChange);
    ref.onDispose(() => KeyHealth.issues.removeListener(onChange));
    unawaited(KeyHealth.load());
    return KeyHealth.issues.value;
  }
}

final _rawKeyIssuesProvider =
    NotifierProvider<_RawKeyIssuesNotifier, Map<ApiProvider, KeyIssue>>(
  _RawKeyIssuesNotifier.new,
);

String _storedKey(SettingsState s, ApiProvider p) => s.apiKeyFor(p);

/// Rejected keys the UI should show (Home "key stopped working" banner,
/// Settings "Rejected · Fix"). An issue disappears on its own once the user
/// changes that key (or, for wrong region, the Bedrock region), and on the
/// next successful request.
final keyIssuesProvider = Provider<Map<ApiProvider, KeyIssue>>((ref) {
  final raw = ref.watch(_rawKeyIssuesProvider);
  final settings = ref.watch(settingsProvider).valueOrNull;
  if (settings == null || raw.isEmpty) return raw;
  return {
    for (final e in raw.entries)
      if (e.value.appliesTo(
        currentKey: _storedKey(settings, e.key),
        currentRegion: settings.bedrockRegion,
      ))
        e.key: e.value,
  };
});

/// The issue for one provider, or null when its key is healthy.
final keyIssueProvider = Provider.family<KeyIssue?, ApiProvider>(
  (ref, provider) => ref.watch(keyIssuesProvider)[provider],
);

/// Whether a key is saved for [ApiProvider]. True while settings are still
/// loading so a "no key" banner never flashes on start-up.
final hasKeyProvider = Provider.family<bool, ApiProvider>((ref, provider) {
  // The phone needs none.
  if (!provider.needsKey) return true;
  final settings = ref.watch(settingsProvider).valueOrNull;
  if (settings == null) return true;
  return _storedKey(settings, provider).trim().isNotEmpty;
});

/// Whether any provider key is saved (drives the no-key banner and the
/// "Add a key to transcribe" row). True while settings are still loading.
final hasAnyKeyProvider = Provider<bool>((ref) {
  final settings = ref.watch(settingsProvider).valueOrNull;
  if (settings == null) return true;
  return ApiProvider.keyed.any((p) => _storedKey(settings, p).trim().isNotEmpty);
});
