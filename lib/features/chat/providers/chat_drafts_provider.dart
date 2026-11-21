import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Unsent text in a chat composer, kept in memory while the app runs, so a
/// question typed on a recording's Chat (or Ask across recordings) is still
/// there after leaving the page and coming back (FEATURES A1, QA 1b-B3).
/// Never written to disk: a restart starts with empty boxes.
class ChatDrafts {
  final _textByKey = <String, String>{};

  /// The key of a recording's Chat.
  static String recordingKey(String recordingId) => 'recording:$recordingId';

  /// The key of Ask across recordings (one composer for the whole page).
  static const libraryKey = 'library';

  String? read(String key) => _textByKey[key];

  /// Stores [text] for [key]; a blank box (sent or cleared) drops the draft.
  void write(String key, String text) {
    if (text.trim().isEmpty) {
      _textByKey.remove(key);
    } else {
      _textByKey[key] = text;
    }
  }
}

/// App-wide on purpose (CODING_BEST_PRACTICES §4): a draft must outlive the
/// page it was typed on.
final chatDraftsProvider = Provider<ChatDrafts>((ref) => ChatDrafts());
