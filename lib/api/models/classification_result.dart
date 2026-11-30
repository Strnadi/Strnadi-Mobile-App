import 'dart:typed_data';
import 'package:strnadi/song_analysis/song_decoder.dart';

typedef _Json = Map<String, dynamic>;

double _number(Object? value) {
  if (value is! num || !value.isFinite) {
    throw const FormatException('Expected a finite classification value');
  }
  return value.toDouble();
}

(double, double) _pair(dynamic value) {
  if (value is! List || value.length != 2) {
    throw const FormatException('Expected a pair of classification values');
  }
  return (_number(value[0]), _number(value[1]));
}

List<T> _list<T>(dynamic values, T Function(dynamic) read) {
  if (values is! List) {
    throw const FormatException('Expected a classification array');
  }
  return values.map(read).toList(growable: false);
}

List<SongElement>? _elements(dynamic values) => values == null
    ? null
    : _list(
        values,
        (e) => SongElement(
          e['name'] as String,
          _number(e['start']),
          _number(e['end']),
          _number(e['confidence']),
        ),
      );

class ClassificationSegment implements ReviewedSong {
  ClassificationSegment.fromJson(Map<String, dynamic> json)
    : interval = _pair(json['interval']),
      label = json['label'] as String?,
      confidence = (json['confidence'] as num?)?.toDouble(),
      intervalSource = json['intervalSource'] as String?,
      ending = (json['ending'] as num?)?.toDouble(),
      fullPredictions = (json['fullPredictions'] as _Json?)?.map(
        (k, v) => MapEntry(k, _number(v)),
      ),
      isRepresentant = json['isRepresentant'] as bool?,
      elements = _elements(json['elements']),
      elementSequence = json['elementSequence'] as String?,
      labelFromElements = json['labelFromElements'] as String?,
      elementsAgree = json['elementsAgree'] as bool?,
      embedding = json['embedding'] == null
          ? null
          : _list(json['embedding'], _number),
      mapPosition = json['mapPosition'] == null
          ? null
          : _pair(json['mapPosition']);

  final (double, double) interval;
  final String? intervalSource, elementSequence, labelFromElements;
  final double? ending;
  final Map<String, double>? fullPredictions;
  final bool? isRepresentant, elementsAgree;
  final List<double>? embedding;
  final (double, double)? mapPosition;
  @override
  final String? label;
  @override
  final double? confidence;
  @override
  final List<SongElement>? elements;
  @override
  double get start => interval.$1;
  @override
  double get end => interval.$2;
  @override
  Uint8List? get spectrum => null;
}

class ClassificationResult {
  ClassificationResult.fromJson(Map<String, dynamic> json)
    : segments = _list(
        json['segments'],
        (s) => ClassificationSegment.fromJson(s as _Json),
      ),
      representantId = json['representantId'] as int?,
      duration = (json['duration'] as num?)?.toDouble(),
      elements = _elements(json['elements']),
      model = switch (json['model']) {
        final _Json m => (
          labels: List<String>.from(m['labels']),
          outputs: List<String>.from(m['outputs']),
          tags: m['tags'] == null ? null : List<String>.from(m['tags']),
          frameSeconds: (m['frameSeconds'] as num?)?.toDouble(),
          embeddingSize: m['embeddingSize'] as int?,
        ),
        null => null,
        _ => throw const FormatException('Invalid classification model'),
      },
      scan = switch (json['scan']) {
        final _Json s => (
          windows: s['windows'] as int,
          classified: s['classified'] as int,
        ),
        null => null,
        _ => throw const FormatException('Invalid classification scan'),
      },
      tags = switch (json['tags']) {
        final _Json t => (
          frameSeconds: _number(t['frameSeconds']),
          names: List<String>.from(t['names']),
          probabilities: _list(
            t['probabilities'],
            (row) => _list(row, _number),
          ),
        ),
        null => null,
        _ => throw const FormatException('Invalid classification tags'),
      };

  final List<ClassificationSegment> segments;
  final int? representantId;
  final double? duration;
  final List<SongElement>? elements;
  final ({
    List<String> labels,
    List<String> outputs,
    List<String>? tags,
    double? frameSeconds,
    int? embeddingSize,
  })?
  model;
  final ({int windows, int classified})? scan;
  final ({
    double frameSeconds,
    List<String> names,
    List<List<double>> probabilities,
  })?
  tags;
}
