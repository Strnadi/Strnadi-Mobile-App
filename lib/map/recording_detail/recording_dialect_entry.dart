import 'package:flutter/material.dart';

enum RecordingDialectConfidence { confirmed, predicted, userGuess, unknown }

class RecordingDialectEntry {
  const RecordingDialectEntry({
    this.filteredPartId,
    this.startDate,
    this.endDate,
    this.sourceLabels = const {},
    required this.canonicalCode,
    required this.displayLabel,
    required this.isRepresentant,
    required this.startOffset,
    required this.endOffset,
    required this.confidence,
    required this.color,
  });

  final Map<String, String> sourceLabels;
  final int? filteredPartId;
  final DateTime? startDate, endDate;
  final Duration? startOffset, endOffset;
  final String canonicalCode, displayLabel;
  final bool isRepresentant;
  final RecordingDialectConfidence confidence;
  final Color color;

  bool get hasDialect =>
      confidence == RecordingDialectConfidence.confirmed ||
      confidence == RecordingDialectConfidence.predicted;

  bool get hasSpectrum =>
      hasDialect &&
      filteredPartId != null &&
      startDate != null &&
      endDate?.isAfter(startDate!) == true;

  int get sortGroup => isRepresentant ? 0 : (hasDialect ? 1 : 2);

  static Future<List<RecordingDialectEntry>> loadColors(
    List<RecordingDialectEntry> entries,
    Future<List<Color>> Function(List<String>) lookup,
  ) async {
    if (entries.isEmpty) return entries;
    final codes = entries.map((entry) => entry.canonicalCode).toSet().toList();
    final colors = await lookup(codes);
    final byCode = {
      for (var i = 0; i < codes.length && i < colors.length; i++)
        codes[i]: colors[i],
    };
    return [
      for (final entry in entries)
        entry.withColor(byCode[entry.canonicalCode] ?? entry.color),
    ];
  }

  RecordingDialectEntry withColor(Color value) => RecordingDialectEntry(
    filteredPartId: filteredPartId,
    startDate: startDate,
    endDate: endDate,
    sourceLabels: sourceLabels,
    canonicalCode: canonicalCode,
    displayLabel: displayLabel,
    isRepresentant: isRepresentant,
    startOffset: startOffset,
    endOffset: endOffset,
    confidence: confidence,
    color: value,
  );
}
