import 'dart:math' as math;
import 'dart:typed_data';

/// Deterministic mono PCM16 at 48 kHz. Contains field-like background,
/// repeated rising notes, a whistle and a quieter terminal note every 4 s.
/// Generated locally so the APK contains no field recordings.
Uint8List benchmarkWav(int seconds) {
  const rate = 48000;
  final samples = seconds * rate;
  final data = ByteData(44 + samples * 2);
  void tag(int offset, String text) {
    for (int i = 0; i < text.length; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + 2 * samples, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  final random = math.Random(473);
  for (int i = 0; i < samples; i++) {
    final t = (i % (rate * 4)) / rate;
    var value = (random.nextDouble() - .5) * .008;
    final phrase = t - .35;
    if (phrase >= 0 && phrase < 1.1) {
      final u = phrase % .12;
      if (u < .065) {
        value +=
            .13 *
            math.pow(math.sin(math.pi * u / .065), 2) *
            math.sin(2 * math.pi * (4400 * u + 8500 * u * u));
      }
    }
    for (final note in const [
      (1.52, .56, 4900.0, .14),
      (2.45, .58, 6300.0, .08),
    ]) {
      final u = t - note.$1;
      if (u >= 0 && u < note.$2) {
        value +=
            note.$4 *
            math.sin(math.pi * u / note.$2) *
            math.sin(2 * math.pi * (note.$3 * u - 120 * u * u));
      }
    }
    data.setInt16(44 + i * 2, (value * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}
