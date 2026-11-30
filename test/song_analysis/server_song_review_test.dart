import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:strnadi/api/models/classification_result.dart';
import 'package:strnadi/api/services/part_analysis_api.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/song_analysis/server_song_review.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => Localization.load('assets/lang/cs.json'));
  ClassificationResult? decode(int code, dynamic data) =>
      PartAnalysisApi.decode(
        Response<dynamic>(
          requestOptions: RequestOptions(),
          statusCode: code,
          data: data,
        ),
      );

  test(
    'explicit version is present exactly once, even behind a path prefix',
    () {
      for (final base in [
        'https://example.test/base',
        'https://example.test/base/v1/',
      ]) {
        expect(
          PartAnalysisApi.endpoint(base, 72).path,
          '/base/v1/recordings/part/72/analysis',
        );
      }
    },
  );

  test(
    'only 204 has no detail, and only a valid empty array means no songs',
    () {
      expect(decode(204, ''), isNull);
      expect(decode(200, '{"segments":[]}')!.segments, isEmpty);
      for (final input in [
        null,
        {},
        {'segments': null},
      ]) {
        expect(() => decode(200, input), throwsFormatException);
      }
      expect(() => decode(403, {}), throwsStateError);
    },
  );

  testWidgets(
    'loads a part on demand, distinguishes unavailable and empty, and retries failures',
    (tester) async {
      int calls = 0;
      Future<ClassificationResult?> load(int id, CancelToken token) async {
        expect(id, 72);
        calls++;
        return switch (calls) {
          1 => decode(204, null),
          2 => throw StateError('offline'),
          _ => decode(200, {'segments': []}),
        };
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ServerSongReview(
                partId: 72,
                partNumber: 2,
                environment: 'prod',
                load: load,
              ),
            ),
          ),
        ),
      );
      expect(calls, 0);
      final title = find.text('Serverová analýza · část 2');
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(find.text(t('songAnalysis.serverUnavailable')), findsOneWidget);
      await tester.tap(title);
      await tester.pumpAndSettle();
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(find.text(t('songAnalysis.serverError')), findsOneWidget);
      await tester.tap(find.text(t('songAnalysis.retry')));
      await tester.pumpAndSettle();
      expect(find.text(t('songAnalysis.serverEmpty')), findsOneWidget);
      expect(calls, 3);
    },
  );

  testWidgets(
    'server segments preserve part-relative times and optional metadata',
    (tester) async {
      final result = decode(200, {
        'segments': [
          {
            'interval': [1, 2.5],
            'label': 'BC',
            'confidence': .93,
            'isRepresentant': true,
            'elementSequence': 'B C',
            'elements': [
              {'name': 'B', 'start': 1.31, 'end': 1.69, 'confidence': .9},
            ],
          },
          {
            'interval': [4, 5],
          },
        ],
        'scan': {'classified': 1, 'windows': 3},
        'tags': {
          'frameSeconds': .04,
          'names': ['bg', 'B'],
          'probabilities': [
            [.2, .8],
          ],
        },
      });
      expect(result!.tags!.probabilities.single, [.2, .8]);
      const key = ValueKey('serverDetail');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 360,
                  child: ServerSongReview(
                    partId: 1,
                    partNumber: 1,
                    environment: 'prod',
                    load: (_, _) async => result,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Serverová analýza · část 1'));
      await tester.pumpAndSettle();
      expect(find.text('0:01.31'), findsOneWidget);
      expect(find.text('BC · 93 %'), findsOneWidget);
      await expectLater(
        find.byKey(key),
        matchesGoldenFile('goldens/server_review.png'),
      );
      await tester.tap(find.byTooltip(t('songAnalysis.next')));
      await tester.pumpAndSettle();
      expect(find.text(t('songAnalysis.elementsUnavailable')), findsOneWidget);
      expect(find.text(t('songAnalysis.unknown')), findsOneWidget);
    },
  );
}
