// "Record now" for a voice clip (D1): the main recorder's glass orb, level
// ring, ● RECORDING chip and rolling clock at the short-screen size (92 dp
// orb).
//
// The take records to holo's cache with its own `AudioRecorder` (not the
// main recorder's service, which belongs to the library recording); the
// add-a-clip flow refuses to start it while a main recording runs.

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../core/config/app_tuning.dart';
import '../../../core/motion/motion.dart';
import '../../../core/theme/holo_theme_ext.dart';
import '../../../core/widgets/holo_icon.dart';
import '../../../core/widgets/orb_ring_painter.dart';
import '../../../core/widgets/rolling_ticker.dart';
import '../../recording/services/microphone_watch.dart';
import '../../recording/widgets/recorder_format.dart';
import '../../recording/widgets/recorder_orb.dart';

enum VoiceTakeStatus { idle, starting, recording, noPermission, failed, stopped }

/// One live take: start, a level stream for the ring, the elapsed time, and
/// stop (the file) or discard (deleted). Stops by itself at [limit], or when
/// a call takes the microphone ([onLimit] is called; the flow then treats it
/// as Stop).
class VoiceTakeRecorder extends ChangeNotifier {
  /// [microphone] is a test seam.
  VoiceTakeRecorder({this.limit = const Duration(seconds: 60), this.onLimit, MicrophoneWatch? microphone})
      : _microphone = microphone ?? MicrophoneWatch() {
    _microphone.onSoundLost = (lost) {
      _isMicrophoneBusy = lost;
      if (lost && isRecording) onLimit?.call();
    };
  }

  final MicrophoneWatch _microphone;
  bool _isMicrophoneBusy = false;

  final Duration limit;
  VoidCallback? onLimit;

  AudioRecorder? _rec;
  String? _path;
  final Stopwatch _clock = Stopwatch();
  Timer? _tick;
  StreamSubscription<Amplitude>? _ampSub;
  final StreamController<double> _amp = StreamController<double>.broadcast();
  double _smoothed = 0;
  int _shownSeconds = 0;
  bool _disposed = false;

  VoiceTakeStatus status = VoiceTakeStatus.idle;

  /// Mic level 0..1 (the main recorder's mapping: −60 dB … 0 dB, smoothed).
  Stream<double> get amplitude => _amp.stream;

  Duration get elapsed => _clock.elapsed;

  bool get isRecording => status == VoiceTakeStatus.recording;

  void _set(VoiceTakeStatus s) {
    status = s;
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (status == VoiceTakeStatus.starting || status == VoiceTakeStatus.recording) return;
    _set(VoiceTakeStatus.starting);
    final rec = AudioRecorder();
    _rec = rec;
    try {
      if (!await rec.hasPermission()) {
        await _release();
        _set(VoiceTakeStatus.noPermission);
        return;
      }
      if (_disposed) return;
      final dir = Directory(p.join((await getTemporaryDirectory()).path, 'voice_takes'));
      await dir.create(recursive: true);
      final path = p.join(dir.path, 'take_${DateTime.now().microsecondsSinceEpoch}.m4a');
      _isMicrophoneBusy = false;
      await _microphone.start();
      await rec.start(
        RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: appTuning.recordingSampleRateHz,
          numChannels: appTuning.voiceTake.channels,
          bitRate: appTuning.voiceTake.bitRate,
          audioInterruption: AudioInterruptionMode.none, // [MicrophoneWatch] tells.
        ),
        path: path,
      );
      if (_disposed || _isMicrophoneBusy) {
        await rec.stop();
        await _release();
        await _delete(path);
        if (!_disposed) _set(VoiceTakeStatus.failed);
        return;
      }
      _path = path;
      _smoothed = 0;
      _shownSeconds = 0;
      _clock
        ..reset()
        ..start();
      _ampSub = rec.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
        final linear = ((a.current + 60) / 60).clamp(0.0, 1.0);
        _smoothed = _smoothed * 0.3 + linear * 0.7;
        if (!_amp.isClosed) _amp.add(_smoothed);
      });
      _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (_clock.elapsed >= limit) {
          onLimit?.call();
          return;
        }
        final s = _clock.elapsed.inSeconds;
        if (s != _shownSeconds) {
          _shownSeconds = s;
          if (!_disposed) notifyListeners();
        }
      });
      _set(VoiceTakeStatus.recording);
    } catch (_) {
      await _release();
      _set(VoiceTakeStatus.failed);
    }
  }

  /// Ends the take; the file and its length, or null when nothing recorded.
  Future<({String path, int durationMs})?> stop() async {
    if (status != VoiceTakeStatus.recording) return null;
    _tick?.cancel();
    _clock.stop();
    final ms = _clock.elapsed.inMilliseconds;
    String? path;
    try {
      path = await _rec?.stop();
    } catch (_) {
      // The file on disk (checked below) is what counts.
    }
    await _release();
    path ??= _path;
    _path = null;
    _set(VoiceTakeStatus.stopped);
    if (path == null || !await File(path).exists()) return null;
    return (path: path, durationMs: ms);
  }

  /// Stops (if needed) and deletes the take.
  Future<void> discard() async {
    _tick?.cancel();
    _clock.stop();
    final path = _path;
    _path = null;
    try {
      if (status == VoiceTakeStatus.recording) await _rec?.stop();
    } catch (_) {
      // Best effort: the take is deleted below either way.
    }
    await _release();
    await _delete(path);
    if (status == VoiceTakeStatus.recording || status == VoiceTakeStatus.starting) _set(VoiceTakeStatus.idle);
  }

  Future<void> _release() async {
    await _microphone.stop();
    await _ampSub?.cancel();
    _ampSub = null;
    final r = _rec;
    _rec = null;
    try {
      await r?.dispose();
    } catch (_) {
      // Best effort: a recorder that won't close has nothing left to save.
    }
  }

  static Future<void> _delete(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // Best effort: a stray take only takes space.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    onLimit = null;
    unawaited(discard().whenComplete(_amp.close));
    super.dispose();
  }
}

/// The take's face: chip, orb in its level ring, clock. Problems (no
/// microphone permission, the mic wouldn't start) replace the orb with a line.
class VoiceLiveTake extends StatefulWidget {
  const VoiceLiveTake({super.key, required this.recorder});

  final VoiceTakeRecorder recorder;

  @override
  State<VoiceLiveTake> createState() => _VoiceLiveTakeState();
}

class _VoiceLiveTakeState extends State<VoiceLiveTake> with TickerProviderStateMixin {
  late final RecorderLevel _level = RecorderLevel(vsync: this);
  StreamSubscription<double>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.recorder.amplitude.listen(_level.addSample);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return ListenableBuilder(
      listenable: widget.recorder,
      builder: (context, _) {
        final r = widget.recorder;
        if (r.status == VoiceTakeStatus.noPermission || r.status == VoiceTakeStatus.failed) {
          return _Problem(
            title: r.status == VoiceTakeStatus.noPermission
                ? 'holo can’t use the microphone'
                : 'The microphone didn’t start',
            body: r.status == VoiceTakeStatus.noPermission
                ? 'Allow it in Android Settings › Apps › holo › Permissions, then try again.'
                : 'Another app may be using it. Close it and try again.',
          );
        }
        final width = MediaQuery.sizeOf(context).width;
        // `.vp-live .rec-time { font-size: clamp(40px, 11vw, 48px) }`.
        final size = (width * 0.11).clamp(40.0, 48.0);
        final timer = HoloType.tabular(h.textStyles.timer).copyWith(fontSize: size, letterSpacing: -0.02 * size, height: 1.05);
        final d = Duration(seconds: r.elapsed.inSeconds);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: HoloSpace.s2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _RecordingChip(),
              const SizedBox(height: HoloSpace.s3),
              OrbRing(
                level: _level,
                orbDiameter: OrbRing.orbSmall,
                gap: OrbRing.gapSmall,
                barLength: OrbRing.barLengthSmall,
                child: AnimatedBuilder(
                  animation: _level,
                  builder: (context, child) => Transform.scale(
                    scale: RecorderLevel.orbScale(_level.value, reduceMotion: context.reduceMotion),
                    child: child,
                  ),
                  child: const RepaintBoundary(child: RecorderOrb(paused: false)),
                ),
              ),
              const SizedBox(height: HoloSpace.s3),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: RollingTicker(
                  recorderClock(d),
                  style: timer,
                  duration: HoloMotion.s,
                  semanticsLabel: recorderSpokenClock(d),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// "● RECORDING", as the main recorder's state chip (recorder_header.dart):
/// 36 dp surface pill, an 8 dp record-red dot (still: the clock is the live
/// sign), 12/600 caps with 4 % tracking.
class _RecordingChip extends StatelessWidget {
  const _RecordingChip();

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      liveRegion: true,
      label: 'Recording',
      excludeSemantics: true,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: HoloSpace.s3),
        decoration: BoxDecoration(color: h.surface, borderRadius: BorderRadius.circular(HoloRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: h.record, shape: BoxShape.circle)),
            const SizedBox(width: HoloSpace.s2),
            Text(
              'RECORDING',
              maxLines: 1,
              style: h.textStyles.caption.copyWith(fontWeight: FontWeight.w600, letterSpacing: 12 * 0.04, color: h.text),
            ),
          ],
        ),
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  const _Problem({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final h = context.holo;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: HoloSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: h.surface, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: HoloIcon(HoloIcons.mic, size: 28, color: h.textMuted),
              ),
            ),
            const SizedBox(height: HoloSpace.s3),
            Text(title, textAlign: TextAlign.center, style: h.textStyles.rowTitle.copyWith(color: h.text)),
            const SizedBox(height: HoloSpace.s1),
            Text(body, textAlign: TextAlign.center, style: h.textStyles.secondary),
          ],
        ),
      ),
    );
  }
}
