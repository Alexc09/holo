import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/providers/recordings_provider.dart' show databaseProvider;
import '../models/voice_models.dart';
import '../services/voice_repository.dart';

final voiceRepositoryProvider =
    Provider<VoiceProfileRepository>((ref) => VoiceProfileRepository(ref.watch(databaseProvider)));

/// Everyone in Settings › Voice profiles, in list order.
final voicePeopleProvider =
    StreamProvider<List<VoicePerson>>((ref) => ref.watch(voiceRepositoryProvider).watchPeople());

/// One person (null once deleted).
final voicePersonProvider = StreamProvider.family<VoicePerson?, String>((ref, id) => ref
    .watch(voiceRepositoryProvider)
    .watchPeople()
    .map((people) => people.where((p) => p.id == id).firstOrNull));

/// True when at least one voice profile is saved (false while loading).
final hasVoiceProfilesProvider =
    Provider<bool>((ref) => (ref.watch(voicePeopleProvider).valueOrNull ?? const []).isNotEmpty);
