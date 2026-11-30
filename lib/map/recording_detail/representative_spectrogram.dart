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
typedef _Interval = ({double start, double end});
typedef _Preview = ({
  SpectrogramPart part,
  _Interval interval,
  ClassificationResult? analysis,
});
typedef LoadPartAnalysis =
    Future<ClassificationResult?> Function(int, CancelToken);
typedef LoadPartSpectrogram = Future<Uint8List> Function(int, CancelToken);

double _seconds(Duration duration) =>
    duration.inMicroseconds / Duration.microsecondsPerSecond;

String _elementName(SongElement element) =>
    element.name == 'phrase' ? t('songAnalysis.phrase') : element.name;

class RepresentativeSpectrogram extends StatefulWidget {
  const RepresentativeSpectrogram({
    super.key,
    required this.parts,
    required this.interval,
    required this.environment,
    this.loadAnalysis = PartAnalysisApi.fetch,
    this.loadPng = PartAnalysisApi.spectrogram,
  });
  final List<SpectrogramPart> parts;
  final ({DateTime start, DateTime end})? interval;
  final String environment;
  final LoadPartAnalysis loadAnalysis;
  final LoadPartSpectrogram loadPng;

  @override
  State<RepresentativeSpectrogram> createState() =>
      _RepresentativeSpectrogramState();
}

class _RepresentativeSpectrogramState extends State<RepresentativeSpectrogram> {
  final generation = TelemetrySession.foreground.generation;
  bool get current =>
      widget.environment == Config.dataEnvironment &&
      generation == TelemetrySession.foreground.generation;
  CancelToken cancel = CancelToken();
  late Future<_Preview?> selection;

  @override
  void initState() {
    super.initState();
    selection = _select(cancel);
  }

  @override
  void didUpdateWidget(RepresentativeSpectrogram old) {
    super.didUpdateWidget(old);
    if (!listEquals(widget.parts, old.parts) ||
        widget.interval != old.interval ||
        widget.environment != old.environment) {
      _restart();
    }
  }

  void _restart() {
    cancel.cancel();
    cancel = CancelToken();
    selection = _select(cancel);
  }

  Future<_Preview?> _select(CancelToken token) async {
    if (!current) return null;
    final hint = widget.interval;
    if (hint != null) {
      // Filtered-part IDs identify model excerpts. The PNG belongs to the
      // original audio part that contains that excerpt.
      for (final part in widget.parts) {
        final start = part.start, end = part.end;
        if (start != null &&
            end != null &&
            !hint.start.isBefore(start) &&
            !hint.end.isAfter(end)) {
          return (
            part: part,
            interval: (
              start: _seconds(hint.start.difference(start)),
              end: _seconds(hint.end.difference(start)),
            ),
            analysis: null,
          );
        }
      }
    }

    // Older metadata can lack a projected interval. The classifier can also
    // identify its representative by a zero-based index into segments.
    final ordered = [...widget.parts]
      ..sort((a, b) {
        if (a.start != null && b.start != null) {
          final order = a.start!.compareTo(b.start!);
          if (order != 0) return order;
        } else if (a.start != b.start) {
          return a.start == null ? 1 : -1;
        }
        return a.id.compareTo(b.id);
      });
    for (final part in ordered) {
      if (token.isCancelled || !current) return null;
      final result = await widget.loadAnalysis(part.id, token);
      if (result == null) continue;
      ClassificationSegment? first;
      for (final (i, s) in result.segments.indexed) {
        if ((s.isRepresentant ?? (i == result.representantId)) &&
            s.end > s.start &&
            (first == null || s.start < first.start)) {
          first = s;
        }
      }
      if (first != null) {
        return (
          part: part,
          interval: (start: first.start, end: first.end),
          analysis: result,
        );
      }
    }
    return null;
  }

  @override
  void dispose() {
    cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Preview?>(
    future: selection,
    builder: (_, snapshot) {
      if (!current || snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      if (snapshot.hasError) return _Retry(onRetry: () => setState(_restart));
      final preview = snapshot.data;
      if (preview == null) return const SizedBox.shrink();
      return _SpectrogramImage(
        key: ObjectKey(preview),
        preview: preview,
        token: cancel,
        current: () => mounted && current,
        loadPng: widget.loadPng,
        loadAnalysis: widget.loadAnalysis,
        retry: () => setState(_restart),
      );
    },
  );
}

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

class _SpectrogramImage extends StatefulWidget {
  const _SpectrogramImage({
    super.key,
    required this.preview,
    required this.token,
    required this.current,
    required this.loadPng,
    required this.loadAnalysis,
    required this.retry,
  });
  final _Preview preview;
  final CancelToken token;
  final bool Function() current;
  final LoadPartSpectrogram loadPng;
  final LoadPartAnalysis loadAnalysis;
  final VoidCallback retry;
  @override
  State<_SpectrogramImage> createState() => _SpectrogramImageState();
}

class _SpectrogramImageState extends State<_SpectrogramImage> {
  late final Future<Uint8List> image;
  ClassificationResult? analysis;
  int? selected;
  @override
  void initState() {
    super.initState();
    final p = widget.preview;
    image = widget.loadPng(p.part.id, widget.token);
    analysis = p.analysis;
    if (analysis == null) _loadElements();
  }

  Future<void> _loadElements() async {
    try {
      final result = await widget.loadAnalysis(
        widget.preview.part.id,
        widget.token,
      );
      if (mounted && !widget.token.isCancelled && widget.current()) {
        setState(() => analysis = result);
      }
    } catch (_) {
      // The PNG is public even when this account cannot read the analysis.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: image,
    builder: (_, snapshot) {
      if (!widget.current()) return const SizedBox.shrink();
      if (snapshot.hasError) return _Retry(onRetry: widget.retry);
      final png = snapshot.data;
      if (png == null) return const LinearProgressIndicator();
      final p = widget.preview;
      final segment = analysis?.segments
          .where(
            (s) =>
                (s.start - p.interval.start).abs() <= .04 &&
                (s.end - p.interval.end).abs() <= .04,
          )
          .firstOrNull;
      final part = p.part;
      final duration =
          analysis?.duration ??
          (part.start != null && part.end != null
              ? _seconds(part.end!.difference(part.start!))
              : null);
      final cropped =
          duration != null &&
          duration.isFinite &&
          duration > 0 &&
          p.interval.end > p.interval.start &&
          p.interval.start >= 0 &&
          p.interval.start < duration;
      final start = cropped ? p.interval.start : 0.0;
      final end = cropped ? math.min(p.interval.end, duration) : 0.0;
      final elements =
          (segment?.elements ??
                  analysis?.elements ??
                  analysis?.segments.expand(
                    (s) => s.elements ?? const <SongElement>[],
                  ) ??
                  const <SongElement>[])
              .where(
                (e) =>
                    cropped &&
                    e.end > e.start &&
                    e.start < end &&
                    e.end > start,
              )
              .toList();
      final title = t('songAnalysis.representativeSpectrum');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            LayoutBuilder(
              builder: (context, box) {
                final width = box.maxWidth;
                final scale = cropped ? width / (end - start) : 0.0;
                return SizedBox(
                  height: 120,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned.fill(
                        child: Image.memory(
                          png,
                          fit: BoxFit.fill,
                          semanticLabel: title,
                          frameBuilder: (_, child, frame, _) => Stack(
                            children: [
                              Positioned(
                                left: cropped ? -start * scale : 0,
                                width: cropped ? duration * scale : width,
                                top: 0,
                                bottom: 0,
                                child: child,
                              ),
                            ],
                          ),
                          errorBuilder: (_, _, _) =>
                              _Retry(onRetry: widget.retry),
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
                          child: IgnorePointer(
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
                    ],
                  ),
                );
              },
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (cropped) Text('${start.toStringAsFixed(2)} s'),
                const Text('0–12 kHz'),
                if (cropped) Text('${end.toStringAsFixed(2)} s'),
              ],
            ),
            if (elements.isNotEmpty)
              Wrap(
                spacing: 4,
                children: [
                  for (final (i, e) in elements.indexed)
                    ChoiceChip(
                      label: Text(_elementName(e)),
                      tooltip:
                          '${e.start.toStringAsFixed(2)}–${e.end.toStringAsFixed(2)} s',
                      selected: selected == i,
                      onSelected: (active) =>
                          setState(() => selected = active ? i : null),
                    ),
                ],
              ),
          ],
        ),
      );
    },
  );
}
