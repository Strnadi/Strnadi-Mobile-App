import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:strnadi/database/Models/recording.dart';
import 'package:strnadi/dialects/ModelHandler.dart';
import 'package:strnadi/localRecordings/own_recording_dialect_parts.dart';
import 'package:strnadi/map/recording_detail/recording_dialect_resolver.dart';

void main() {
  final start = DateTime.utc(2026, 12, 1);
  final end = start.add(const Duration(seconds: 5));
  late Recording? owned;
  late bool active;
  late List<String> calls;
  late List<Dialect> legacy;
  late List<Map<String, dynamic>> cache;
  final resolver = RecordingDialectResolver(recordingCreatedAt: start);
  final excerpt = {
    'id': 930,
    'representantFlag': true,
    'startDate': start.toIso8601String(),
    'endDate': end.toIso8601String(),
    'detectedDialects': [
      {
        'predictedDialect': 'BC',
        'confirmedDialect': 'BE',
        'userGuessDialect': 'CD',
      },
    ],
  };

  setUp(() {
    owned = Recording(
      id: 5,
      BEId: 104,
      estimatedBirdsCount: 1,
      createdAt: start,
      byApp: true,
      partCount: 1,
      env: 'prod',
    );
    active = true;
    calls = [];
    legacy = [];
    cache = [];
  });

  Future<List<Map<String, dynamic>>> load(
    Future<List<Map<String, dynamic>>> Function() remote,
  ) => loadOwnRecordingDialectParts(
    localId: 5,
    environment: 'prod',
    host: 'tenant.example',
    current: () => active,
    findOwned: (id) async {
      calls.add('owner/$id');
      return owned;
    },
    fetchRemote: (id, {required host}) {
      calls.add('$host/$id');
      return remote();
    },
    readCache: (id) async {
      calls.add('cache/$id');
      return cache;
    },
    readLegacy: (id) async {
      calls.add('legacy/$id');
      return legacy;
    },
  );

  test(
    'uses the owned recording ID for metadata and the filtered ID for its image',
    () async {
      final rows = await load(() async => [excerpt]);
      final entry = resolver.resolve(rows, includeSources: true).single;
      expect(calls, ['owner/5', 'tenant.example/104']);
      expect(entry.isRepresentant, isTrue);
      expect(entry.filteredPartId, 930);
      expect(entry.hasSpectrum, isTrue);
      expect(entry.canonicalCode, 'BE');
      expect(entry.sourceLabels.values, ['CD', 'BC', 'BE']);
    },
  );

  test(
    'offline fallback retains cached representatives and unclassified excerpts',
    () async {
      cache = [
        excerpt,
        {'id': 929, 'detectedDialects': []},
      ];
      final rows = await load(() async => throw StateError('offline'));
      final entries = resolver.resolve(rows);
      expect(calls, ['owner/5', 'tenant.example/104', 'cache/5']);
      expect(entries.map((e) => e.filteredPartId), [930, 929]);
      expect(entries.map((e) => e.hasSpectrum), [true, false]);
    },
  );

  test(
    'keeps the legacy tip for a local recording without requesting an image',
    () async {
      owned!.BEId = null;
      legacy = [
        Dialect(
          id: 1,
          BEID: 183,
          startDate: start,
          endDate: end,
          userGuessDialect: 'CD',
        ),
      ];
      final rows = await load(
        () => throw TestFailure('unexpected remote request'),
      );
      final entry = resolver.resolve(rows).single;
      expect(calls, ['owner/5', 'legacy/5']);
      expect(entry.canonicalCode, 'CD');
      expect(entry.filteredPartId, isNull);
      expect(entry.hasSpectrum, isFalse);
    },
  );

  test(
    'authoritative empty results do not resurrect cached server classifications',
    () async {
      cache = [excerpt];
      expect(await load(() async => []), isEmpty);
      expect(calls, ['owner/5', 'tenant.example/104', 'legacy/5']);
    },
  );

  test('a failed request with no offline data remains an error', () async {
    await expectLater(
      load(() async => throw StateError('offline')),
      throwsStateError,
    );
  });

  test('another owner or environment cannot load the recording', () async {
    owned!.env = 'preprod';
    expect(await load(() async => [excerpt]), isEmpty);
    owned = null;
    expect(await load(() async => [excerpt]), isEmpty);
    expect(calls, ['owner/5', 'owner/5']);
  });

  test('discards late results after a scope switch', () async {
    final response = Completer<List<Map<String, dynamic>>>();
    final started = Completer<void>();
    final result = load(() {
      started.complete();
      return response.future;
    });
    await started.future;
    active = false;
    response.complete([excerpt]);
    expect(await result, isEmpty);
    expect(calls, ['owner/5', 'tenant.example/104']);
  });
}
