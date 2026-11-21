// The Ask across recordings screen's scope counts (library_chat_screen.dart):
// what a question in a scope would send and consider, and the Tag ▾ counts.
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/providers/recordings_provider.dart';
import '../services/library_ask.dart';

/// Characters a question in [scope] sends at most, for the model menu's
/// estimate: the whole scope, capped where holo starts picking recordings.
final askScopeCharsProvider = FutureProvider.autoDispose.family<int, String>((ref, encoded) async {
  final db = ref.watch(databaseProvider);
  final scoped = await resolveLibraryScopeIds(db, LibraryScope.decode(encoded), now: ref.read(clockProvider)());
  final chars = scoped.fold<int>(0, (s, r) => s + r.chars);
  return math.min(chars, LibraryAsk.readAllUnderTokens * 4);
});

/// How many recordings a question in [scope] would consider: the same rule
/// Ask uses ([resolveLibraryScope]: transcribed, with transcript text).
/// Live: counts again when recordings, transcripts or tags change.
final askScopeCountProvider = FutureProvider.autoDispose.family<int, String>((ref, encoded) async {
  ref.watch(recordingsWithTranscriptProvider);
  ref.watch(tagCountsProvider);
  final db = ref.watch(databaseProvider);
  final scoped = await resolveLibraryScopeIds(db, LibraryScope.decode(encoded), now: ref.read(clockProvider)());
  return scoped.length;
});

/// The Ask screen's Tag ▾ counts: per tag, the recordings [encoded] (the
/// scope without its tag) would add, so they match the line under the
/// chips. Live like [askScopeCountProvider].
final askScopeTagCountsProvider = FutureProvider.autoDispose.family<Map<String, int>, String>((ref, encoded) async {
  ref.watch(recordingsWithTranscriptProvider);
  ref.watch(tagCountsProvider);
  final db = ref.watch(databaseProvider);
  return libraryTagCounts(db, LibraryScope.decode(encoded), now: ref.read(clockProvider)());
});
