/// What a finished restore did. It counts as done either way ("Restore
/// complete", then Restart holo); a part that was skipped is said under it.
class RestoreResult {
  const RestoreResult({this.voicesSkipped = false});

  /// The backup's voice profiles couldn't be read (or written), so the ones
  /// saved before the restore were kept (user decision, 2026-11-21).
  final bool voicesSkipped;

  /// Every part of the backup was restored.
  bool get isComplete => !voicesSkipped;
}
