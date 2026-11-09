import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';
import '../../../core/utils/constants.dart';
import '../../home/providers/recordings_provider.dart';
import '../../settings/providers/custom_models_provider.dart';
import '../../settings/providers/settings_provider.dart';

final chatMessagesProvider =
    StreamProvider.family<List<ChatMessage>, String>((ref, recordingId) {
  final db = ref.watch(databaseProvider);
  return db.watchChatMessages(recordingId);
});

final selectedModelProvider = StateProvider<AIModel>((ref) {
  final models = ref.watch(allModelsProvider);
  return resolveModel(models, AppConstants.defaultChatModel, AppConstants.defaultChatModel);
});

final chatSendingProvider = StateProvider<bool>((ref) => false);

final streamingMessageProvider = StateProvider<String?>((ref) => null);

Future<Map<String, String?>> loadApiKeys() => loadApiKeysSecure();
