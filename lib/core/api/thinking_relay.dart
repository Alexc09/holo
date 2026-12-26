/// Hands a provider's thinking text to `TextModelClient.stream`'s
/// `onThinking`. A new part (another summary, or thinking after some answer
/// text) starts a new paragraph, so the pieces simply join up.
class ThinkingRelay {
  ThinkingRelay(this._onThinking);

  /// Null: nobody listens, and nothing is kept.
  final void Function(String delta)? _onThinking;

  Object? _part;
  bool _answeredSince = false;

  /// The end of what was handed on, enough to see its line breaks.
  String _tail = '';

  /// One piece of thinking; null or empty does nothing. [part] says which
  /// part it belongs to, for a provider that numbers them.
  void add(String? text, {Object? part}) {
    final onThinking = _onThinking;
    if (onThinking == null || text == null || text.isEmpty) return;
    final newParagraph = _tail.isNotEmpty && (part != _part || _answeredSince);
    final delta = newParagraph ? '$_missingBreak$text' : text;
    _part = part;
    _answeredSince = false;
    final end = '$_tail$delta';
    _tail = end.length <= 2 ? end : end.substring(end.length - 2);
    onThinking(delta);
  }

  /// Answer text arrived.
  void answered() => _answeredSince = true;

  String get _missingBreak => _tail == '\n\n'
      ? ''
      : _tail.endsWith('\n')
          ? '\n'
          : '\n\n';
}
