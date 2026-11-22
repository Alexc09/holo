// The trimmer's playback (split out of add_clip_flow.dart in R9): plays the
// kept window of a clip's audio on just_audio, with a moving playhead.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'voice_trimmer.dart' show TrimWindow;

/// Plays the kept window of the trimmer's audio, with a moving playhead.
class WindowPlayer {
  AudioPlayer? _player;
  String? _loaded;
  StreamSubscription<Duration>? _pos;
  StreamSubscription<PlayerState>? _state;
  int _offset = 0;

  /// Goes up on every play and stop, so a stop while a file is still
  /// loading keeps that play from starting once it has loaded.
  int _gen = 0;
  final ValueNotifier<int?> position = ValueNotifier(null);
  final ValueNotifier<bool> playing = ValueNotifier(false);

  Future<void> play(String path, TrimWindow w) async {
    final pl = _player ??= AudioPlayer();
    final gen = ++_gen;
    try {
      if (_loaded != path) {
        await pl.setFilePath(path);
        _loaded = path;
      }
      await pl.setClip(start: Duration(milliseconds: w.startMs), end: Duration(milliseconds: w.endMs));
      await pl.seek(Duration.zero);
      if (gen != _gen) return; // stopped (or played again) while loading
      _offset = w.startMs;
      playing.value = true;
      position.value = w.startMs;
      await _pos?.cancel();
      _pos = pl
          .createPositionStream(minPeriod: const Duration(milliseconds: 16), maxPeriod: const Duration(milliseconds: 33))
          .listen((d) {
        if (playing.value) position.value = _offset + d.inMilliseconds;
      });
      await _state?.cancel();
      _state = pl.playerStateStream.listen((s) {
        if (s.processingState == ProcessingState.completed) unawaited(stop());
      });
      unawaited(pl.play());
    } catch (_) {
      await stop();
    }
  }

  Future<void> stop() async {
    _gen++;
    playing.value = false;
    position.value = null;
    await _pos?.cancel();
    _pos = null;
    await _state?.cancel();
    _state = null;
    try {
      await _player?.pause();
    } catch (_) {
      // Best effort: the player may already be stopped or gone.
    }
  }

  void dispose() {
    _pos?.cancel();
    _state?.cancel();
    _player?.dispose();
    _player = null;
    position.dispose();
    playing.dispose();
  }
}
