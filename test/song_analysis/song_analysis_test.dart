import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:io';
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/song_analysis/song_audio.dart';
import 'package:strnadi/song_analysis/song_decoder.dart';
import 'package:strnadi/song_analysis/song_browser.dart';
import 'package:strnadi/song_analysis/song_analyzer.dart';
import 'package:wav/wav.dart';

void main() {
  setUpAll(() async {
    final root = Platform.environment['FLUTTER_ROOT']!;
    for (final font in {
      'Roboto': 'Roboto-Regular.ttf',
      'MaterialIcons': 'MaterialIcons-Regular.otf',
    }.entries) {
      final bytes = await File(
        '$root/bin/cache/artifacts/material_fonts/${font.value}',
      ).readAsBytes();
      await (FontLoader(
        font.key,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  test(
    'network power uses the model bin range and per-window peak scaling',
    () {
      final wave = Float32List.fromList(
        List.generate(
          windowSamples,
          (i) => .2 * math.sin(2 * math.pi * 100 * i / 1024),
        ),
      );
      final fft = SongSpectrum();
      for (final hop in [320, 640]) {
        final values = fft.window(wave, 0, hop, {});
        expect(values.length, windowSamples ~/ hop * 303);
        final center = (windowSamples ~/ hop ~/ 2) * 303;
        expect(values[center + 100 - 49], closeTo(16384, .02));
        expect(values[center + 98 - 49], lessThan(.0001));
      }
    },
  );

  test(
    'bundled ONNX networks handle a short silent 48 kHz recording',
    () async {
      final dir = await Directory.systemTemp.createTemp('strnadi-silence');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/silence.wav');
      await Wav([Float64List(3 * 48000)], 48000).writeFile(file.path);
      final detector = await File(detectorAsset).readAsBytes();
      final classifier = await File(classifierAsset).readAsBytes();
      expect(await analyzeSongs(file.path, detector, classifier), isEmpty);
      await file.writeAsBytes([1, 2, 3]);
      await expectLater(
        analyzeSongs(file.path, detector, classifier),
        throwsFormatException,
      );
    },
  );
  test('one short window yields one song, keeps Bh/Bl and clips tag times', () {
    final decoder = SongDecoder(1, 3.5);
    final att = Float32List(100)..[95] = 1;
    decoder.vote(0, Float32List.fromList([0, 0, .9, 0, .1, 0, 0]), att);
    final vote = decoder.detections().single;
    expect(vote.label, 'BhBl');
    expect(vote.ending, 3.5);
    final tags = Float32List(1000);
    for (int i = 0; i < 100; i++) {
      final k = i < 50
          ? 1
          : i < 70
          ? 8
          : 9;
      tags[k * 100 + i] = 1;
    }
    decoder.addTags(0, tags);
    final group = takeSongElements(decoder.elementGroups(), vote.ending);
    expect(group.map((e) => e.name), ['phrase', 'Bh', 'Bl']);
    expect(group.last.end, 3.5);
  });

  test('overlapping windows vote for the same ending only once', () {
    final decoder = SongDecoder(11, 8);
    for (int w = 0; w <= 7; w++) {
      final att = Float32List(100)..[80 - 10 * w] = 1;
      decoder.vote(w, Float32List.fromList([.9, 0, 0, 0, .1, 0, 0]), att);
    }
    final song = decoder.detections().single;
    expect(song.ending, 3.2);
    expect(song.label, 'BC');
    expect(SongDecoder(1, 4).detections(), isEmpty);
  });

  testWidgets(
    'a syllable highlights its time span and navigation changes the song',
    (tester) async {
      await Localization.load('assets/lang/cs.json');
      final samples = Float32List.fromList(
        List.generate(
          48000,
          (i) => math.sin(i * (.65 + .000003 * i)) * math.sin(i * .00025),
        ),
      );
      final spectrum = SongSpectrum().preview(samples);
      final songs = [
        DetectedSong('BC', 1, 2.5, .93, [
          const SongElement('phrase', 1, 1.6, .95),
          const SongElement('B', 1.7, 2, .8),
          const SongElement('C', 2.2, 2.5, .93),
        ], spectrum),
        DetectedSong('Unknown', 4, 5, .4, [], spectrum),
      ];
      const key = ValueKey('review');
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: "Roboto"),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 360,
                child: RepaintBoundary(
                  key: key,
                  child: Material(
                    type: MaterialType.canvas,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SongBrowser(songs: songs, translate: t),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('BC · 93 %'), findsOneWidget);
      await tester.tap(find.text('B'));
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(key),
        matchesGoldenFile('goldens/song_review.png'),
      );
      await tester.tap(find.byTooltip('Další zpěv'));
      await tester.pump();
      expect(find.text('Zpěv 2 / 2'), findsOneWidget);
      expect(find.text('Neurčený dialekt · 40 %'), findsOneWidget);
      expect(find.text('B'), findsNothing);
      await tester.tap(find.byTooltip('Předchozí zpěv'));
      await tester.pump();
      expect(find.text('Fráze'), findsOneWidget);
    },
  );
}
