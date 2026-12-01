import 'package:flutter/material.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/api/services/part_analysis_api.dart';
import 'filtered_spectrogram.dart';
import 'recording_dialect_entry.dart';

class RecordingDialectsSection extends StatelessWidget {
  const RecordingDialectsSection({
    super.key,
    required this.loading,
    required this.error,
    required this.entries,
    required this.environment,
    this.parts = const [],
    this.loadPng = PartAnalysisApi.filteredSpectrogram,
    this.loadAnalysis = PartAnalysisApi.fetch,
  });

  final String environment;
  final List<SpectrogramPart> parts;
  final LoadFilteredSpectrogram loadPng;
  final LoadPartAnalysis loadAnalysis;
  final bool loading;
  final String? error;
  final List<RecordingDialectEntry> entries;

  @override
  Widget build(BuildContext context) {
    final decoration = BoxDecoration(
      border: Border.all(color: Colors.grey),
      borderRadius: BorderRadius.circular(10),
    );
    const titleStyle = TextStyle(fontWeight: FontWeight.bold, fontSize: 14);

    if (loading) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10.0),
        decoration: decoration,
        child: Row(
          children: [
            Expanded(child: Text(t('dialectBadge.title'), style: titleStyle)),
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
        ),
      );
    }

    if (error != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10.0),
        decoration: decoration,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('dialectBadge.title'), style: titleStyle),
            const SizedBox(height: 6),
            Text(
              t('map.dialogs.error.title'),
              style: TextStyle(color: Colors.red.shade400, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (entries.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10.0),
        decoration: decoration,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('dialectBadge.title'), style: titleStyle),
            const SizedBox(height: 6),
            Text(
              t('dialectKeywords.unknown'),
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10.0),
      decoration: decoration,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t('dialectBadge.title'), style: titleStyle),
            const SizedBox(height: 8),
            for (final (index, entry) in entries.indexed)
              _buildDialectTile(entry, initiallyExpanded: index == 0),
          ],
        ),
      ),
    );
  }

  Widget _buildDialectTile(
    RecordingDialectEntry entry, {
    required bool initiallyExpanded,
  }) {
    final start = entry.startDate, end = entry.endDate;
    final part = entry.hasSpectrum
        ? parts
              .where(
                (p) =>
                    p.start != null &&
                    p.end != null &&
                    !start!.isBefore(p.start!) &&
                    !end!.isAfter(p.end!),
              )
              .singleOrNull
        : null;
    final source = switch (entry.confidence) {
      RecordingDialectConfidence.confirmed => t(
        'map.clusterPicker.sources.confirmed',
      ),
      RecordingDialectConfidence.predicted => t('map.clusterPicker.sources.ai'),
      RecordingDialectConfidence.userGuess => t(
        'map.clusterPicker.sources.user',
      ),
      RecordingDialectConfidence.unknown => null,
    };
    return ExpansionTile(
      key: entry.filteredPartId == null
          ? ObjectKey(entry)
          : ValueKey((entry.filteredPartId, entry.canonicalCode)),
      initiallyExpanded: initiallyExpanded,
      tilePadding: const EdgeInsets.symmetric(horizontal: 6),
      childrenPadding: const EdgeInsets.fromLTRB(6, 0, 6, 10),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      leading: Icon(
        entry.isRepresentant ? Icons.star_rounded : Icons.circle,
        size: entry.isRepresentant ? 22 : 14,
        color: entry.color,
        semanticLabel: entry.isRepresentant
            ? t('songAnalysis.representative')
            : null,
      ),
      title: Text(entry.displayLabel),
      subtitle: Text(
        [
          if (entry.isRepresentant) t('songAnalysis.representative'),
          ?_timeLabel(entry),
          ?source,
        ].join(' · '),
      ),
      children: [
        for (final source in entry.sourceLabels.entries)
          Text('${t(source.key)} · ${source.value}'),
        if (entry.hasSpectrum)
          FilteredSpectrogram(
            filteredPartId: entry.filteredPartId!,
            start: start!,
            end: end!,
            part: part,
            environment: environment,
            loadPng: loadPng,
            loadAnalysis: loadAnalysis,
          )
        else
          Text(t('map.spectrogram.unavailable')),
      ],
    );
  }

  String? _timeLabel(RecordingDialectEntry entry) {
    final start = entry.startOffset, end = entry.endOffset ?? start;
    if (start == null || end == null) return null;
    final from = entry.startDate, to = entry.endDate;
    if (start == end && from != null && to != null && to.isAfter(from)) {
      String clock(DateTime value) {
        final time = value.toLocal();
        return [
          time.hour,
          time.minute,
          time.second,
        ].map((n) => n.toString().padLeft(2, '0')).join(':');
      }

      return '${clock(from)} – ${clock(to)}';
    }
    final String startText = _formatDurationLabel(start);
    final String endText = _formatDurationLabel(end);
    if (startText == endText) {
      return startText;
    }
    return '$startText - $endText';
  }

  String _formatDurationLabel(Duration value) {
    if (value <= Duration.zero) {
      return '0:00';
    }
    final int totalSeconds = value.inSeconds;
    final int hours = totalSeconds ~/ 3600;
    final int minutes = (totalSeconds ~/ 60) % 60;
    final int seconds = totalSeconds % 60;
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${twoDigits(minutes)}:${twoDigits(seconds)}';
    }
    final int totalMinutes = totalSeconds ~/ 60;
    return '$totalMinutes:${twoDigits(seconds)}';
  }
}
