import 'package:flutter/material.dart';
import 'package:strnadi/dialects/dialect_keyword_translator.dart';
import 'package:strnadi/dialects/dialect_time_resolver.dart';
import 'package:strnadi/map/data/dialect_marker_selection.dart';
import 'recording_dialect_entry.dart';

/// Selects dialects and aligns their API timestamps with concatenated audio.
/// All inputs are supplied by the caller; this resolver performs no I/O.
class RecordingDialectResolver {
  const RecordingDialectResolver({
    required this.recordingCreatedAt,
    this.parts = const [],
    this.totalSeconds,
  });

  final DateTime recordingCreatedAt;
  final Iterable<DialectTimeSegment> parts;
  final double? totalSeconds;

  List<RecordingDialectEntry> resolve(
    List<Map<String, dynamic>> filteredParts, {
    bool includeSources = false,
  }) {
    final entries = <RecordingDialectEntry>[];
    for (final part in filteredParts) {
      final id = int.tryParse(part['id']?.toString() ?? '');
      final start = DateTime.tryParse(part['startDate']?.toString() ?? '');
      final end = DateTime.tryParse(part['endDate']?.toString() ?? '');
      final rows = part['detectedDialects'];
      final detected = rows is List
          ? rows.whereType<Map<String, dynamic>>()
          : const <Map<String, dynamic>>[];
      final summary = summarizeRecordingDialects(
        rows: [
          for (final row in detected)
            DetectedDialectSnapshot(
              confirmed: row['confirmedDialect'] as String?,
              predicted: row['predictedDialect'] as String?,
              guessed:
                  row['userGuessDialect'] as String? ??
                  row['dialectCode'] as String?,
            ),
        ],
        mode: DialectSummaryMode.all,
        canonicalize: (value) =>
            DialectKeywordTranslator.toEnglish(value) ?? '',
      );
      // Keep unfinished and unclassified excerpts in the table as well.
      final status =
          [
                for (final key in [
                  'confirmedDialect',
                  'predictedDialect',
                  'userGuessDialect',
                ])
                  ...detected.map((row) => row[key]).whereType<String>(),
                if (part['dialectCode'] case final String code) code,
              ]
              .map(DialectKeywordTranslator.toEnglish)
              .whereType<String>()
              .where((code) => code.isNotEmpty)
              .firstOrNull;
      final codes = summary.hasAnySelectedDialect
          ? summary.dialects
          : [
              summary.hasAuthoritativeNoDialect
                  ? 'No Dialect'
                  : status ?? 'Unknown',
            ];
      final sourceLabels = <String, String>{};
      if (includeSources) {
        for (final (field, labelKey) in const [
          ('userGuessDialect', 'recListItem.dialectDetails.userGuess'),
          ('predictedDialect', 'recListItem.dialectDetails.aiPrediction'),
          ('confirmedDialect', 'recListItem.dialectDetails.adminFinal'),
        ]) {
          final labels = detected
              .map((row) => row[field])
              .whereType<String>()
              .where((s) => s.trim().isNotEmpty)
              .map(DialectKeywordTranslator.toLocalized)
              .toSet();
          if (labels.isNotEmpty) sourceLabels[labelKey] = labels.join(', ');
        }
      }
      for (final code in codes) {
        entries.add(
          RecordingDialectEntry(
            filteredPartId: id != null && id > 0 ? id : null,
            sourceLabels: sourceLabels,
            startDate: start,
            endDate: end,
            startOffset: start == null
                ? null
                : _offsetWithinConcatenated(start),
            endOffset: start != null && end != null && !end.isBefore(start)
                ? _offsetWithinConcatenated(end)
                : null,
            canonicalCode: code,
            displayLabel: DialectKeywordTranslator.toLocalized(code),
            isRepresentant: _parseBool(part['representantFlag']),
            confidence: !summary.hasAnySelectedDialect
                ? RecordingDialectConfidence.unknown
                : switch (summary.selectedTier) {
                    SelectedDialectTier.confirmed =>
                      RecordingDialectConfidence.confirmed,
                    SelectedDialectTier.predicted =>
                      RecordingDialectConfidence.predicted,
                    SelectedDialectTier.guessed =>
                      RecordingDialectConfidence.userGuess,
                    SelectedDialectTier.none =>
                      RecordingDialectConfidence.unknown,
                  },
            color: Colors.grey.shade400,
          ),
        );
      }
    }
    entries.sort((a, b) {
      final group = a.sortGroup.compareTo(b.sortGroup);
      if (group != 0) return group;
      final start = a.startOffset, other = b.startOffset;
      if (start != null && other != null) {
        final time = start.compareTo(other);
        if (time != 0) return time;
        final timestamp = a.startDate!.compareTo(b.startDate!);
        if (timestamp != 0) return timestamp;
      } else if (start != other) {
        return start == null ? 1 : -1;
      }
      final id = (a.filteredPartId ?? 0).compareTo(b.filteredPartId ?? 0);
      return id != 0 ? id : a.canonicalCode.compareTo(b.canonicalCode);
    });
    return entries;
  }

  static bool _parseBool(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.toLowerCase();
      return normalized == 'true' || normalized == '1' || normalized == 'yes';
    }
    return false;
  }

  Duration _offsetWithinConcatenated(DateTime timestamp) {
    return resolveDialectOffset(
      timestamp: timestamp,
      recordingCreatedAt: recordingCreatedAt,
      parts: parts,
      totalSeconds: totalSeconds,
    );
  }
}
