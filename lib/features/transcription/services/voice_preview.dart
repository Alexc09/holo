import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/database/app_database.dart' show TranscriptSegment;

/// What [VoicePreview] needs from the page's player ([RecordingPlayer]).
abstract interface class PreviewPlayer {
  ValueListenable<Duration> get position;
  bool get playing;
  double get speed;
  Future<void> seekTo(Duration target, {bool play = false});
  Future<void> pause();
}

/// A stretch of audio to play: [startMs] to [endMs].
typedef VoiceClip = ({int startMs, int endMs});

/// The Match speakers tray's ▶: plays [startMs]–[endMs] on [player], then
/// pauses it. Returns the timer that pauses (cancel it to keep playing) and
/// how long the snippet lasts at the player's speed.
({Timer timer, Duration lasts}) playSnippetOn(PreviewPlayer player, int startMs, int endMs) {
  final lasts = Duration(milliseconds: ((endMs - startMs) / player.speed).round());
  final timer = Timer(lasts, player.pause);
  // just_audio's play() completes only once playback pauses: don't wait.
  unawaited(player.seekTo(Duration(milliseconds: startMs), play: true));
  return (timer: timer, lasts: lasts);
}

/// Long-press a speaker's name to hear them (D24): plays about 5 s of their
/// voice on the page's own player, then puts the playhead back where it
/// was and keeps playing if it was playing. One preview at a time; a second
/// long-press (or a tap on the playing name) stops it early.
class VoicePreview {
  VoicePreview(this._player);
  final PreviewPlayer _player;

  /// How much of the voice plays (app.json `voicePreview`).
  static int get lengthMs => appTuning.voicePreviewLengthMs;

  /// The clip may run this far past its line's end (timings are rough).
  static int get tailMs => appTuning.voicePreviewTailMs;

  /// The speaker being previewed, or null. The chips and headers listen to
  /// this for their playing state.
  final ValueNotifier<String?> speaker = ValueNotifier(null);

  Timer? _timer;
  VoiceClip? _clip;
  ({Duration position, bool playing})? _saved;

  /// The speaker's longest line (the earliest of equals), from its start,
  /// for at most [lengthMs] and no further than [tailMs] past its end. (The
  /// rule "the longest line of at least 2 s, else the longest" comes down to
  /// the longest.) Null when the speaker has no lines.
  static VoiceClip? clipFor(Iterable<TranscriptSegment> segments, String speakerId) {
    TranscriptSegment? best;
    for (final s in segments) {
      if (s.speakerId != speakerId) continue;
      if (best == null || s.endMs - s.startMs > best.endMs - best.startMs) best = s;
    }
    if (best == null) return null;
    final cap = best.startMs + lengthMs;
    final end = best.endMs + tailMs;
    return (startMs: best.startMs, endMs: cap < end ? cap : end);
  }

  bool isPlaying(String speakerId) => speaker.value == speakerId;

  /// Plays [clip] as [speakerId]'s voice and returns how long it plays (wall
  /// time, at the player's speed). Switching from another speaker's preview
  /// keeps the place from before the first one.
  Duration play(String speakerId, VoiceClip clip) {
    _timer?.cancel();
    _saved ??= (position: _player.position.value, playing: _player.playing);
    _clip = clip;
    speaker.value = speakerId;
    final lasts = Duration(milliseconds: ((clip.endMs - clip.startMs) / _player.speed).round());
    _timer = Timer(lasts, stop);
    // just_audio's play() completes only once playback pauses: don't wait.
    unawaited(_player.seekTo(Duration(milliseconds: clip.startMs), play: true));
    return lasts;
  }

  /// Ends the preview and puts the player back as it was. If the user took
  /// over meanwhile (paused, or moved the playhead away), it is left alone.
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    final saved = _saved;
    final clip = _clip;
    _saved = null;
    _clip = null;
    if (speaker.value == null) return;
    speaker.value = null;
    if (saved == null || clip == null) return;
    final at = _player.position.value.inMilliseconds;
    final ours = _player.playing && at >= clip.startMs - 250 && at <= clip.endMs + 1000;
    if (!ours) return;
    if (saved.playing) {
      // Still playing: just jump back and carry on.
      await _player.seekTo(saved.position);
    } else {
      await _player.pause();
      await _player.seekTo(saved.position);
    }
  }

  /// Forgets the preview without touching the player (another playback
  /// took over, e.g. a ▶ in Match speakers).
  void cancel() {
    _timer?.cancel();
    _timer = null;
    _saved = null;
    _clip = null;
    speaker.value = null;
  }

  void dispose() {
    _timer?.cancel();
    speaker.dispose();
  }
}
