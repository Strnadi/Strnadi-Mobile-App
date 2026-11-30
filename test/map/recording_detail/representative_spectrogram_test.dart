import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strnadi/api/models/classification_result.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/map/recording_detail/recording_dialect_resolver.dart';
import 'package:strnadi/map/recording_detail/representative_spectrogram.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAECAIAAAAI1ii7AAAAkUlEQVR4nA3LMRWEMBBFUSRQTPHKSEAC4wAJKaaeEwmRQP+bSEACEiIhEpCwe/u7bWE7VrADO8MurGIN62E3NrAHe8MmtrAP2zZ8Dy/4gZ/4FV7xhnf8Dh/4g7/4DF/4h/9D7mSJPMiTvMga2chO3uSIfMiXnOSK/Mh/0I4KOkInulBFLdTRjQZ6Qi+aaKEv9ANTQD6hc4dNGgAAAABJRU5ErkJggg==',
);
DateTime _time(int seconds) =>
    DateTime.utc(2026).add(Duration(seconds: seconds));
SpectrogramPart _part(int id, int start) =>
    (id: id, start: _time(start), end: _time(start + 10));
Map<String, dynamic> _element(String name, double start, double end) => {
  'name': name,
  'start': start,
  'end': end,
  'confidence': .9,
};

Widget _view({
  required List<SpectrogramPart> parts,
  ({DateTime start, DateTime end})? hint,
  required LoadPartAnalysis analysis,
  required LoadPartSpectrogram png,
}) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topCenter,
      child: RepaintBoundary(
        key: const Key('preview'),
        child: SizedBox(
          width: 360,
          child: Material(
            color: Colors.white,
            child: RepresentativeSpectrogram(
              environment: 'prod',
              parts: parts,
              interval: hint,
              loadAnalysis: analysis,
              loadPng: png,
            ),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Localization.load('assets/lang/cs.json');
    final config = File('.dart_tool/package_config.json').absolute;
    final packages =
        jsonDecode(await config.readAsString())['packages'] as List;
    final flutter = packages.cast<Map>().firstWhere(
      (p) => p['name'] == 'flutter',
    );
    final font = File.fromUri(
      Directory.fromUri(config.uri.resolve(flutter['rootUri'])).uri.resolve(
        '../../bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      ),
    );
    await (FontLoader(
      'Roboto',
    )..addFont(font.readAsBytes().then(ByteData.sublistView))).load();
  });

  test(
    'selects the earliest valid representative even with unsorted filtered IDs',
    () {
      Map<String, dynamic> row(int s, int e, bool flag) => {
        'representantFlag': flag,
        'startDate': _time(s).toIso8601String(),
        'endDate': _time(e).toIso8601String(),
      };
      expect(
        RecordingDialectResolver.firstRepresentative([
          row(24, 27, true),
          row(1, 3, false),
          row(3, 2, true),
          row(14, 17, true),
        ]),
        (start: _time(14), end: _time(17)),
      );
    },
  );

  testWidgets(
    'shows the original part immediately, then aligns and highlights its syllables',
    (tester) async {
      final result = Completer<ClassificationResult?>();
      final images = <int>[], analyses = <int>[];
      await tester.pumpWidget(
        _view(
          parts: [_part(8, 0), _part(42, 10)],
          hint: (start: _time(14), end: _time(17)),
          analysis: (id, _) {
            analyses.add(id);
            return result.future;
          },
          png: (id, _) async {
            images.add(id);
            return _png;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(images, [42]);
      expect(analyses, [42]);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('4.00 s'), findsOneWidget);
      expect(find.text('7.00 s'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      result.complete(
        ClassificationResult.fromJson({
          'duration': 10,
          'segments': [
            {
              'interval': [4, 7],
              'elements': [
                _element('B', 3.8, 4.5),
                _element('H', 5, 6),
                _element('OUT', 7, 8),
              ],
            },
          ],
          'elements': [_element('OTHER', 4, 7)],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('OUT'), findsNothing);
      expect(find.text('OTHER'), findsNothing);
      final chip = find.widgetWithText(ChoiceChip, 'H');
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      final chart = tester.getRect(find.byType(Image));
      final flag = tester.getRect(
        find
            .ancestor(
              of: find.text('H').first,
              matching: find.byType(IgnorePointer),
            )
            .first,
      );
      expect(flag.left, closeTo(chart.left + chart.width / 3, .01));
      expect(flag.width, closeTo(chart.width / 3, .01));
      final raw = find.byType(RawImage);
      await tester.runAsync(() async {
        await precacheImage(MemoryImage(_png), tester.element(raw));
      });
      await tester.pumpAndSettle();
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      await expectLater(
        find.byKey(const Key('preview')),
        matchesGoldenFile('../goldens/representative_spectrogram.png'),
      );
    },
  );

  testWidgets(
    'finds the representative by index and uses part-level elements',
    (tester) async {
      final images = <int>[], analyses = <int>[];
      await tester.pumpWidget(
        _view(
          parts: [_part(3, 20), _part(2, 10), _part(1, 0)],
          analysis: (id, _) async {
            analyses.add(id);
            return switch (id) {
              1 => null,
              2 => ClassificationResult.fromJson({'segments': []}),
              _ => ClassificationResult.fromJson({
                'segments': [
                  {
                    'interval': [0, 2],
                  },
                  {
                    'interval': [3, 5],
                  },
                ],
                'representantId': 1,
                'elements': [_element('EARLY', 0, 2), _element('L', 4, 5)],
              }),
            };
          },
          png: (id, _) async {
            images.add(id);
            return _png;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(analyses, [1, 2, 3]);
      expect(images, [3]);
      expect(find.text('EARLY'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'L'), findsOneWidget);
    },
  );

  testWidgets(
    'keeps the preview on missing analysis and ignores the previous recording',
    (tester) async {
      final old = Completer<ClassificationResult?>();
      Widget view(int id) => _view(
        parts: [_part(id, 0)],
        hint: (start: _time(2), end: _time(5)),
        analysis: (id, _) async => id == 1 ? old.future : null,
        png: (_, _) async => _png,
      );
      await tester.pumpWidget(view(1));
      await tester.pumpAndSettle();
      await tester.pumpWidget(view(2));
      await tester.pumpAndSettle();
      old.complete(
        ClassificationResult.fromJson({
          'segments': [],
          'elements': [_element('OLD', 3, 4)],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('OLD'), findsNothing);
    },
  );

  testWidgets(
    'does not draw a random excerpt when analysis has no representative',
    (tester) async {
      await tester.pumpWidget(
        _view(
          parts: [_part(1, 0)],
          analysis: (_, _) async => ClassificationResult.fromJson({
            'segments': [
              {
                'interval': [1, 2],
                'isRepresentant': false,
              },
            ],
            'representantId': -1,
          }),
          png: (_, _) async => throw TestFailure('Unexpected image request'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
    },
  );
}
