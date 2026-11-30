import 'dart:math' as math;
import 'dart:typed_data';

const dialectLabels = ['BC', 'BE', 'BhBl', 'BlBh', 'None', 'Unfinished', 'XB'];
const elementLabels = [
  'bg',
  'phrase',
  'B',
  'C',
  'E',
  'L',
  'H',
  'X',
  'Bh',
  'Bl',
];

class SongElement {
  const SongElement(this.name, this.start, this.end, this.confidence);
  final String name;
  final double start, end, confidence;
}

abstract interface class ReviewedSong {
  String? get label;
  double get start;
  double get end;
  double? get confidence;
  List<SongElement>? get elements;
  Uint8List? get spectrum;
}

class DetectedSong implements ReviewedSong {
  const DetectedSong(
    this.label,
    this.start,
    this.end,
    this.confidence,
    this.elements,
    this.spectrum,
  );
  @override
  final String label;
  @override
  final double start, end, confidence;
  @override
  final List<SongElement> elements;
  @override
  final Uint8List spectrum;
}

int _best(List<double> values) {
  int best = 0;
  for (int i = 1; i < values.length; i++) {
    if (values[i] > values[best]) best = i;
  }
  return best;
}

double _weight(double t) =>
    math.min((t - 0.2) / 1.0, (3.9 - t) / 0.7).clamp(0.0, 1.0);

typedef SongVote = ({double ending, String label, double confidence});

/// Attention voting and edge-weighted 40 ms tag track from the classifier scan.
class SongDecoder {
  SongDecoder(this.windows, this.duration)
    : _votes = Float64List(windows + 11),
      _classes = List.generate(windows + 11, (_) => Float64List(7)),
      _track = List.generate((duration / 0.04).ceil(), (_) => Float64List(10)),
      _weights = Float64List((duration / 0.04).ceil());

  final int windows;
  final double duration;
  final Float64List _votes, _weights;
  final List<Float64List> _classes, _track;
  SongVote? _single;

  SongVote _vote(double ending, List<double> p) {
    final scores = Float64List.fromList(p)..[4] = 0;
    final index = _best(scores);
    final confidence = scores[index] / scores.reduce((a, b) => a + b);
    final label = dialectLabels[index];
    return (
      ending: math.min(duration, ending),
      label: label != 'Unfinished' && confidence < 0.6 ? 'Unknown' : label,
      confidence: confidence,
    );
  }

  void vote(int window, Float32List probabilities, Float32List attention) {
    final pSong = 1 - probabilities[4];
    if (pSong <= 0.5) return;
    final peak = _best(attention) * 0.04;
    if (windows == 1) {
      _single = _vote(peak, probabilities);
      return;
    }
    final w = pSong * _weight(peak);
    // The service uses NumPy's nearest-even rounding for vote bins.
    final tenths = window * 10 + _best(attention);
    final base = tenths ~/ 10;
    final remainder = tenths % 10;
    final bin =
        base + (remainder > 5 || (remainder == 5 && base.isOdd) ? 1 : 0);
    _votes[bin] += w;
    for (int i = 0; i < 7; i++) {
      _classes[bin][i] += probabilities[i] * w;
    }
  }

  void addTags(double seconds, Float32List tags) {
    final offset = (seconds / .04).round();
    for (int i = 0; i < 100 && offset + i < _track.length; i++) {
      final weight = (math.min(i + .5, 99.5 - i) * .04 / .6).clamp(.05, 1.0);
      final target = _track[offset + i];
      _weights[offset + i] += weight;
      for (int k = 0; k < 10; k++) {
        target[k] += weight * tags[k * 100 + i];
      }
    }
  }

  List<SongVote> detections() {
    if (windows == 1) return [?_single];
    final possible = [for (int j = 0; j <= 10; j++) _weight(j * .4)];
    final full = possible.reduce((a, b) => a + b);
    final smoothed = Float64List(_votes.length);
    for (int i = 0; i < _votes.length; i++) {
      smoothed[i] =
          _votes[i] +
          (i > 0 ? .5 * _votes[i - 1] : 0) +
          (i + 1 < _votes.length ? .5 * _votes[i + 1] : 0);
    }
    final result = <SongVote>[];
    for (int i = 0; i < smoothed.length; i++) {
      if (smoothed[i] <= 0) continue;
      double available = 0;
      for (int j = 0; j <= 10; j++) {
        if (i - j >= 0 && i - j < windows) available += possible[j];
      }
      if (smoothed[i] < 1.5 * available / full ||
          (result.isNotEmpty && i * .4 - result.last.ending <= 1)) {
        continue;
      }
      if (smoothed
          .sublist(math.max(0, i - 2), math.min(i + 3, smoothed.length))
          .any((v) => v > smoothed[i])) {
        continue;
      }
      final scores = Float64List.fromList(_classes[i]);
      for (final neighbour in [i - 1, i + 1]) {
        if (neighbour < 0 || neighbour >= _classes.length) continue;
        for (int c = 0; c < scores.length; c++) {
          scores[c] += .5 * _classes[neighbour][c];
        }
      }
      result.add(_vote(i * .4, scores));
    }
    return result;
  }

  double _boundary(int frame, int tag, bool rising) {
    final level = tag == 1 ? .8 : .2;
    double best = frame.toDouble(), distance = double.infinity;
    for (
      int j = math.max(0, frame - 8);
      j < math.min(_track.length - 1, frame + 8);
      j++
    ) {
      final a = _track[j][tag], b = _track[j + 1][tag];
      if (rising ? (a < level && b >= level) : (a >= level && b < level)) {
        final crossing = j + .5 + (level - a) / (b - a);
        if ((crossing - frame).abs() < distance) {
          best = crossing;
          distance = (crossing - frame).abs();
        }
      }
    }
    return best;
  }

  List<List<SongElement>> elementGroups() {
    for (int i = 0; i < _track.length; i++) {
      if (_weights[i] == 0) {
        _track[i][0] = 1;
      } else {
        for (int k = 0; k < 10; k++) {
          _track[i][k] /= _weights[i];
        }
      }
    }
    final runs = <({int tag, int start, int end})>[];
    final tags = _track.map(_best).toList();
    for (int first = 0; first < tags.length;) {
      int end = first + 1;
      int tag = tags[first];
      while (end < tags.length && tags[end] == tag) {
        end++;
      }
      final start = first;
      first = end;
      if (tag == 0 || end - start < 2) continue;
      var mergedStart = start;
      if (runs.isNotEmpty) {
        final previous = runs.last;
        final gap = start - previous.end;
        final whistle =
            gap <= 1 &&
            ((tag == 2 && previous.tag >= 8) ||
                (previous.tag == 2 && tag >= 8));
        if ((gap <= 2 && previous.tag == tag) || whistle) {
          runs.removeLast();
          mergedStart = previous.start;
          if (whistle) tag = math.max(tag, previous.tag);
        }
      }
      runs.add((tag: tag, start: mergedStart, end: end));
    }
    final groups = <List<SongElement>>[];
    for (final run in runs) {
      var start = _boundary(run.start, run.tag, true);
      var end = _boundary(run.end, run.tag, false);
      if (end - start < .5 * (run.end - run.start)) {
        start = run.start.toDouble();
        end = run.end.toDouble();
      }
      double confidence = 0;
      for (int i = run.start; i < run.end; i++) {
        confidence += _track[i][run.tag];
      }
      final element = SongElement(
        elementLabels[run.tag],
        math.min(duration, start * .04),
        math.min(duration, end * .04),
        confidence / (run.end - run.start),
      );
      final group = groups.lastOrNull;
      final gap = group == null
          ? double.infinity
          : element.start - group.last.end;
      if (run.tag == 1 &&
          group != null &&
          group.length == 1 &&
          group.first.name == 'phrase' &&
          gap < .4) {
        group[0] = SongElement(
          'phrase',
          group[0].start,
          element.end,
          math.min(group[0].confidence, element.confidence),
        );
      } else if (group == null || run.tag == 1 || gap > 1.5) {
        groups.add([element]);
      } else {
        group.add(element);
      }
    }
    return groups;
  }
}

List<SongElement> takeSongElements(
  List<List<SongElement>> groups,
  double ending,
) {
  int best = -1;
  double distance = double.infinity;
  for (int i = 0; i < groups.length; i++) {
    final group = groups[i];
    final start = group.first.start, end = group.last.end;
    final gap = ending >= start - .5 && ending <= end + .5
        ? 0.0
        : math.min((ending - start).abs(), (ending - end).abs());
    if (gap < distance) {
      best = i;
      distance = gap;
    }
  }
  return best >= 0 && distance <= 1 ? groups.removeAt(best) : [];
}
