// A long transcript cut into parts for the local text model (1.1.9, R4/R6):
// an exact port of the fine-tune's cutter (holo-tagtune data/long/
// split_parts.py) and of its part times (data/full_run/part_notes.py
// parts_with_times). Python indexes code points, so this file works on
// runes, not UTF-16 units. The estimate is [localTokenEstimate], with the
// per-script factors (R14), so no part passes the model's window.
import 'dart:math' as math;

import '../config/app_tuning.dart';
import 'local_llm_channel.dart' show localTokenEstimate;

/// One part of a long transcript: its text and its place in the recording
/// as the fine-tune learned it (a share of the length by token estimate,
/// not the real speech times).
typedef LocalTextPart = ({String text, int startMs, int endMs});

const _sentenceEnds = {0x2E, 0x3F, 0x21, 0x3002, 0xFF1F, 0xFF01}; // . ? ! 。 ？ ！
const _newline = 0x0A, _space = 0x20;

bool _cjk(int r) =>
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0xAC00 && r <= 0xD7AF) ||
    (r >= 0xF900 && r <= 0xFAFF) ||
    (r >= 0xFF00 && r <= 0xFFEF) ||
    (r >= 0x3000 && r <= 0x303F) ||
    (r >= 0x20000 && r <= 0x2FFFF);

/// Python's `str.isspace` (what `str.strip` removes).
bool _pySpace(int r) =>
    (r >= 0x09 && r <= 0x0D) ||
    (r >= 0x1C && r <= 0x20) ||
    r == 0x85 ||
    r == 0xA0 ||
    r == 0x1680 ||
    (r >= 0x2000 && r <= 0x200A) ||
    r == 0x2028 ||
    r == 0x2029 ||
    r == 0x202F ||
    r == 0x205F ||
    r == 0x3000;

/// True when [text] is too long for one local request: its estimate is over
/// [maxTokens] (default `phoneAi.llm.inputTokens`).
bool needsLocalParts(String text, {int? maxTokens, Map<String, double>? factors}) =>
    localTokenEstimate(text, factors: factors) > (maxTokens ?? appTuning.phoneAi.llm.inputTokens);

/// split_parts: [text] cut into parts of at most [maxTokens] each (default
/// `phoneAi.llm.inputTokens`); a text that fits is one part, unchanged.
/// While the rest is over the budget: k = ceil(est / budget) parts to go,
/// target = min(budget, ceil(est / k)); the longest prefix within the
/// target, cut in its last half at the last line break, else after the last
/// sentence end (. ? ! 。 ？ ！ followed by a space, a line break, the end
/// or a CJK character), else after the last space, else hard. Each part is
/// stripped.
List<String> splitLocalParts(String text, {int? maxTokens, Map<String, double>? factors}) =>
    _splitText(text, maxTokens ?? appTuning.phoneAi.llm.inputTokens, factors).map((p) => p.text).toList();

/// [splitLocalParts] with each part's times in a recording of [durationMs]
/// (parts_with_times): start = round(duration × est(text before the part) /
/// est(whole text)), the end likewise; rounded half to even like Python.
List<LocalTextPart> localPartsWithTimes(String text, int durationMs, {int? maxTokens, Map<String, double>? factors}) {
  final budget = maxTokens ?? appTuning.phoneAi.llm.inputTokens;
  final runes = text.runes.toList();
  final sums = _EstimateSums(runes, factors);
  final parts = _split(runes, text, budget, sums);
  int est(int end) => sums.of(0, end);
  final total = est(runes.length);
  int at(int end) => total == 0 ? 0 : _roundHalfEven(durationMs * est(end) / total);
  return [for (final p in parts) (text: p.text, startMs: at(p.start), endMs: at(p.end))];
}

/// m:ss, or h:mm:ss from one hour (the merge request's part times).
String localPartClock(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600, m = (s ~/ 60) % 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// Python's round() for a non-negative x: halves go to the even neighbour.
int _roundHalfEven(double x) {
  final f = x.floorToDouble();
  final d = x - f;
  final n = f.toInt();
  if (d > 0.5) return n + 1;
  if (d < 0.5) return n;
  return n.isEven ? n : n + 1;
}

typedef _Part = ({String text, int start, int end});

/// [localTokenEstimate] of any runes[a:b] at once, from running sums: the
/// estimate counts a CJK character as one whole token and adds up the other
/// characters' units before rounding, so with a CJK character worth a whole
/// token's units it is ceil(units of runes[a:b] / units per token). Each
/// distinct character's units are read from localTokenEstimate itself (that
/// character [_unitsPerToken] times: exactly its units), so the two never
/// disagree; the cutter then needs no substring copies (Re-tag all's
/// confirm counts every recording's parts).
class _EstimateSums {
  _EstimateSums(List<int> runes, Map<String, double>? factors) : _sums = List<int>.filled(runes.length + 1, 0) {
    int unitsOf(int r) => localTokenEstimate(String.fromCharCodes(List<int>.filled(_unitsPerToken, r)), factors: factors);
    // Latin-1 from a table, the rest from a map: both filled on first use.
    final low = List<int>.filled(256, -1);
    final other = <int, int>{};
    var sum = 0;
    for (var i = 0; i < runes.length; i++) {
      final r = runes[i];
      if (r < 256) {
        var u = low[r];
        if (u < 0) u = low[r] = unitsOf(r);
        sum += u;
      } else {
        sum += other[r] ??= unitsOf(r);
      }
      _sums[i + 1] = sum;
    }
  }

  /// localTokenEstimate's units in one token (local_llm_channel.dart); the
  /// speed test checks the sums against localTokenEstimate.
  static const _unitsPerToken = 400;

  final List<int> _sums;

  /// The estimate of runes[a:b].
  int of(int a, int b) => (_sums[b] - _sums[a] + _unitsPerToken - 1) ~/ _unitsPerToken;
}

List<_Part> _splitText(String text, int budget, Map<String, double>? factors) {
  final runes = text.runes.toList();
  return _split(runes, text, budget, _EstimateSums(runes, factors));
}

List<_Part> _split(List<int> runes, String text, int budget, _EstimateSums sums) {
  final est = sums.of;
  if (est(0, runes.length) <= budget) return [(text: text, start: 0, end: runes.length)];
  final parts = <_Part>[];
  var start = 0;
  while (true) {
    final rest = est(start, runes.length);
    if (rest <= budget) {
      parts.add(_stripped(runes, start, runes.length));
      break;
    }
    final k = (rest / budget).ceil();
    final target = math.min(budget, (rest / k).ceil());
    final end = _prefixEnd(runes, start, target, sums);
    // A first character over the target can't happen at these sizes; never
    // loop on an empty part.
    final cut = math.max(_cut(runes, start, end), start + 1);
    parts.add(_stripped(runes, start, cut));
    start = cut;
    while (start < runes.length && (runes[start] == _space || runes[start] == _newline)) {
      start++;
    }
  }
  return parts;
}

/// The largest end so that the estimate of runes[start:end] is within
/// [target] (counted as the estimate counts: whole CJK characters plus the
/// rest rounded up).
int _prefixEnd(List<int> runes, int start, int target, _EstimateSums sums) {
  var lo = start, hi = runes.length;
  // Binary search: the estimate only grows as the prefix grows.
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (sums.of(start, mid) <= target) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

/// Where runes[start:end] ends as a part (split_parts `_cut`).
int _cut(List<int> runes, int start, int end) {
  if (end >= runes.length) return runes.length;
  final floor = start + (end - start) ~/ 2;
  for (var k = end - 1; k >= floor; k--) {
    if (runes[k] == _newline) return k + 1;
  }
  for (var j = end - 1; j >= floor; j--) {
    if (_sentenceEnds.contains(runes[j]) &&
        (j + 1 == runes.length || runes[j + 1] == _space || runes[j + 1] == _newline || _cjk(runes[j]))) {
      return j + 1;
    }
  }
  for (var k = end - 1; k >= floor; k--) {
    if (runes[k] == _space) return k + 1;
  }
  return end;
}

/// runes[a:b] stripped like Python's str.strip, with where it now starts
/// and ends.
_Part _stripped(List<int> runes, int a, int b) {
  while (a < b && _pySpace(runes[a])) {
    a++;
  }
  while (b > a && _pySpace(runes[b - 1])) {
    b--;
  }
  return (text: String.fromCharCodes(runes, a, b), start: a, end: b);
}
