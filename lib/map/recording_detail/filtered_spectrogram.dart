import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:strnadi/api/models/classification_result.dart';
import 'package:strnadi/api/services/part_analysis_api.dart';
import 'package:strnadi/config/config.dart';
import 'package:strnadi/localization/localization.dart';
import 'package:strnadi/logging/telemetry_session.dart';
import 'package:strnadi/song_analysis/song_decoder.dart';

typedef SpectrogramPart = ({int id, DateTime? start, DateTime? end});
typedef LoadPartAnalysis =
    Future<ClassificationResult?> Function(int, CancelToken);
typedef LoadFilteredSpectrogram = Future<Uint8List?> Function(int, CancelToken);

double _seconds(Duration duration) =>
    duration.inMicroseconds / Duration.microsecondsPerSecond;

String _elementName(SongElement element) =>
    element.name == 'phrase' ? t('songAnalysis.phrase') : element.name;

class _Retry extends StatelessWidget {
  const _Retry({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onRetry,
    icon: const Icon(Icons.refresh),
    label: Text(t('songAnalysis.retrySpectrum')),
  );
}

class FilteredSpectrogram extends StatefulWidget {
  const FilteredSpectrogram({
    super.key,
    required this.filteredPartId,
    required this.start,
    required this.end,
    required this.part,
    required this.environment,
    required this.loadPng,
    this.loadAnalysis = PartAnalysisApi.fetch,
  });
  final int filteredPartId;
  final DateTime start, end;
  final SpectrogramPart? part;
  final String environment;
  final LoadFilteredSpectrogram loadPng;
  final LoadPartAnalysis loadAnalysis;

  @override
  State<FilteredSpectrogram> createState() => _FilteredSpectrogramState();
}

class _FilteredSpectrogramState extends State<FilteredSpectrogram> {
  final generation = TelemetrySession.foreground.generation;
  bool get current =>
      widget.environment == Config.dataEnvironment &&
      generation == TelemetrySession.foreground.generation;
  CancelToken token = CancelToken();
  Future<Uint8List?>? image;
  ClassificationResult? analysis;
  int? selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FilteredSpectrogram old) {
    super.didUpdateWidget(old);
    if (old.filteredPartId != widget.filteredPartId ||
        old.start != widget.start ||
        old.end != widget.end ||
        old.environment != widget.environment ||
        old.part != widget.part) {
      _load();
    }
  }

  void _load() {
    token.cancel();
    token = CancelToken();
    analysis = null;
    selected = null;
    if (!current) return;
    image = widget.loadPng(widget.filteredPartId, token);
    if (widget.part case final part?) _loadElements(part.id, token);
  }

  Future<void> _loadElements(int partId, CancelToken request) async {
    try {
      final result = await widget.loadAnalysis(partId, request);
      if (mounted && !request.isCancelled && current) {
        setState(() => analysis = result);
      }
    } catch (_) {
      // Syllable annotations are optional for a public excerpt.
    }
  }

  @override
  void dispose() {
    token.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: image,
    builder: (_, snapshot) {
      if (!current) return const SizedBox.shrink();
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      if (snapshot.hasError) return _Retry(onRetry: () => setState(_load));
      final png = snapshot.data;
      if (png == null) return Text(t('map.spectrogram.unavailable'));
      final partStart = widget.part?.start;
      final start = partStart == null
          ? 0.0
          : _seconds(widget.start.difference(partStart));
      final end = start + _seconds(widget.end.difference(widget.start));
      final segment = analysis?.segments
          .where(
            (s) => (s.start - start).abs() <= .04 && (s.end - end).abs() <= .04,
          )
          .firstOrNull;
      final elements =
          (segment?.elements ??
                  analysis?.elements ??
                  analysis?.segments.expand(
                    (s) => s.elements ?? const <SongElement>[],
                  ) ??
                  const <SongElement>[])
              .where((e) => e.end > e.start && e.start < end && e.end > start)
              .toList();
      final title = t('songAnalysis.spectrum');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final width = box.maxWidth;
                final scale = width / (end - start);
                return AspectRatio(
                  aspectRatio: 5,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned.fill(
                        child: Image.memory(
                          png,
                          fit: BoxFit.fill,
                          semanticLabel: title,
                          errorBuilder: (_, _, _) =>
                              _Retry(onRetry: () => setState(_load)),
                        ),
                      ),
                      for (final (i, element) in elements.indexed)
                        Positioned(
                          left:
                              (math.max(start, element.start) - start) * scale,
                          top: 0,
                          bottom: 0,
                          width:
                              (math.min(end, element.end) -
                                  math.max(start, element.start)) *
                              scale,
                          child: Semantics(
                            button: true,
                            selected: selected == i,
                            child: Tooltip(
                              message:
                                  '${(math.max(start, element.start) - start).toStringAsFixed(2)}–${(math.min(end, element.end) - start).toStringAsFixed(2)} s',
                              child: InkWell(
                                onTap: () => setState(
                                  () => selected = selected == i ? null : i,
                                ),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: selected == i
                                        ? const Color(0x66ffffff)
                                        : null,
                                    border: Border(
                                      bottom: const BorderSide(
                                        color: Colors.amber,
                                        width: 4,
                                      ),
                                      left: BorderSide(
                                        color: selected == i
                                            ? Colors.white
                                            : Colors.amber,
                                        width: 1,
                                      ),
                                    ),
                                  ),
                                  child: Align(
                                    alignment: Alignment.bottomLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: ColoredBox(
                                          color: Colors.black87,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 3,
                                            ),
                                            child: Text(
                                              _elementName(element),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('0 s'),
                const Text('0–12 kHz'),
                Text('${(end - start).toStringAsFixed(2)} s'),
              ],
            ),
          ],
        ),
      );
    },
  );
}
