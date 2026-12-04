import '../config/custom_models.dart';
import 'constants.dart';

/// A readable name for any stored model id (Q3 #4): an id from the catalog
/// or the user's custom models ([models], usually `allModelsProvider`), a
/// Claude id with a Bedrock region/inference prefix or version suffix
/// ("us.anthropic.claude-sonnet-5-5-v1:0"), or a retired model. Unknown ids
/// come back without their routing prefix rather than as a raw id, and a
/// deleted custom model's `<base URL>#<ID>` id as its ID.
String modelDisplayName(List<AIModel> models, String id) {
  final all = [...models, ...AppConstants.anthropicFallbackModels, ...AppConstants.retiredModels];
  for (final m in all) {
    if (m.id == id) return m.displayName;
  }
  final key = _bare(id);
  for (final m in all) {
    if (_bare(m.id) == key) return m.displayName;
  }
  if (key.startsWith('claude-')) return _claude(key);
  return key.isEmpty ? id : CustomModel.shownModelId(key);
}

final _prefix = RegExp(r'^(?:(?:global|us|eu|apac|ap|jp|au|ca|us-gov)\.)?(?:anthropic\.)?');
final _suffix = RegExp(r'-v\d+(?::\d+)?$');

/// The id without a Bedrock routing prefix or version suffix.
String _bare(String id) => id.trim().replaceFirst(_prefix, '').replaceFirst(_suffix, '');

/// "claude-sonnet-5-5" → "Claude Sonnet 5.5", "claude-3-5-haiku-20241022" →
/// "Claude 3.5 Haiku".
String _claude(String key) {
  final parts = key.split('-').where((p) => p.isNotEmpty && !RegExp(r'^\d{8}$').hasMatch(p)).toList();
  final words = <String>[];
  for (final p in parts) {
    final digits = RegExp(r'^\d+$').hasMatch(p);
    if (digits && words.isNotEmpty && RegExp(r'^\d+(\.\d+)*$').hasMatch(words.last)) {
      words[words.length - 1] = '${words.last}.$p';
    } else {
      words.add(digits ? p : '${p[0].toUpperCase()}${p.substring(1)}');
    }
  }
  return words.join(' ');
}
