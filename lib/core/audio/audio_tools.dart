import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

/// What the app's audio code needs from FFmpeg and a length reader. The
/// command lines themselves stay with their callers (MetaClient's WAV
/// conversion, the chunk split, reference cuts, voice clips, the lead-in),
/// so a test fake runs the app's exact commands (test/support/audio_tools_fakes.dart
/// runs them with the computer's ffmpeg).
abstract class AudioTools {
  const AudioTools();

  /// The tools every caller uses: FFmpegKit and just_audio on the phone.
  /// Tests swap it (and put it back).
  static AudioTools instance = const PlatformAudioTools();

  /// Runs one FFmpeg command line, quoted paths and all, as
  /// `FFmpegKit.execute` parses it. True when FFmpeg succeeded.
  Future<bool> ffmpeg(String command);

  /// Runs FFmpeg with these arguments (`FFmpegKit.executeWithArguments`).
  /// True when FFmpeg succeeded.
  Future<bool> ffmpegArgs(List<String> args);

  /// Length as a player reads it (just_audio; FFprobeKit crashed in the
  /// import flow, see NOTES.md). Null when unreadable, or when [timeout]
  /// passes first.
  Future<int?> durationMs(String path, {Duration? timeout});

  /// Length in seconds from the container (FFprobe's format duration);
  /// null when unreadable.
  Future<double?> probeSeconds(String path);

  /// [input] decoded to raw 16-bit little-endian mono PCM at [sampleRate]
  /// (no header) in [output], for the phone's speech models: the recording
  /// and each voice clip go through this one command (pinned in
  /// test/r8_ffmpeg_commands_test.dart; the same arguments as
  /// VoiceAudio.decodePcm, which reads its result into memory instead).
  /// True when FFmpeg succeeded and wrote [output].
  Future<bool> decodePcmFile(String input, String output, {required int sampleRate}) async =>
      await ffmpegArgs([
        '-y', '-i', input, '-vn', '-ac', '1', '-ar', '$sampleRate', //
        '-f', 's16le', '-c:a', 'pcm_s16le', output,
      ]) &&
      await File(output).exists();
}

/// [AudioTools] through Riverpod (tests override it).
final audioToolsProvider = Provider<AudioTools>((ref) => AudioTools.instance);

/// FFmpegKit and just_audio: the phone's tools.
class PlatformAudioTools extends AudioTools {
  const PlatformAudioTools();

  @override
  Future<bool> ffmpeg(String command) async {
    final session = await FFmpegKit.execute(command);
    return ReturnCode.isSuccess(await session.getReturnCode());
  }

  @override
  Future<bool> ffmpegArgs(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments(args);
    return ReturnCode.isSuccess(await session.getReturnCode());
  }

  @override
  Future<int?> durationMs(String path, {Duration? timeout}) async {
    AudioPlayer? player;
    try {
      player = AudioPlayer();
      final load = player.setFilePath(path);
      final d = await (timeout == null ? load : load.timeout(timeout, onTimeout: () => null));
      return d?.inMilliseconds;
    } catch (_) {
      return null;
    } finally {
      try {
        await player?.dispose();
      } catch (_) {
        // Best effort: the length is already read, and a player that won't close can't change it.
      }
    }
  }

  @override
  Future<double?> probeSeconds(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final duration = session.getMediaInformation()?.getDuration();
    return duration == null ? null : double.tryParse(duration);
  }
}
