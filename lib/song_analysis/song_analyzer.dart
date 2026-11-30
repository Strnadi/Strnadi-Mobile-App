import 'dart:math' as math;
import 'dart:typed_data';

import 'package:onnxruntime_core/onnxruntime_core.dart';
import 'song_audio.dart';
import 'song_decoder.dart';

const detectorAsset = 'assets/models/strnadi_detector_8k_network.onnx';
const classifierAsset = 'assets/models/strnadi_tags_190k_network.onnx';

Map<String, Float32List> _infer(
  Session model,
  Float32List power,
  List<String> wanted,
) {
  final input = OrtTensor.fromData(OrtElementType.float32, power, [
    1,
    power.length ~/ spectrumBins,
    spectrumBins,
  ]);
  try {
    final outputs = model.run({'power': input}, wanted: wanted);
    try {
      return {
        for (final entry in outputs.entries)
          entry.key: Float32List.fromList(entry.value.view.float32s),
      };
    } finally {
      for (final value in outputs.values) {
        value.release();
      }
    }
  } finally {
    input.release();
  }
}

/// The detector and classifier use different frame centers. Within a block,
/// overlapping windows of each model share their interior FFTs.
Future<List<DetectedSong>> analyzeSongs(
  String path,
  Uint8List detectorBytes,
  Uint8List classifierBytes, {
  bool Function()? cancelled,
}) async {
  final source = await SongAudio.open(path);
  final duration = source.length / modelRate;
  final count = 1 + math.max(0, source.length - windowSamples) ~/ scanStep;
  final spectrum = SongSpectrum();
  final decoder = SongDecoder(count, duration);
  final keep = Uint8List(count);
  const options = SessionOptions(
    intraOpNumThreads: 2,
    interOpNumThreads: 1,
    config: {'session.intra_op.allow_spinning': '0'},
  );
  final detector = Session.fromBytes(detectorBytes, options: options);
  try {
    final classifier = Session.fromBytes(classifierBytes, options: options);
    try {
      for (final gating in [true, false]) {
        const blockSize = 12;
        for (int block = 0; block < count; block += blockSize) {
          if (cancelled?.call() == true) return [];
          final end = math.min(count, block + blockSize);
          if (!gating && !keep.sublist(block, end).contains(1)) continue;
          final samples = await source.read(
            block * scanStep,
            windowSamples + (end - block - 1) * scanStep,
          );
          final cache = <int, Float32List>{};
          for (int w = block; w < end; w++) {
            if (!gating && keep[w] == 0) continue;
            final power = spectrum.window(
              samples,
              (w - block) * scanStep,
              gating ? 640 : 320,
              cache,
            );
            if (gating) {
              final p = _infer(detector, power, ['probs'])['probs']!;
              if (1 - p[4] >= .5) {
                keep.fillRange(math.max(0, w - 1), math.min(count, w + 2), 1);
              }
            } else {
              final out = _infer(classifier, power, [
                'probs',
                'att',
                'elements',
              ]);
              decoder.vote(w, out['probs']!, out['att']!);
              decoder.addTags(w * .4, out['elements']!);
            }
          }
        }
      }
      final votes = decoder.detections();
      if (votes.isEmpty || cancelled?.call() == true) return [];
      final lastStart = source.length - windowSamples;
      if (keep.last == 1 &&
          lastStart - (count - 1) * scanStep > modelRate * .04) {
        final samples = await source.read(lastStart, windowSamples);
        final power = spectrum.window(samples, 0, 320, {});
        decoder.addTags(
          lastStart / modelRate,
          _infer(classifier, power, ['elements'])['elements']!,
        );
      }
      final groups = decoder.elementGroups();
      final songs = <DetectedSong>[];
      for (final vote in votes) {
        if (cancelled?.call() == true) return [];
        final elements = takeSongElements(groups, vote.ending);
        final measured =
            elements.isNotEmpty &&
            elements.last.end - elements.first.start >= .8;
        final start = measured
            ? elements.first.start
            : math.max(0.0, vote.ending - 3);
        final end = measured
            ? elements.last.end
            : math.min(duration, vote.ending + .4);
        final first = (start * modelRate).round();
        final n = (end * modelRate).round() - first;
        if (n <= 0) continue;
        final pixels = spectrum.preview(await source.read(first, n));
        songs.add(
          DetectedSong(
            vote.label,
            start,
            end,
            vote.confidence,
            elements,
            pixels,
          ),
        );
      }
      return songs;
    } finally {
      classifier.release();
    }
  } finally {
    detector.release();
  }
}
