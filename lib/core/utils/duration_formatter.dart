/// Shared time-formatting helpers, consolidated from per-widget copies.
class DurationFormat {
  DurationFormat._();

  /// Unbounded "mm:ss" — minutes are NOT wrapped at 60 (e.g. "73:05").
  /// Used for elapsed timers and segment timestamps.
  static String timer(Duration d) {
    final seconds = d.inSeconds;
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// A recording's length, the same everywhere it shows (Home tile, the
  /// recording page's meta line, the player's end time): rounded to the
  /// nearest second, "0:37" · "15:08" · "1:02:07".
  static String length(Duration d) {
    final sec = (d.inMilliseconds / 1000).round();
    final h = sec ~/ 3600, m = (sec % 3600) ~/ 60, s = sec % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  /// The player's position label: whole seconds played ("0:14"), and at the
  /// end of the clip (within [endSlack]) the clip's own [length], so a
  /// 22.8 s clip ends on "0:23 / 0:23", never "0:22 / 0:23".
  static String playhead(Duration position, Duration length) {
    if (length > Duration.zero && length - position <= endSlack) return DurationFormat.length(length);
    final d = position < Duration.zero ? Duration.zero : position;
    if (d.inHours > 0) return clock(d);
    return '${d.inMinutes}:${d.inSeconds.remainder(60).toString().padLeft(2, '0')}';
  }

  /// How close to the end a position counts as the end (a decoder can stop
  /// a few ms short of it).
  static const endSlack = Duration(milliseconds: 250);

  /// Clock format: "mm:ss", upgrading to "h:mm:ss" once an hour is reached
  /// (minutes shown modulo 60). [padHours] zero-pads the hour component.
  static String clock(Duration d, {bool padHours = false}) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = d.inHours;
    if (h <= 0) return '$m:$s';
    final hStr = padHours ? h.toString().padLeft(2, '0') : h.toString();
    return '$hStr:$m:$s';
  }
}
