import 'dart:io';
import 'dart:isolate';

import 'package:strnadi/song_analysis/song_analyzer.dart';

/// Run from the checkout: dart run tool/benchmark_song_analysis.dart file.wav
Future<void> main(List<String> paths) async {
  if (paths.isEmpty) {
    stderr.writeln(
      'Usage: dart run tool/benchmark_song_analysis.dart <mono PCM16 WAV> ...',
    );
    exitCode = 64;
    return;
  }
  for (final path in paths) {
    final watch = Stopwatch()..start();
    final detector = await File(detectorAsset).readAsBytes();
    final classifier = await File(classifierAsset).readAsBytes();
    final songs = await Isolate.run(
      () => analyzeSongs(path, detector, classifier),
    );
    stdout.writeln(
      '${watch.elapsedMilliseconds} ms | ${songs.length} songs | ${File(path).uri.pathSegments.last}',
    );
    for (final song in songs) {
      stdout.writeln(
        '  ${song.start.toStringAsFixed(3)}–${song.end.toStringAsFixed(3)} s  ${song.label}  ${song.confidence.toStringAsFixed(3)}  ${song.elements.map((e) => e.name).join(" ")}',
      );
    }
  }
}
