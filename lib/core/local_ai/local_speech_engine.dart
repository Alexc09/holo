// Runs voice detection → speech to text → speaker detection with
// sherpa-onnx on one background isolate (from holo v2; the holo bench's
// stage code, lib/bench/bench_engine.dart on v2-local-ai). Only this file
// touches sherpa-onnx, so tests swap in a fake [LocalSpeechEngine].
//
// The isolate doesn't read assets/config (its globals start fresh), so every
// number it needs travels in [LocalSpeechJob].
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import '../config/phone_ai_tuning.dart';
import 'embedding_math.dart';
import 'local_pipeline.dart';

/// The sample rate every phone model takes (16 kHz mono).
const localSampleRate = 16000;

/// What the engine is working on, for the progress bar.
enum LocalStage { decode, vad, asr, speakers }

/// Which sherpa-onnx recognizer [LocalSpeechJob.asrDir] holds.
enum LocalAsrKind { zipformerTransducer, senseVoice }

/// One run's inputs. Plain values only: it is sent to the isolate.
class LocalSpeechJob {
  const LocalSpeechJob({
    required this.pcmPath,
    required this.vadModel,
    required this.asrKind,
    required this.asrDir,
    required this.threads,
    required this.stopFlagPath,
    required this.vadThreshold,
    required this.minSilence,
    required this.minSpeech,
    required this.maxSpeech,
    required this.clusterThreshold,
    required this.speakerShift,
    required this.minDurationOn,
    required this.minDurationOff,
    required this.embeddingWindows,
    this.segmentationModel,
    this.embeddingModel,
    this.numSpeakers = autoSpeakerCount,
    this.voiceClips = const {},
  });

  /// [numSpeakers] for "let the clustering decide".
  static const autoSpeakerCount = -1;

  /// 16 kHz mono signed 16-bit little-endian, no header.
  final String pcmPath;
  final String vadModel;
  final LocalAsrKind asrKind;
  final String asrDir;

  /// For speech to text and speaker detection; voice detection uses 1.
  final int threads;

  /// The isolate stops at its next check once this file exists: between
  /// pieces and before each step, but not inside the diarizer's one native
  /// call, which can't be interrupted.
  final String stopFlagPath;

  /// Both set = speaker detection on.
  final String? segmentationModel;
  final String? embeddingModel;
  final double vadThreshold;
  final double minSilence;
  final double minSpeech;

  /// Longest speech piece in seconds (the ASR models use full attention).
  final double maxSpeech;
  final int numSpeakers;
  final double clusterThreshold;
  final double speakerShift;

  /// pyannote: shortest turn and shortest gap kept (seconds).
  final double minDurationOn;
  final double minDurationOff;

  /// Which turns make a speaker's voiceprint.
  final PhoneEmbeddingWindows embeddingWindows;

  /// The voice clips of the people picked in "Any known speakers?": profile
  /// id → their clips as PCM files like [pcmPath]. Each whole clip is
  /// embedded with [embeddingModel] after speaker detection
  /// ([LocalSpeechOutput.clipVectors]). Empty (nobody picked) costs nothing.
  final Map<String, List<String>> voiceClips;

  bool get speakers => segmentationModel != null && embeddingModel != null;

  Map<String, Object?> toMap() => {
        'pcm': pcmPath,
        'vad': vadModel,
        'kind': asrKind.name,
        'dir': asrDir,
        'threads': threads,
        'stop': stopFlagPath,
        'seg': segmentationModel,
        'emb': embeddingModel,
        'vadThreshold': vadThreshold,
        'minSilence': minSilence,
        'minSpeech': minSpeech,
        'maxSpeech': maxSpeech,
        'numSpeakers': numSpeakers,
        'clusterThreshold': clusterThreshold,
        'speakerShift': speakerShift,
        'minDurationOn': minDurationOn,
        'minDurationOff': minDurationOff,
        'windowTurns': embeddingWindows.maxTurns,
        'windowMin': embeddingWindows.minSeconds,
        'windowMax': embeddingWindows.maxSeconds,
        'clips': voiceClips,
      };
}

class LocalSpeechOutput {
  const LocalSpeechOutput({
    required this.asr,
    this.diar,
    this.centroids = const {},
    this.speakerError,
    this.stopped = false,
    this.clipVectors = const {},
    this.clipError,
  });
  final List<AsrSeg> asr;

  /// Null when speaker detection was off or failed ([speakerError]).
  final List<DiarSeg>? diar;

  /// Raw diarizer speaker id → the centroid of its embedding windows; only
  /// when the speaker count is Auto.
  final Map<int, List<double>> centroids;

  /// Profile id → one embedding per voice clip ([LocalSpeechJob.voiceClips])
  /// that was long enough to embed; empty when speaker detection didn't run.
  final Map<String, List<List<double>>> clipVectors;

  /// The voice clips couldn't be embedded (the speakers are kept).
  final String? clipError;
  final String? speakerError;

  /// The stop flag was seen: nothing else is meaningful.
  final bool stopped;
}

abstract class LocalSpeechEngine {
  /// [onProgress] gets the stage and its 0..1 progress.
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage stage, double fraction) onProgress);
}

/// The real engine: one isolate per run, models loaded and freed per stage.
class SherpaSpeechEngine implements LocalSpeechEngine {
  const SherpaSpeechEngine();

  @override
  Future<LocalSpeechOutput> run(LocalSpeechJob job, void Function(LocalStage, double) onProgress) async {
    final r = await _runIsolate(job.toMap(), onProgress);
    if (r['stopped'] == true) return const LocalSpeechOutput(asr: [], stopped: true);
    final diar = r['diar'] as List?;
    return LocalSpeechOutput(
      asr: [for (final s in r['asr'] as List) AsrSeg.fromJson((s as Map).cast<String, Object?>())],
      diar: diar == null ? null : [for (final s in diar) DiarSeg.fromJson((s as Map).cast<String, Object?>())],
      centroids: {
        for (final e in ((r['centroids'] as Map?) ?? const {}).entries)
          int.parse(e.key as String): [for (final x in e.value as List) (x as num).toDouble()],
      },
      speakerError: r['speakerError'] as String?,
      clipVectors: {
        for (final e in ((r['clipVectors'] as Map?) ?? const {}).entries)
          e.key as String: [
            for (final v in e.value as List) [for (final x in v as List) (x as num).toDouble()],
          ],
      },
      clipError: r['clipError'] as String?,
    );
  }
}

/// Spawns [_entry]; forwards progress, completes with the result. A
/// top-level function so the isolate captures only its arguments.
Future<Map<String, Object?>> _runIsolate(
    Map<String, Object?> args, void Function(LocalStage, double) onProgress) async {
  final port = ReceivePort();
  final errors = ReceivePort();
  final exit = ReceivePort();
  final done = Completer<Map<String, Object?>>();
  port.listen((m) {
    final msg = m as Map;
    if (msg.containsKey('p')) {
      onProgress(LocalStage.values[msg['s'] as int], (msg['p'] as num).toDouble());
    } else if (msg.containsKey('r')) {
      if (!done.isCompleted) done.complete((msg['r'] as Map).cast<String, Object?>());
    } else if (msg.containsKey('e')) {
      if (!done.isCompleted) done.completeError(LocalEngineException(msg['e'] as String));
    }
  });
  errors.listen((e) {
    if (!done.isCompleted) done.completeError(LocalEngineException('$e'));
  });
  exit.listen((_) {
    if (!done.isCompleted) done.completeError(const LocalEngineException('stopped without a result'));
  });
  await Isolate.spawn(_entry, [port.sendPort, args], onError: errors.sendPort, onExit: exit.sendPort);
  try {
    return await done.future;
  } finally {
    port.close();
    errors.close();
    exit.close();
  }
}

/// The engine failed (a model didn't load, the isolate died).
class LocalEngineException implements Exception {
  const LocalEngineException(this.message);
  final String message;

  @override
  String toString() => 'LocalEngineException: $message';
}

class _Stopped implements Exception {
  const _Stopped();
}

void _entry(List<Object?> msg) {
  final port = msg[0] as SendPort;
  final a = (msg[1] as Map).cast<String, Object?>();
  final stopFile = File(a['stop'] as String);
  void check() {
    if (stopFile.existsSync()) throw const _Stopped();
  }

  void progress(LocalStage s, double p) => port.send({'s': s.index, 'p': p});
  try {
    // Needed in every isolate.
    so.initBindings();
    final pcm = a['pcm'] as String;
    final threads = a['threads'] as int;

    final segments = _vad(a, pcm, (p) => progress(LocalStage.vad, p), check);
    final asr = _asr(a, pcm, segments, threads, (p) => progress(LocalStage.asr, p), check);

    List<DiarSeg>? diar;
    Map<String, List<double>> centroids = const {};
    Map<String, List<List<double>>> clipVectors = const {};
    String? speakerError;
    if (a['seg'] != null && a['emb'] != null) {
      try {
        final r = _speakers(a, pcm, threads, (p) => progress(LocalStage.speakers, p), check);
        diar = r.$1;
        centroids = r.$2;
      } on _Stopped {
        rethrow;
      } catch (e) {
        // The transcript is kept; it just has one speaker.
        speakerError = '$e';
      }
    }
    String? clipError;
    if (diar != null) {
      try {
        clipVectors = _clipEmbeddings(a, threads, check);
      } on _Stopped {
        rethrow;
      } catch (e) {
        // The speakers are kept; nobody is named after a voice.
        clipError = '$e';
      }
    }
    port.send({
      'r': {
        'asr': [for (final s in asr) s.toJson()],
        'diar': diar == null ? null : [for (final d in diar) d.toJson()],
        'centroids': centroids,
        'clipVectors': clipVectors,
        'clipError': clipError,
        'speakerError': speakerError,
      },
    });
  } on _Stopped {
    port.send({
      'r': {'stopped': true},
    });
  } catch (e, s) {
    port.send({'e': '$e\n$s'});
  }
}

/// One 16-bit sample's range.
const _int16Scale = 32768.0;
const _bytesPerSample = 2;

/// Most samples [readPcmFloats] holds as bytes at once (10 s).
const _readBlockSamples = localSampleRate * 10;

/// [count] samples of 16-bit PCM from [startSample] on, as -1 to 1; fewer
/// when the file ends first. Read in blocks into one list, so a whole long
/// recording is never in memory as bytes and as floats together.
@visibleForTesting
Float32List readPcmFloats(RandomAccessFile raf, int startSample, int count) {
  raf.setPositionSync(startSample * _bytesPerSample);
  final f = Float32List(count);
  final bytes = Uint8List(math.min(count, _readBlockSamples) * _bytesPerSample);
  final ints = bytes.buffer.asInt16List();
  var done = 0;
  while (done < count) {
    final want = math.min(count - done, ints.length) * _bytesPerSample;
    var got = 0;
    while (got < want) {
      final n = raf.readIntoSync(bytes, got, want);
      if (n == 0) break;
      got += n;
    }
    final samples = got ~/ _bytesPerSample;
    for (var i = 0; i < samples; i++) {
      f[done + i] = ints[i] / _int16Scale;
    }
    done += samples;
    if (got < want) return Float32List.sublistView(f, 0, done);
  }
  return f;
}

/// sherpa's VAD makes ONE speech/silence decision per acceptWaveform call:
/// feed it one model window (512 samples) at a time.
const _vadWindowSamples = 512;

/// The PCM file is read 10 s at a time.
const _vadReadSamples = localSampleRate * 10;

/// The VAD's own buffer of audio (seconds).
const _vadBufferSeconds = 120.0;

/// Speech pieces as (start sample, number of samples).
List<(int, int)> _vad(Map<String, Object?> a, String pcm, void Function(double) onProgress, void Function() check) {
  final vad = so.VoiceActivityDetector(
    config: so.VadModelConfig(
      sileroVad: so.SileroVadModelConfig(
        model: a['vad'] as String,
        threshold: (a['vadThreshold'] as num).toDouble(),
        minSilenceDuration: (a['minSilence'] as num).toDouble(),
        minSpeechDuration: (a['minSpeech'] as num).toDouble(),
        maxSpeechDuration: (a['maxSpeech'] as num).toDouble(),
      ),
      sampleRate: localSampleRate,
      numThreads: 1,
      debug: false,
    ),
    bufferSizeInSeconds: _vadBufferSeconds,
  );
  final raf = File(pcm).openSync();
  final segs = <(int, int)>[];
  try {
    final total = raf.lengthSync() ~/ _bytesPerSample;
    void drain() {
      while (!vad.isEmpty()) {
        final s = vad.front();
        segs.add((s.start, s.samples.length));
        vad.pop();
      }
    }

    var pos = 0;
    while (pos < total) {
      check();
      final n = (total - pos) < _vadReadSamples ? total - pos : _vadReadSamples;
      final f = readPcmFloats(raf, pos, n);
      for (var i = 0; i < f.length; i += _vadWindowSamples) {
        final end = i + _vadWindowSamples < f.length ? i + _vadWindowSamples : f.length;
        vad.acceptWaveform(Float32List.sublistView(f, i, end));
        drain();
      }
      pos += n;
      onProgress(pos / total);
    }
    vad.flush();
    drain();
  } finally {
    raf.closeSync();
    vad.free();
  }
  return segs;
}

/// The recognizer for the job's speech pack; the file names are the pack's
/// (assets/config/phone_models.json `files[].name`).
so.OfflineRecognizerConfig _asrConfig(Map<String, Object?> a, int threads) {
  final dir = a['dir'] as String;
  return switch (LocalAsrKind.values.byName(a['kind'] as String)) {
    LocalAsrKind.zipformerTransducer => so.OfflineRecognizerConfig(
        model: so.OfflineModelConfig(
          transducer: so.OfflineTransducerModelConfig(
            encoder: '$dir/encoder.int8.onnx',
            decoder: '$dir/decoder.onnx',
            joiner: '$dir/joiner.int8.onnx',
          ),
          tokens: '$dir/tokens.txt',
          numThreads: threads,
          debug: false,
        ),
      ),
    LocalAsrKind.senseVoice => so.OfflineRecognizerConfig(
        model: so.OfflineModelConfig(
          senseVoice: so.OfflineSenseVoiceModelConfig(
            model: '$dir/model.int8.onnx',
            // '' = detect the language per piece (zh / en / yue / ja / ko).
            language: '',
            useInverseTextNormalization: true,
          ),
          tokens: '$dir/tokens.txt',
          numThreads: threads,
          debug: false,
        ),
      ),
  };
}

List<AsrSeg> _asr(Map<String, Object?> a, String pcm, List<(int, int)> segs, int threads,
    void Function(double) onProgress, void Function() check) {
  // Before the model loads.
  check();
  final rec = so.OfflineRecognizer(_asrConfig(a, threads));
  final raf = File(pcm).openSync();
  final out = <AsrSeg>[];
  try {
    for (var i = 0; i < segs.length; i++) {
      check();
      final (start, n) = segs[i];
      final stream = rec.createStream();
      try {
        stream.acceptWaveform(samples: readPcmFloats(raf, start, n), sampleRate: localSampleRate);
        rec.decode(stream);
        final r = rec.getResult(stream);
        out.add(AsrSeg(
          start: start / localSampleRate,
          end: (start + n) / localSampleRate,
          text: r.text,
          tokens: r.tokens,
          timestamps: r.timestamps,
        ));
      } finally {
        stream.free();
      }
      onProgress((i + 1) / segs.length);
    }
  } finally {
    raf.closeSync();
    rec.free();
  }
  return out;
}

/// Share of the speakers stage the diarizer takes; the voiceprints the rest.
const _diarizerShare = 0.9;

/// Raw diarizer turns and each speaker's embedding centroid (for the merge).
(List<DiarSeg>, Map<String, List<double>>) _speakers(
    Map<String, Object?> a, String pcm, int threads, void Function(double) onProgress, void Function() check) {
  check();
  final emb = a['emb'] as String;
  final raf = File(pcm).openSync();
  final Float32List samples;
  try {
    samples = readPcmFloats(raf, 0, raf.lengthSync() ~/ _bytesPerSample);
  } finally {
    raf.closeSync();
  }
  // The last check before the call that can't be interrupted.
  check();
  final sd = so.OfflineSpeakerDiarization(so.OfflineSpeakerDiarizationConfig(
    segmentation: so.OfflineSpeakerSegmentationModelConfig(
      pyannote: so.OfflineSpeakerSegmentationPyannoteModelConfig(
        model: a['seg'] as String,
        windowShiftRatio: (a['speakerShift'] as num).toDouble(),
      ),
      numThreads: threads,
      debug: false,
    ),
    embedding: so.SpeakerEmbeddingExtractorConfig(model: emb, numThreads: threads, debug: false),
    clustering: so.FastClusteringConfig(
      numClusters: a['numSpeakers'] as int,
      threshold: (a['clusterThreshold'] as num).toDouble(),
    ),
    minDurationOn: (a['minDurationOn'] as num).toDouble(),
    minDurationOff: (a['minDurationOff'] as num).toDouble(),
  ));
  final List<DiarSeg> raw;
  try {
    final segs = sd.processWithCallback(
      samples: samples,
      callback: (done, total) {
        if (total > 0) onProgress(_diarizerShare * done / total);
        return 0;
      },
    );
    raw = [for (final s in segs) DiarSeg(s.start, s.end, s.speaker)];
  } finally {
    sd.free();
  }
  check();

  final windows = (
    maxTurns: a['windowTurns'] as int,
    minSeconds: (a['windowMin'] as num).toDouble(),
    maxSeconds: (a['windowMax'] as num).toDouble(),
  );
  // Speaker centroids for the over-count merge (only when the count is Auto).
  final centroids = <String, List<double>>{};
  if ((a['numSpeakers'] as int) <= 0 && raw.isNotEmpty) {
    final ex = so.SpeakerEmbeddingExtractor(
        config: so.SpeakerEmbeddingExtractorConfig(model: emb, numThreads: threads, debug: false));
    try {
      final speakers = raw.map((d) => d.speaker).toSet().toList()..sort();
      for (var k = 0; k < speakers.length; k++) {
        final vecs = <List<double>>[];
        for (final (s, e) in embeddingWindows(raw, speakers[k], windows)) {
          check();
          final a0 = (s * localSampleRate).round().clamp(0, samples.length);
          final a1 = (e * localSampleRate).round().clamp(a0, samples.length);
          final stream = ex.createStream();
          try {
            stream.acceptWaveform(samples: Float32List.sublistView(samples, a0, a1), sampleRate: localSampleRate);
            stream.inputFinished();
            if (ex.isReady(stream)) vecs.add(List<double>.from(ex.compute(stream)));
          } finally {
            stream.free();
          }
        }
        if (vecs.isNotEmpty) centroids['${speakers[k]}'] = centroidOf(vecs);
        onProgress(_diarizerShare + (1 - _diarizerShare) * (k + 1) / speakers.length);
      }
    } finally {
      ex.free();
    }
  }
  return (raw, centroids);
}

/// One embedding per picked person's voice clip (`clips`: profile id → PCM
/// paths), each whole clip at once, with the same CAM++ model as the
/// speakers (the calibration embedded whole clips too). A clip too short to
/// embed is left out. Nobody picked: the model isn't even loaded.
Map<String, List<List<double>>> _clipEmbeddings(Map<String, Object?> a, int threads, void Function() check) {
  final clips = ((a['clips'] as Map?) ?? const {}).cast<String, List>();
  if (clips.isEmpty) return const {};
  check();
  final ex = so.SpeakerEmbeddingExtractor(
      config: so.SpeakerEmbeddingExtractorConfig(model: a['emb'] as String, numThreads: threads, debug: false));
  final out = <String, List<List<double>>>{};
  try {
    for (final MapEntry(key: profileId, value: paths) in clips.entries) {
      for (final path in paths.cast<String>()) {
        check();
        final raf = File(path).openSync();
        final Float32List samples;
        try {
          samples = readPcmFloats(raf, 0, raf.lengthSync() ~/ _bytesPerSample);
        } finally {
          raf.closeSync();
        }
        final stream = ex.createStream();
        try {
          stream.acceptWaveform(samples: samples, sampleRate: localSampleRate);
          stream.inputFinished();
          if (ex.isReady(stream)) (out[profileId] ??= []).add(List<double>.from(ex.compute(stream)));
        } finally {
          stream.free();
        }
      }
    }
  } finally {
    ex.free();
  }
  return out;
}
