import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// One audio file and its length.
class AudioPiece {
  final String path;
  final int durationMs;

  const AudioPiece({required this.path, required this.durationMs});
}

/// Thrown when ffmpeg can't read or write a voice clip.
class VoiceAudioException implements Exception {
  final String message;
  const VoiceAudioException(this.message);

  @override
  String toString() => 'VoiceAudioException: $message';
}

/// Voice clip audio. Every clip is saved as mono 24 kHz AAC `.m4a`; the
/// lead-in works on 16-bit mono PCM at the same rate.
class VoiceAudio {
  static const sampleRate = 24000;

  /// Output flags for a saved clip.
  static const _clipCodec = ['-ac', '1', '-ar', '$sampleRate', '-c:a', 'aac', '-b:a', '64k'];

  /// [ranges] of [source] joined into one clip at [outPath]. Each range is
  /// seeked on input (`-ss` before `-i`), so a clip near the end of a long
  /// recording doesn't decode everything before it.
  static Future<AudioPiece> cutRanges(String source, List<({int startMs, int endMs})> ranges,
      {required String outPath}) async {
    final kept = ranges.where((r) => r.endMs > r.startMs).toList();
    if (kept.isEmpty) throw const VoiceAudioException('Nothing to cut');
    await _ensureDir(outPath);
    final args = <String>['-y'];
    for (final r in kept) {
      args.addAll(['-ss', _sec(r.startMs), '-t', _sec(r.endMs - r.startMs), '-i', source]);
    }
    final inputs = [for (var i = 0; i < kept.length; i++) '[$i:a]'].join();
    args.addAll([
      '-filter_complex',
      '${inputs}concat=n=${kept.length}:v=0:a=1[out]',
      '-map',
      '[out]',
      '-vn',
      ..._clipCodec,
      outPath,
    ]);
    if (!await _run(args, outPath)) throw VoiceAudioException('Could not cut the clip from $source');
    final expected = kept.fold<int>(0, (sum, r) => sum + r.endMs - r.startMs);
    return AudioPiece(path: outPath, durationMs: await durationMs(outPath) ?? expected);
  }

  static Future<AudioPiece> trim(String source,
          {required int startMs, required int endMs, required String outPath}) =>
      cutRanges(source, [(startMs: startMs, endMs: endMs)], outPath: outPath);

  /// Any audio file (an import) as a clip: mono 24 kHz AAC `.m4a`. Only the
  /// format changes, not the loudness.
  static Future<AudioPiece> normalize(String source, {required String outPath}) async {
    await _ensureDir(outPath);
    if (!await _run(['-y', '-i', source, '-vn', ..._clipCodec, outPath], outPath)) {
      throw VoiceAudioException('Could not read $source');
    }
    final ms = await durationMs(outPath);
    if (ms == null) throw VoiceAudioException('Could not read $source');
    return AudioPiece(path: outPath, durationMs: ms);
  }

  /// Length via just_audio (FFprobeKit crashed in the import flow, see
  /// NOTES.md); null when unreadable.
  static Future<int?> durationMs(String path) async {
    AudioPlayer? player;
    try {
      player = AudioPlayer();
      final d = await player.setFilePath(path);
      return d?.inMilliseconds;
    } catch (_) {
      return null;
    } finally {
      await player?.dispose();
    }
  }

  /// [bars] loudness bars for a waveform (see [peaksFromPcm]). Decoded at
  /// 4 kHz: plenty for a bar chart and small even for a long import.
  static Future<List<double>> peaks(String path, {int bars = 96}) async {
    final pcm = await decodePcm(path, sampleRate: 4000);
    return peaksFromPcm(pcm.buffer.asInt16List(pcm.offsetInBytes, pcm.lengthInBytes ~/ 2), bars);
  }

  /// The loudest sample of each of [bars] equal stretches, scaled so the
  /// loudest bar is 1.0. Silence (or no audio) gives zeros.
  static List<double> peaksFromPcm(Int16List pcm, int bars) {
    if (bars <= 0) return const [];
    final out = List<double>.filled(bars, 0);
    if (pcm.isEmpty) return out;
    var loudest = 0;
    for (var b = 0; b < bars; b++) {
      final from = (pcm.length * b) ~/ bars;
      final to = math.max(from + 1, (pcm.length * (b + 1)) ~/ bars).clamp(0, pcm.length);
      var peak = 0;
      for (var i = from; i < to; i++) {
        final v = pcm[i].abs();
        if (v > peak) peak = v;
      }
      out[b] = peak.toDouble();
      if (peak > loudest) loudest = peak;
    }
    if (loudest == 0) return out;
    for (var b = 0; b < bars; b++) {
      out[b] /= loudest;
    }
    return out;
  }

  /// The 44-byte RIFF/WAVE header for [dataBytes] of 16-bit mono PCM.
  static Uint8List wavHeader(int dataBytes, {int sampleRate = 24000}) {
    const channels = 1, bits = 16;
    final h = ByteData(44);
    void ascii(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        h.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    h.setUint32(4, 36 + dataBytes, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    h.setUint32(16, 16, Endian.little); // fmt chunk size
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, channels, Endian.little);
    h.setUint32(24, sampleRate, Endian.little);
    h.setUint32(28, sampleRate * channels * bits ~/ 8, Endian.little); // byte rate
    h.setUint16(32, channels * bits ~/ 8, Endian.little); // block align
    h.setUint16(34, bits, Endian.little);
    ascii(36, 'data');
    h.setUint32(40, dataBytes, Endian.little);
    return h.buffer.asUint8List();
  }

  /// [path] decoded to 16-bit little-endian mono PCM at [sampleRate] (raw
  /// bytes, no header). Temp file in [workDir] (default: the cache folder).
  static Future<Uint8List> decodePcm(String path, {int sampleRate = 24000, String? workDir}) async {
    final dir = workDir ?? (await getTemporaryDirectory()).path;
    await Directory(dir).create(recursive: true);
    final out = p.join(dir, 'pcm_${DateTime.now().microsecondsSinceEpoch}_${_seq++}.raw');
    try {
      final ok = await _run(
          ['-y', '-i', path, '-vn', '-ac', '1', '-ar', '$sampleRate', '-f', 's16le', '-c:a', 'pcm_s16le', out], out);
      if (!ok) throw VoiceAudioException('Could not decode $path');
      return await File(out).readAsBytes();
    } finally {
      final f = File(out);
      if (await f.exists()) await f.delete();
    }
  }

  static int _seq = 0;

  static String _sec(int ms) => (ms / 1000).toStringAsFixed(3);

  static Future<void> _ensureDir(String file) => Directory(p.dirname(file)).create(recursive: true);

  static Future<bool> _run(List<String> args, String outPath) async {
    final session = await FFmpegKit.executeWithArguments(args);
    return ReturnCode.isSuccess(await session.getReturnCode()) && await File(outPath).exists();
  }
}
