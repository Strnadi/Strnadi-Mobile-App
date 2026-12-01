import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strnadi/api/models/classification_result.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/map/recording_detail/recording_dialect_resolver.dart';
import 'package:strnadi/map/recording_detail/recording_dialects_section.dart';
import 'package:strnadi/map/recording_detail/filtered_spectrogram.dart';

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
  required ({DateTime start, DateTime end}) hint,
  int fpId = 930,
  required LoadPartAnalysis analysis,
  required LoadFilteredSpectrogram png,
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
            child: FilteredSpectrogram(
              environment: 'prod',
              part: parts.lastOrNull,
              filteredPartId: fpId,
              start: hint.start,
              end: hint.end,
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
    final fonts = Directory.fromUri(
      config.uri.resolve(flutter['rootUri']),
    ).uri.resolve('../../bin/cache/artifacts/material_fonts/');
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(
            File.fromUri(
              fonts.resolve(file),
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });

  testWidgets(
    'shows the filtered PNG immediately, then aligns and highlights its syllables',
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
      expect(images, [930]);
      expect(analyses, [42]);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('0 s'), findsOneWidget);
      expect(find.text('3.00 s'), findsOneWidget);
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
      expect(find.text('B'), findsOneWidget);
      expect(find.text('H'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      final syllable = find.widgetWithText(InkWell, 'H');
      final chart = tester.getRect(find.byType(Image));
      final flag = tester.getRect(syllable);
      expect(chart.contains(flag.center), isTrue);
      await tester.tap(syllable);
      await tester.pumpAndSettle();
      final selection = find.ancestor(
        of: syllable,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected == true,
        ),
      );
      expect(selection, findsOneWidget);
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
    'keeps the preview on missing analysis and ignores the previous recording',
    (tester) async {
      final old = Completer<ClassificationResult?>();
      Widget view(int id) => _view(
        parts: [_part(id, 0)],
        fpId: id + 900,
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
    'own recording exposes all sources beneath its selected dialect',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final entries = RecordingDialectResolver(recordingCreatedAt: _time(0))
          .resolve([
            {
              'id': 930,
              'representantFlag': true,
              'startDate': _time(6).toIso8601String(),
              'endDate': _time(9).toIso8601String(),
              'detectedDialects': [
                {
                  'userGuessDialect': 'CD',
                  'predictedDialect': 'BC',
                  'confirmedDialect': 'BE',
                },
              ],
            },
          ], includeSources: true);
      final calls = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: const Key('own-table'),
                child: Material(
                  child: RecordingDialectsSection(
                    environment: 'prod',
                    loading: false,
                    error: null,
                    entries: entries,
                    loadPng: (id, _) async {
                      calls.add(id);
                      return _png;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, [930]);
      expect(find.text('BE'), findsOneWidget);
      expect(find.textContaining(' · CD'), findsOneWidget);
      expect(find.textContaining(' · BC'), findsOneWidget);
      expect(find.textContaining(' · BE'), findsOneWidget);
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(_png),
          tester.element(find.byType(Image)),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const Key('own-table')),
        matchesGoldenFile('../goldens/own_dialect_spectrogram.png'),
      );
      await tester.tap(find.text('BE'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.textContaining(' · CD'), findsNothing);
    },
  );
  testWidgets(
    'opens first representative, loads other excerpts on expansion and handles errors locally',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      DateTime localTime(int seconds) =>
          DateTime(2026, 1, 1, 12).add(Duration(seconds: seconds));
      final requested = <int>[];
      Map<String, dynamic> row(
        int id,
        int start,
        String code, {
        bool rep = false,
        bool guess = false,
      }) => {
        'id': id,
        'representantFlag': rep,
        'startDate': localTime(start).toIso8601String(),
        'endDate': localTime(start + 2).toIso8601String(),
        'detectedDialects': [
          {if (guess) 'userGuessDialect': code else 'predictedDialect': code},
        ],
      };
      final entries = RecordingDialectResolver(recordingCreatedAt: localTime(0))
          .resolve([
            row(10, -5, 'CD', guess: true),
            row(11, 12, 'BE'),
            row(12, 20, 'BC', rep: true),
          ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: const Key('excerpt-table'),
                child: Material(
                  child: RecordingDialectsSection(
                    loading: false,
                    error: null,
                    environment: 'prod',
                    entries: entries,
                    loadAnalysis: (_, _) =>
                        throw TestFailure('No original part is known'),
                    loadPng: (id, _) async {
                      requested.add(id);
                      if (id == 12) return _png;
                      if (requested.where((item) => item == id).length == 1) {
                        throw StateError('offline');
                      }
                      return null;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requested, [12]);
      expect(find.byType(Image), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('BC')).dy,
        lessThan(tester.getTopLeft(find.text('BE')).dy),
      );
      // The guessed excerpt predates the recording creation timestamp.
      expect(find.textContaining('11:59:55 – 11:59:57'), findsOneWidget);
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(_png),
          tester.element(find.byType(Image)),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const Key('excerpt-table')),
        matchesGoldenFile('../goldens/dialect_spectrogram_table.png'),
      );
      await tester.tap(find.text('BE'));
      await tester.pumpAndSettle();
      expect(requested, [12, 11]);
      await tester.tap(find.text(t('songAnalysis.retrySpectrum')));
      await tester.pumpAndSettle();
      expect(find.text(t('map.spectrogram.unavailable')), findsOneWidget);
      await tester.tap(find.text('CD'));
      await tester.pumpAndSettle();
      expect(find.text(t('map.spectrogram.unavailable')), findsNWidgets(2));
      expect(requested, [12, 11, 11]);
      expect(find.byType(Image), findsOneWidget);
    },
  );
}
