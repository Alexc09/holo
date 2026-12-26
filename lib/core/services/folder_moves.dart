import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A folder that is about to stop existing under the name [from]: renamed to
/// [to], or deleted ([to] is then Default). Never compared by value: the same
/// folder can be made and deleted twice.
class FolderMove {
  FolderMove(this.from, this.to);
  final String from;
  final String to;
}

/// The last [FolderMove], said right before the saved recordings move. For
/// whoever holds a folder's name outside the database: the recording running
/// now. In core/ because the folder list (library) and the recorder can't
/// import each other.
final folderMoveProvider = StateProvider<FolderMove?>((ref) => null);
