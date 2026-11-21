// One editable file under assets/config/ or assets/text/ (CODING_BEST_PRACTICES
// §1): where it is, and the function that reads its text into the app. The
// list of every such file is in lib/config_files.dart.

/// [asset] is the path in the bundle (and, for tests, on disk from the
/// project root). [read] parses the text; it must never throw: a bad file
/// is logged and leaves the previous values in place.
typedef ConfigFile = ({String asset, void Function(String text) read});
