import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'song_audio.dart';
import 'song_decoder.dart';

String _time(double seconds) {
  final millis = (seconds * 1000).round();
  final minutes = millis ~/ 60000;
  final fraction = ((millis % 60000) / 1000).toStringAsFixed(2).padLeft(5, '0');
  return '$minutes:$fraction';
}

class SongBrowser extends StatefulWidget {
  const SongBrowser({
    super.key,
    required this.songs,
    required this.translate,
    this.segmentDetails,
  });
  final List<ReviewedSong> songs;
  final Widget Function(int index)? segmentDetails;
  final String Function(String) translate;
  @override
  State<SongBrowser> createState() => _SongBrowserState();
}

class _SongBrowserState extends State<SongBrowser> {
  int _index = 0;
  int? _element;
  void _show(int index) => setState(() {
    _index = index;
    _element = null;
  });
  @override
  Widget build(BuildContext context) {
    final t = widget.translate;
    final song = widget.songs[_index];
    final elements = song.elements ?? const <SongElement>[];
    final pixels = song.spectrum;
    final confidence = song.confidence;
    final label = switch (song.label) {
      'Unfinished' => t('songAnalysis.unfinished'),
      'Unknown' || null => t('songAnalysis.unknown'),
      final value => value,
    };
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${t('songAnalysis.song')} ${_index + 1} / ${widget.songs.length}',
                    style: theme.textTheme.labelMedium,
                  ),
                  Text(
                    confidence == null
                        ? label
                        : '$label · ${(confidence * 100).round()} %',
                    style: theme.textTheme.titleLarge,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: t('songAnalysis.previous'),
              onPressed: _index > 0 ? () => _show(_index - 1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: t('songAnalysis.next'),
              onPressed: _index + 1 < widget.songs.length
                  ? () => _show(_index + 1)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (widget.segmentDetails != null) widget.segmentDetails!(_index),
        if (pixels != null)
          Semantics(
            label: '${t('songAnalysis.spectrum')}, 1.5–11 kHz',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: const Size(double.infinity, 128),
                  painter: _SpectrumPainter(song, _element),
                ),
              ),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_time(song.start), style: theme.textTheme.labelSmall),
            if (pixels != null)
              Text('1.5–11 kHz', style: theme.textTheme.labelSmall),
            Text(_time(song.end), style: theme.textTheme.labelSmall),
          ],
        ),
        const SizedBox(height: 12),
        if (song.elements == null)
          Text(t('songAnalysis.elementsUnavailable'))
        else if (elements.isEmpty)
          Text(t('songAnalysis.noElements'))
        else
          Table(
            columnWidths: const {
              0: FlexColumnWidth(1.25),
              3: FlexColumnWidth(.85),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              TableRow(
                children: [
                  for (final title in [
                    'songAnalysis.element',
                    'songAnalysis.from',
                    'songAnalysis.to',
                    'songAnalysis.score',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(t(title), style: theme.textTheme.labelMedium),
                    ),
                ],
              ),
              for (int i = 0; i < elements.length; i++)
                TableRow(
                  decoration: BoxDecoration(
                    color: _element == i
                        ? theme.colorScheme.secondaryContainer
                        : null,
                    border: Border(
                      top: BorderSide(color: theme.dividerColor, width: .5),
                    ),
                  ),
                  children: [
                    for (final value in [
                      elements[i].name == 'phrase'
                          ? t('songAnalysis.phrase')
                          : elements[i].name,
                      _time(elements[i].start),
                      _time(elements[i].end),
                      '${(elements[i].confidence * 100).round()} %',
                    ])
                      TableRowInkWell(
                        onTap: () =>
                            setState(() => _element = _element == i ? null : i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(value, style: theme.textTheme.bodyMedium),
                        ),
                      ),
                  ],
                ),
            ],
          ),
      ],
    );
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.song, this.selected);
  final ReviewedSong song;
  final int? selected;
  static const _palette = [
    Color(0xff101627),
    Color(0xff263553),
    Color(0xff386185),
    Color(0xff459891),
    Color(0xffc9bf64),
    Color(0xffffe38d),
  ];
  static final _colors = List.generate(256, (i) {
    final p = i / 255 * (_palette.length - 1), j = p.floor();
    return Color.lerp(
      _palette[j],
      _palette[math.min(j + 1, _palette.length - 1)],
      p - j,
    )!;
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pixels = song.spectrum!;
    final elements = song.elements ?? const <SongElement>[];
    final paint = Paint()..isAntiAlias = false;
    final dx = size.width / previewColumns, dy = size.height / previewRows;
    for (int x = 0; x < previewColumns; x++) {
      for (int y = 0; y < previewRows; y++) {
        paint.color = _colors[pixels[x * previewRows + y]];
        canvas.drawRect(
          Rect.fromLTRB(
            x * dx,
            size.height - (y + 1) * dy,
            (x + 1) * dx,
            size.height - y * dy,
          ),
          paint,
        );
      }
    }
    double px(double seconds) =>
        ((seconds - song.start) / (song.end - song.start)).clamp(0, 1) *
        size.width;
    for (int i = 0; i < elements.length; i++) {
      final el = elements[i], left = px(el.start), right = px(el.end);
      paint.color = selected == i
          ? const Color(0x55ffffff)
          : const Color(0xaaffd65b);
      canvas.drawRect(
        Rect.fromLTRB(
          left,
          selected == i ? 0 : size.height - 4,
          right,
          size.height,
        ),
        paint,
      );
      if (selected == i) {
        paint.color = Colors.white;
        canvas.drawLine(Offset(left, 0), Offset(left, size.height), paint);
        canvas.drawLine(Offset(right, 0), Offset(right, size.height), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) =>
      oldDelegate.song != song || oldDelegate.selected != selected;
}
