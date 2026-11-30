import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fftea/fftea.dart';

import '../recording/audio/wav/segment_file_operations.dart';
import '../recording/audio/wav/wav_reader.dart';

const modelRate = 32000;
const windowSamples = 128000;
const scanStep = 12800;
const spectrumBins = 303;
const previewRows = 64;
const previewColumns = 160;

/// Reads bounded spans of mono PCM16 in model sample coordinates. Each span
/// includes the source samples needed by the resampling filter at its edges.
class SongAudio {
  SongAudio._(this.region);
  final WavPcmDataRegion region;
  final _filters = <int, Float64List>{};
  static const _radius = 16;
  int get length =>
      (region.dataLength / 2 * modelRate / region.sampleRate).round();

  static Future<SongAudio> open(String path) async {
    final region = await readWavPcmDataRegion(
      const IoSegmentFileOperations(),
      path,
    );
    if (region.channels != 1 ||
        region.bitsPerSample != 16 ||
        region.dataLength == 0) {
      throw const FormatException('Expected a non-empty mono PCM16 recording.');
    }
    return SongAudio._(region);
  }

  Float64List _kernel(int phase) => _filters.putIfAbsent(phase, () {
    final cutoff = math.min(1.0, modelRate / region.sampleRate);
    final weights = Float64List(_radius * 2);
    var sum = 0.0;
    for (int tap = 0; tap < weights.length; tap++) {
      final x = tap - _radius + 1 - phase / modelRate;
      final sinc = x == 0
          ? cutoff
          : math.sin(math.pi * x * cutoff) / (math.pi * x);
      weights[tap] = sinc * (0.5 + 0.5 * math.cos(math.pi * x / _radius));
      sum += weights[tap];
    }
    for (int i = 0; i < weights.length; i++) {
      weights[i] /= sum;
    }
    return weights;
  });

  Future<Float32List> read(int start, int count) async {
    final rate = region.sampleRate;
    final available = math.min(count, length - start);
    final first = math.max(0, start * rate ~/ modelRate - _radius);
    final end = math.min(
      region.dataLength ~/ 2,
      (start + available) * rate ~/ modelRate + _radius + 1,
    );
    final raw = await const IoSegmentFileOperations().readRange(
      region.path,
      start: region.dataOffset + 2 * first,
      length: 2 * (end - first),
    );
    final bytes = ByteData.sublistView(raw);
    final samples = Float32List(count);
    for (int i = 0; i < available; i++) {
      final numerator = (start + i) * rate;
      final center = numerator ~/ modelRate - first;
      if (rate == modelRate) {
        samples[i] = bytes.getInt16(2 * center, Endian.little) / 32768;
        continue;
      }
      final kernel = _kernel(numerator % modelRate);
      var sum = 0.0;
      for (int k = 0; k < kernel.length; k++) {
        final index = center + k - _radius + 1;
        if (index >= 0 && index < end - first) {
          sum += kernel[k] * bytes.getInt16(2 * index, Endian.little);
        }
      }
      samples[i] = sum / 32768;
    }
    // Extend sub-window clips with quiet ambient audio from this clip.
    if (available > 0 && available < count) {
      final span = math.min(available, 1024);
      int quietest = 0;
      double lowestEnergy = double.infinity;
      for (int pos = 0; pos + span <= available; pos += span) {
        double energy = 0;
        for (int j = 0; j < span; j++) {
          energy += samples[pos + j] * samples[pos + j];
        }
        if (energy < lowestEnergy) {
          lowestEnergy = energy;
          quietest = pos;
        }
      }
      for (int i = available; i < count; i++) {
        samples[i] = samples[quietest + (i - available) % span];
      }
    }
    return samples;
  }
}

class SongSpectrum {
  final _fft = FFT(1024);
  final _frame = Float64List(1024);
  final _hann = Float64List.fromList(
    List.generate(1024, (i) => 0.5 - 0.5 * math.cos(2 * math.pi * i / 1024)),
  );

  Float32List _power(Float32List audio, int start, int lo, int hi) {
    for (int i = 0; i < 1024; i++) {
      final sample = start + i;
      _frame[i] = sample >= lo && sample < hi ? audio[sample] * _hann[i] : 0;
    }
    final bins = _fft.realFft(_frame);
    final power = Float32List(spectrumBins);
    for (int k = 0; k < power.length; k++) {
      final value = bins[k + 49];
      power[k] = value.x * value.x + value.y * value.y;
    }
    return power;
  }

  Float32List window(
    Float32List audio,
    int offset,
    int hop,
    Map<int, Float32List> cache,
  ) {
    double peak = 1e-6;
    final end = offset + windowSamples;
    for (int i = offset; i < end; i++) {
      peak = math.max(peak, audio[i].abs());
    }
    final gain = 0.25 / (peak * peak);
    final frames = windowSamples ~/ hop;
    final out = Float32List(frames * spectrumBins);
    for (int i = 0; i < frames; i++) {
      final start = offset + i * hop - (1024 - hop) ~/ 2;
      final inside = start >= offset && start + 1024 <= end;
      final power = inside
          ? cache.putIfAbsent(start, () => _power(audio, start, offset, end))
          : _power(audio, start, offset, end);
      for (int k = 0; k < spectrumBins; k++) {
        out[i * spectrumBins + k] = power[k] * gain;
      }
    }
    return out;
  }

  /// Linear-frequency heatmap of the detected interval, in time-major order.
  Uint8List preview(Float32List audio) {
    final values = Float32List(previewRows * previewColumns);
    double peak = 1e-12;
    for (int x = 0; x < previewColumns; x++) {
      final center = ((x + 0.5) * audio.length / previewColumns).floor();
      final power = _power(audio, center - 512, 0, audio.length);
      for (int k = 0; k < spectrumBins; k++) {
        final index = x * previewRows + k * previewRows ~/ spectrumBins;
        values[index] = math.max(values[index], power[k]);
        peak = math.max(peak, values[index]);
      }
    }
    return Uint8List.fromList([
      for (final p in values)
        ((1 + 10 * math.log(math.max(p / peak, 1e-12)) / math.ln10 / 55).clamp(
                  0,
                  1,
                ) *
                255)
            .round(),
    ]);
  }
}
