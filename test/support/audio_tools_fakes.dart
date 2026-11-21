// Test kit: AudioTools stand-ins. HostAudioTools runs the app's own FFmpeg
// commands with this computer's ffmpeg/ffprobe; FakeAudioTools only records
// them. Set one as AudioTools.instance and put the old one back after.
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:holo/core/audio/audio_tools.dart';

/// Swaps [AudioTools.instance] for [tools] until the returned undo runs.
void Function() useAudioTools(AudioTools tools) {
  final before = AudioTools.instance;
  AudioTools.instance = tools;
  return () => AudioTools.instance = before;
}

/// The app's commands on this computer's ffmpeg and ffprobe. A string
/// command is split exactly as FFmpegKit splits it
/// (FFmpegKitConfig.parseArguments), so quoting behaves as on the phone.
class HostAudioTools extends AudioTools {
  HostAudioTools();

  static bool? _available;

  /// Null when ffmpeg and ffprobe are installed; else why a test skips.
  static String? get skipReason {
    _available ??= ['ffmpeg', 'ffprobe'].every((tool) {
      try {
        return Process.runSync(tool, ['-version']).exitCode == 0;
      } catch (_) {
        return false;
      }
    });
    return _available! ? null : 'needs ffmpeg and ffprobe on this computer (brew install ffmpeg)';
  }

  /// Every ffmpeg run, as arguments.
  final runs = <List<String>>[];

  @override
  Future<bool> ffmpeg(String command) => ffmpegArgs(FFmpegKitConfig.parseArguments(command));

  @override
  Future<bool> ffmpegArgs(List<String> args) async {
    runs.add(args);
    final r = await Process.run('ffmpeg', ['-hide_banner', '-loglevel', 'error', ...args]);
    if (r.exitCode != 0) {
      // ignore: avoid_print
      print('ffmpeg failed: ${args.join(' ')}\n${r.stderr}');
    }
    return r.exitCode == 0;
  }

  @override
  Future<int?> durationMs(String path, {Duration? timeout}) async {
    final s = await probeSeconds(path);
    return s == null ? null : (s * 1000).round();
  }

  @override
  Future<double?> probeSeconds(String path) async {
    final r = await Process.run(
        'ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=nw=1:nk=1', path]);
    return r.exitCode == 0 ? double.tryParse((r.stdout as String).trim()) : null;
  }

  /// Makes a [seconds] long mono AAC test file (a tone) at [path].
  static Future<String> tone(String path, double seconds, {int hz = 440}) async {
    await Directory(File(path).parent.path).create(recursive: true);
    final r = await Process.run('ffmpeg', [
      '-hide_banner', '-loglevel', 'error', '-y', //
      '-f', 'lavfi', '-i', 'sine=frequency=$hz:duration=$seconds',
      '-ac', '1', '-ar', '24000', '-c:a', 'aac', '-b:a', '64k', path,
    ]);
    if (r.exitCode != 0) throw StateError('ffmpeg: ${r.stderr}');
    return path;
  }
}

/// Records every command and answers without running anything: success
/// (unless [fails] says otherwise) with an empty file at the output (the
/// last argument), and [lengthMs] / [probe] for lengths.
class FakeAudioTools extends AudioTools {
  FakeAudioTools({this.lengthMs, this.probe});

  /// String commands as given, and argument lists.
  final commands = <String>[];
  final argRuns = <List<String>>[];

  /// Length calls: path and timeout.
  final lengthCalls = <(String, Duration?)>[];

  bool Function(String commandOrArgs) fails = (_) => false;
  int? Function(String path)? lengthMs;
  double? probe;

  Future<bool> _answer(String text, String output) async {
    if (fails(text)) return false;
    await File(output).parent.create(recursive: true);
    await File(output).writeAsBytes(const []);
    return true;
  }

  @override
  Future<bool> ffmpeg(String command) {
    commands.add(command);
    return _answer(command, FFmpegKitConfig.parseArguments(command).last);
  }

  @override
  Future<bool> ffmpegArgs(List<String> args) {
    argRuns.add(args);
    return _answer(args.join(' '), args.last);
  }

  @override
  Future<int?> durationMs(String path, {Duration? timeout}) async {
    lengthCalls.add((path, timeout));
    return lengthMs?.call(path);
  }

  @override
  Future<double?> probeSeconds(String path) async => probe;
}
