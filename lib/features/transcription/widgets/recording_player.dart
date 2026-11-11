import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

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
    return duration > Duration.zero && duration - position <= const Duration(milliseconds: 250);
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

  Future<void> cycleSpeed() {
    final i = speeds.indexOf(_speed);
    return _player.setSpeed(speeds[(i + 1) % speeds.length]);
  }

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
