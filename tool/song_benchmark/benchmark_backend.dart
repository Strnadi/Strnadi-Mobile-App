import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:onnxruntime_core/onnxruntime_core.dart';
import 'package:strnadi/song_analysis/song_analyzer.dart';
import 'package:strnadi/song_analysis/song_audio.dart';
import 'package:strnadi/song_analysis/song_decoder.dart';

enum BenchmarkBackend {
  cpu('CPU'),
  xnnpack('XNNPACK'),
  gpu('WebGPU'),
  neuralEngine('CPU+ANE'),
  appleGpu('CPU+GPU');

  const BenchmarkBackend(this.label);
  final String label;

  static const android = [cpu, xnnpack, gpu];
  static const ios = [cpu, neuralEngine, appleGpu];
  bool get isCoreMl => this == neuralEngine || this == appleGpu;
  String get provider => isCoreMl ? 'CoreML' : label;

  SessionOptions options({String? trace, String? modelCache}) => SessionOptions(
    intraOpNumThreads: this == xnnpack ? 1 : 2,
    interOpNumThreads: 1,
    config: songCpuOptions.config,
    // The two exports have a symbolic batch dimension. The app always sends
    // one window, so Core ML can partition and compile fixed-size tensors.
    freeDimensionOverrides: isCoreMl ? const {'batch': 1} : const {},
    providers: [
      if (this != cpu)
        (
          name: provider,
          configuration: {
            if (this == xnnpack) 'intra_op_num_threads': '2',
            if (isCoreMl) ...{
              'ModelFormat': 'MLProgram',
              'MLComputeUnits': this == neuralEngine
                  ? 'CPUAndNeuralEngine'
                  : 'CPUAndGPU',
              if (modelCache != null) 'ModelCacheDirectory': modelCache,
              if (trace != null) 'ProfileComputePlan': '1',
            },
          },
        ),
    ],
    profileFilePrefix: trace,
  );
}

// The two 64-bit Android builds ship this plugin in the APK's native library
// directory. Register it once before starting any measured sessions.
bool _gpuRegistered = false;
void registerBenchmarkGpu() {
  if (_gpuRegistered) return;
  registerProviderLibrary(
    name: 'webgpu',
    path: 'libonnxruntime_providers_webgpu.so',
  );
  _gpuRegistered = true;
}

/// Count executed kernels assigned to the requested provider on real input.
/// Use separate untimed sessions so trace collection does not bias timings.
Future<List<int>> probeBackend(
  BenchmarkBackend backend,
  String path,
  Uint8List detector,
  Uint8List classifier,
  String directory,
) => Isolate.run(() async {
  final samples = await (await SongAudio.open(path)).read(0, windowSamples);
  final counts = <int>[];
  for (final (model, hop, outputs) in [
    (detector, 640, ['probs']),
    (classifier, 320, ['probs', 'att', 'elements']),
  ]) {
    final session = Session.fromBytes(
      model,
      options: backend.options(trace: '$directory/probe-$hop'),
    );
    try {
      final power = SongSpectrum().window(samples, 0, hop, {});
      final tensor = OrtTensor.fromData(OrtElementType.float32, power, [
        1,
        windowSamples ~/ hop,
        spectrumBins,
      ]);
      try {
        final values = session.run({'power': tensor}, wanted: outputs);
        for (final value in values.values) {
          value.release();
        }
      } finally {
        tensor.release();
      }
      final trace = session.endProfiling();
      if (trace == null) throw StateError('ONNX profile unavailable');
      final events = jsonDecode(await File(trace).readAsString()) as List;
      final providers = events
          .map((e) => e['args']?['provider'])
          .whereType<String>();
      if (providers.isEmpty) {
        throw StateError('ONNX profile contains no kernel assignments');
      }
      counts.add(
        providers
            .where(
              (p) =>
                  p.toLowerCase() ==
                  '${backend.provider.toLowerCase()}executionprovider',
            )
            .length,
      );
    } finally {
      session.release();
    }
  }
  return counts;
});

typedef BenchmarkSample = ({
  List<DetectedSong> songs,
  List<int> stages,
  int kept,
  int total,
});

Future<BenchmarkSample> measureSongs(
  String path,
  Uint8List detector,
  Uint8List classifier,
  BenchmarkBackend backend, {
  String? modelCache,
}) => Isolate.run(() async {
  final timings = SongAnalysisTimings();
  final songs = await analyzeSongs(
    path,
    detector,
    classifier,
    options: backend.options(modelCache: modelCache),
    timings: timings,
  );
  return (
    songs: songs,
    kept: timings.keptWindows,
    total: timings.scanWindows,
    stages: [
      timings.setup.elapsedMilliseconds,
      timings.spectrum.elapsedMilliseconds,
      timings.detector.elapsedMilliseconds,
      timings.classifier.elapsedMilliseconds,
    ],
  );
});

/// A decoder frame is 40 ms. Allow one frame of drift on each boundary.
bool equivalentDetections(List<DetectedSong> a, List<DetectedSong> b) {
  bool close(double x, double y) => (x - y).abs() <= 0.040001;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i], y = b[i];
    if (x.label != y.label ||
        !close(x.start, y.start) ||
        !close(x.end, y.end) ||
        x.elements.length != y.elements.length) {
      return false;
    }
    for (var j = 0; j < x.elements.length; j++) {
      final p = x.elements[j], q = y.elements[j];
      if (p.name != q.name ||
          !close(p.start, q.start) ||
          !close(p.end, q.end)) {
        return false;
      }
    }
  }
  return true;
}
