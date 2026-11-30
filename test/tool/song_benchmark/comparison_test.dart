import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strnadi/song_analysis/song_decoder.dart';

import '../../../tool/song_benchmark/benchmark_backend.dart';
import '../../../tool/song_benchmark/main.dart' show BenchmarkTable;

void main() {
  test('parity checks dialect, element identity and one-frame tolerance', () {
    List<DetectedSong> songs(String label, String syllable, double end) => [
      DetectedSong(label, 0, 1, .8, [
        SongElement(syllable, .2, end, .9),
      ], Uint8List(0)),
    ];
    final cpu = songs('BC', 'B', .8);
    expect(equivalentDetections(cpu, songs('BC', 'B', .84)), isTrue);
    expect(equivalentDetections(cpu, songs('BC', 'B', .88)), isFalse);
    expect(equivalentDetections(cpu, songs('BE', 'B', .8)), isFalse);
    expect(equivalentDetections(cpu, songs('BC', 'C', .8)), isFalse);
    expect(equivalentDetections(cpu, []), isFalse);
  });

  testWidgets(
    'comparison fits on a narrow phone and leaves unavailable times empty',
    (tester) async {
      const key = ValueKey('table');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 290,
                child: RepaintBoundary(
                  key: key,
                  child: Material(
                    child: BenchmarkTable(
                      backends: BenchmarkBackend.android,
                      medianLabel: 'Medián',
                      times: {
                        BenchmarkBackend.cpu: {
                          4: [310, 200, 250],
                          20: [1800, 1750, 2100],
                          60: [6000, 6320, 6300],
                        },
                        BenchmarkBackend.xnnpack: {
                          4: [180, 175, 200],
                        },
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('0.25 s'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(5));
      await expectLater(
        find.byKey(key),
        matchesGoldenFile('goldens/comparison.png'),
      );
    },
  );
}
