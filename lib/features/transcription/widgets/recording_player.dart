import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/utils/duration_formatter.dart';
import '../services/voice_preview.dart' show PreviewPlayer;

/// Playback state for the recording page, shared by the player card, the
/// mini-player, transcript rows (tap to seek) and chat citations (seek without
/// playing). One [AudioPlayer] per page, owned here.
class RecordingPlayer extends ChangeNotifier implements PreviewPlayer {
  RecordingPlayer({required this.filePath, Duration? initialDuration})
      : _duration = initialDuration ?? Duration.zero {
    _subs.add(_player.playerStateStream.listen((s) {
      final playing = s.playing && s.processingState != ProcessingState.completed;
      if (playing != _playing) {
        _playing = playing;
        notifyListeners();
      }
    }));
    _subs.add(_player.positionStream.listen((p) => position.value = p));
    _subs.add(_player.durationStream.listen((d) {
      // A zero length says nothing (file not decoded): keep the stored one,
      // so the end time matches Home and the meta line (Q1 #15).
      if (d != null && d > Duration.zero && d != _duration) {
        _duration = d;
        notifyListeners();
      }
    }));
    _subs.add(_player.speedStream.listen((s) {
      if (s != _speed) {
        _speed = s;
        notifyListeners();
      }
    }));
    _preload();
  }

  /// Skip 10 s, "10" icons (D3).
  static const int skipSeconds = 10;
  static const List<double> speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  final String filePath;
  final AudioPlayer _player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _subs = [];

  /// Updated many times a second; listen to this (not the notifier) for the
  /// scrubber and the time label so the rest of the page doesn't rebuild.
  @override
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  Duration _duration;
  bool _playing = false;
  double _speed = 1.0;
  bool _loaded = false;
  Future<void>? _loading;

  Duration get duration => _duration;
  @override
  bool get playing => _playing;
  @override
  double get speed => _speed;

  Future<void> _preload() async {
    try {
      await ensureLoaded();
    } catch (_) {
      // A missing file shows as 0:00 / duration; play will surface the error.
    }
  }

  Future<void> ensureLoaded() {
    if (_loaded && _player.processingState != ProcessingState.idle) return Future.value();
    return _loading ??= () async {
      try {
        await _player.setFilePath(filePath);
        _loaded = true;
      } finally {
        _loading = null;
      }
    }();
  }

  Future<void> toggle() async {
    await ensureLoaded();
    if (_playing) {
      await _player.pause();
      return;
    }
    if (startsOver(state: _player.processingState, position: position.value, duration: _duration)) {
      await _player.seek(Duration.zero);
    }
    await _player.play();
  }

  /// Play starts over after completion, and also when paused at the end
  /// (Forward 10 clamped there), which never reaches `completed`. The slack
  /// covers a decoder landing a few ms short of the end.
  static bool startsOver({required ProcessingState state, required Duration position, required Duration duration}) {
    if (state == ProcessingState.completed) return true;
    return duration > Duration.zero && duration - position <= DurationFormat.endSlack;
  }

  @override
  Future<void> pause() => _player.pause();

  Future<void> skip(int seconds) => seekTo(position.value + Duration(seconds: seconds));

  /// Moves the playhead. Nothing starts playing unless [play] is true, so a
  /// citation or search hit "parks" the player at the moment.
  @override
  Future<void> seekTo(Duration target, {bool play = false}) async {
    await ensureLoaded();
    var t = target;
    if (t < Duration.zero) t = Duration.zero;
    if (_duration > Duration.zero && t > _duration) t = _duration;
    position.value = t;
    await _player.seek(t);
    if (play && !_playing) await _player.play();
  }

  /// Takes over from the page's previous player (the file was renamed):
  /// parked at [at], playing again if [play], at [speed].
  Future<void> resumeAt(Duration at, {required bool play, double speed = 1.0}) async {
    try {
      if (speed != 1.0) await _player.setSpeed(speed);
      if (at > Duration.zero || play) await seekTo(at, play: play);
    } catch (_) {
      // A missing file: the player shows 0:00 as on open.
    }
  }

  Future<void> cycleSpeed() => _player.setSpeed(nextInCycle(_speed));

  /// The tap on the speed chip: the next of [speeds] above [speed] (from a
  /// slider speed such as 1.35×, the next one up: 1.5×), after 2× back to 0.5×.
  static double nextInCycle(double speed) {
    final now = SpeedScale.round(speed);
    for (final s in speeds) {
      if (s > now) return s;
    }
    return speeds.first;
  }

  /// The speed slider (hold the speed chip): any [SpeedScale] speed, at once,
  /// also while it plays.
  Future<void> setSpeed(double speed) => _player.setSpeed(SpeedScale.quantize(speed));

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    position.dispose();
    super.dispose();
  }
}

/// The speeds the slider offers (hold the speed chip): [values], every
/// [step] from [min] to [max] plus the tap cycle's 0.75× and 1.25×, pulled
/// onto the tap cycle's speeds ([RecordingPlayer.speeds]) within [magnet].
abstract final class SpeedScale {
  /// The slowest that really plays slower: ExoPlayer (media3 1.4.1, under
  /// just_audio 0.9.46) clamps anything below 0.1× to 0.1×
  /// (`DefaultAudioSink.MIN_PLAYBACK_SPEED`).
  static const double min = 0.1;
  static const double max = 3.0;
  static const double step = 0.1;
  static const double magnet = 0.05;

  /// Every speed the slider stops at, slowest first: 0.1, 0.2, … 0.7, 0.75,
  /// 0.8, … 1.2, 1.25, 1.3, … 3.
  static final List<double> values = [
    for (var i = 1; i <= 30; i++) i / 10,
    0.75,
    1.25,
  ]..sort();

  /// To the hundredth: 0.7500000000000001 → 0.75.
  static double round(double v) => (v * 100).round() / 100;

  /// The nearest of [values].
  static double quantize(double v) {
    var best = values.first;
    for (final s in values) {
      if ((v - s).abs() < (v - best).abs()) best = s;
    }
    return best;
  }

  /// The next of [values] above [v] (dir 1) or below it (dir −1); the end
  /// itself at either end (a screen reader's increase / decrease).
  static double next(double v, int dir) {
    final i = values.indexOf(quantize(v));
    return values[(i + dir).clamp(0, values.length - 1)];
  }

  /// A finger's raw speed: a tap-cycle speed when within [magnet] of one,
  /// else [quantize]d.
  static double snap(double raw) {
    for (final s in RecordingPlayer.speeds) {
      if ((raw - s).abs() < magnet) return s;
    }
    return quantize(raw);
  }

  /// "1×", "1.5×", "1.3×", "0.75×", "0.1×".
  static String label(double v) {
    final s = round(v).toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return '$s×';
  }
}
