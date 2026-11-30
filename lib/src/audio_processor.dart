import 'dart:math' as math;
import 'dart:typed_data';

/// High-performance audio conversion and utility methods for streaming speech recognition.
class AudioProcessor {
  const AudioProcessor._();

  /// Converts 16-bit signed PCM byte buffer to a [Float32List] normalized between -1.0 and 1.0.
  ///
  /// Assumes little-endian 16-bit mono PCM audio (standard 16000Hz).
  static Float32List pcm16BytesToFloat32(Uint8List pcmBytes) {
    final byteData = ByteData.sublistView(pcmBytes);
    final numSamples = pcmBytes.lengthInBytes ~/ 2;
    final floatList = Float32List(numSamples);

    for (int i = 0; i < numSamples; i++) {
      final sample = byteData.getInt16(i * 2, Endian.little);
      // Normalize to [-1.0, 1.0]
      floatList[i] = sample / 32768.0;
    }

    return floatList;
  }

  /// Calculates root-mean-square (RMS) normalized volume (0.0 to 1.0) for visual feedback.
  static double calculateRms(Float32List samples) {
    if (samples.isEmpty) return 0.0;
    double sum = 0.0;
    for (int i = 0; i < samples.length; i++) {
      final s = samples[i];
      sum += s * s;
    }
    final mean = sum / samples.length;
    return math.sqrt(mean).clamp(0.0, 1.0);
  }
}
