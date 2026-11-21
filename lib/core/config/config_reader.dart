// Typed reads from an editable JSON file (CODING_BEST_PRACTICES §1) that
// never throw: a missing, wrong-typed or out-of-range value is reported and
// replaced by the caller's safe value, so a bad edit can't stop holo from
// starting. The content tests fail on every report.

import 'dart:convert';

/// One JSON object being read, with the path used in reports.
class ConfigReader {
  ConfigReader(this._json, this.where, this.report);

  /// [text] as a JSON object; a text that isn't one is a [FormatException].
  factory ConfigReader.root(String text, String where, void Function(String problem) report) {
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic>) throw FormatException('$where must be a JSON object');
    return ConfigReader(json, where, report);
  }

  final Map<String, dynamic> _json;
  final String where;
  final void Function(String problem) report;

  Iterable<String> get keys => _json.keys;

  bool has(String key) => _json.containsKey(key);

  /// Reports every key not in [allowed].
  void onlyKeys(Set<String> allowed) {
    for (final k in _json.keys) {
      if (!allowed.contains(k)) report('$where: unknown key "$k"');
    }
  }

  /// The object at [key]; a missing or non-object value reads as empty
  /// (reported unless [optional] and absent).
  ConfigReader object(String key, {bool optional = false}) {
    final v = _json[key];
    if (v is Map<String, dynamic>) return ConfigReader(v, '$where.$key', report);
    if (v != null || !optional) report('$where: "$key" must be an object');
    return ConfigReader(const {}, '$where.$key', report);
  }

  String text(String key, {required String fallback, bool optional = false}) {
    final v = _json[key];
    if (v is String && v.trim().isNotEmpty) return v;
    if (v != null || !optional) report('$where: "$key" must be some text');
    return fallback;
  }

  /// Text that may be empty, or null when [key] holds no text.
  String? textOrEmpty(String key) {
    final v = _json[key];
    return v is String ? v : null;
  }

  /// An https address (it may hold `{name}` placeholders).
  String url(String key, {required String fallback, bool optional = false}) {
    final v = text(key, fallback: '', optional: optional);
    if (v.isEmpty) return fallback;
    if (!isHttpsUrl(v)) {
      report('$where: "$key" must be an https:// address, not "$v"');
      return fallback;
    }
    return v;
  }

  /// An API path: starts with `/` (it may hold `{name}` placeholders).
  String path(String key, {required String fallback}) {
    final v = text(key, fallback: '');
    if (v.startsWith('/')) return v;
    if (v.isNotEmpty) report('$where: "$key" must start with "/", not "$v"');
    return fallback;
  }

  int whole(String key, {required int fallback, int min = 0, bool optional = false}) {
    final v = _json[key];
    if (v is int && v >= min) return v;
    if (v != null || !optional) report('$where: "$key" must be a whole number of $min or more, not "$v"');
    return fallback;
  }

  /// A whole number or null when [key] is absent.
  int? wholeOrNull(String key, {int min = 0}) => has(key) ? whole(key, fallback: min, min: min) : null;

  double number(String key, {required double fallback, double min = 0, double? max}) {
    final v = _json[key];
    if (v is num && v.isFinite && v >= min && (max == null || v <= max)) return v.toDouble();
    report('$where: "$key" must be a number from $min${max == null ? ' up' : ' to $max'}, not "$v"');
    return fallback;
  }

  bool flag(String key, {required bool fallback}) {
    final v = _json[key];
    if (v is bool) return v;
    report('$where: "$key" must be true or false, not "$v"');
    return fallback;
  }

  /// Seconds as a [Duration] (at least [min] seconds).
  Duration seconds(String key, {required Duration fallback, int min = 1}) {
    final v = whole(key, fallback: -1, min: min);
    return v < 0 ? fallback : Duration(seconds: v);
  }

  List<ConfigReader> objects(String key) {
    final v = _json[key];
    if (v is! List) {
      report('$where: "$key" must be a list');
      return const [];
    }
    final out = <ConfigReader>[];
    for (final (i, e) in v.indexed) {
      if (e is Map<String, dynamic>) {
        out.add(ConfigReader(e, '$where.$key[$i]', report));
      } else {
        report('$where: "$key[$i]" must be an object');
      }
    }
    return out;
  }

  /// A list of numbers, or null (reported) when [key] holds anything else.
  List<double>? numbers(String key) {
    final v = _json[key];
    if (v is List && v.isNotEmpty && v.every((e) => e is num && e.isFinite)) {
      return [for (final e in v) (e as num).toDouble()];
    }
    report('$where: "$key" must be a list of numbers');
    return null;
  }

  List<String> texts(String key) {
    final v = _json[key];
    if (v is List && v.isNotEmpty && v.every((e) => e is String && e.trim().isNotEmpty)) return v.cast<String>();
    report('$where: "$key" must be a list of texts');
    return const [];
  }

  /// A JSON object as it is in the file (any values), for fields holo
  /// copies into a request body unchanged.
  Map<String, Object?> jsonObject(String key) {
    final v = _json[key];
    if (v is Map<String, dynamic> && v.isNotEmpty) return Map.unmodifiable(v);
    report('$where: "$key" must be an object with at least one field');
    return const {};
  }

  /// A JSON object of text values.
  Map<String, String> textMap(String key) {
    final v = _json[key];
    if (v is Map<String, dynamic> && v.values.every((e) => e is String && e.isNotEmpty)) return v.cast<String, String>();
    report('$where: "$key" must be an object of texts');
    return const {};
  }
}

/// True for an absolute `https://` address with a host.
bool isHttpsUrl(String s) {
  final uri = Uri.tryParse(s.replaceAll(RegExp(r'\{\w+\}'), 'x'));
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

/// [template] with each `{name}` replaced by [values]`[name]`.
String fillTemplate(String template, Map<String, String> values) =>
    template.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => values[m[1]] ?? m[0]!);
