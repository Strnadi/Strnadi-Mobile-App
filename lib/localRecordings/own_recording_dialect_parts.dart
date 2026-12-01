import 'package:strnadi/api/services/recording_detail_api_service.dart';
import 'package:strnadi/database/Models/recording.dart';
import 'package:strnadi/database/databaseNew.dart';
import 'package:strnadi/dialects/ModelHandler.dart';

typedef RecordingDialectParts = List<Map<String, dynamic>>;

Future<RecordingDialectParts> loadOwnRecordingDialectParts({
  required int localId,
  required String environment,
  required String host,
  required bool Function() current,
  Future<Recording?> Function(int) findOwned =
      DatabaseNew.getRecordingFromDbById,
  Future<RecordingDialectParts> Function(int, {required String host})?
  fetchRemote,
  Future<RecordingDialectParts> Function(int) readCache =
      DatabaseNew.getCachedDialectParts,
  Future<List<Dialect>> Function(int) readLegacy =
      DatabaseNew.getDialectsByRecordingId,
}) async {
  final recording = await findOwned(localId);
  if (!current() || recording == null || recording.env != environment) {
    return [];
  }
  final backendId = recording.BEId;
  Object? fetchError;
  if (backendId != null && backendId > 0) {
    try {
      final fetch =
          fetchRemote ?? const RecordingDetailApiService().fetchDialectParts;
      final rows = await fetch(backendId, host: host);
      if (!current()) return [];
      if (rows.isNotEmpty) return rows;
    } catch (error) {
      if (!current()) return [];
      fetchError = error;
      final rows = await readCache(localId);
      if (!current()) return [];
      if (rows.isNotEmpty) return rows;
    }
  }

  final legacy = await readLegacy(localId);
  if (!current()) return [];
  if (legacy.isEmpty && fetchError != null) throw fetchError;
  // A legacy dialect ID identifies the annotation, not a filtered excerpt.
  return [
    for (final dialect in legacy)
      {
        'startDate': dialect.startDate.toIso8601String(),
        'endDate': dialect.endDate.toIso8601String(),
        'detectedDialects': [
          {
            'userGuessDialect': dialect.userGuessDialect,
            'confirmedDialect': dialect.adminDialect,
          },
        ],
      },
  ];
}
