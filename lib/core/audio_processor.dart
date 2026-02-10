// lib/core/audio_processor.dart
import 'dart:typed_data';
import '../utility/pitch_result.dart';
import 'yin_pitch_detector.dart';

class AudioProcessor {
  static const int bufferSize = 4096;
  static const int amplitudeThreshold = 125; //to filter bg noise. <-sense+
  static const int sampleRate = 44100;

  final Int32List _ringBuffer = Int32List(bufferSize);
  int _bufferIndex = 0;
  final YinPitchDetector _yinDetector = YinPitchDetector();

  Int32List? _pcmBuffer;
  int _pcmBufferSize = 0;

  // Convert PCM16 bytes to int samples
  Int32List _pcm16ToIntSamples(Uint8List bytes) {
    final int n = bytes.length ~/ 2;

    // Reuse buffer if possible, otherwise allocate new one
    if (_pcmBuffer == null || _pcmBufferSize < n) {
      _pcmBuffer = Int32List(n);
      _pcmBufferSize = n;
    }

    final samples = _pcmBuffer!;
    for (int i = 0, j = 0; j < n; i += 2, j++) {
      int sample = bytes[i] | (bytes[i + 1] << 8);
      if (sample >= 0x8000) sample -= 0x10000;
      samples[j] = sample;
    }

    return samples;
  }

  // checks for loudness
  bool _hasSignificantAmplitude(Int32List samples) {
    int maxAmplitude = 0;
    for (int i = 0; i < samples.length; i++) {
      final abs = samples[i].abs();
      if (abs > maxAmplitude) maxAmplitude = abs;
    }
    return maxAmplitude >= amplitudeThreshold;
  }

  final PitchResult _result = PitchResult();

  PitchResult processChunk(Uint8List pcmBytes) {
    final samples = _pcm16ToIntSamples(pcmBytes);

    final hasAmplitude = _hasSignificantAmplitude(samples);

    if (!hasAmplitude) {
      // Fill ring buffer even when quiet (for continuity)
      for (int i = 0; i < samples.length; i++) {
        _ringBuffer[_bufferIndex] = samples[i];
        _bufferIndex = (_bufferIndex + 1) % bufferSize;
      }
      _result.reset();

      return _result;
    }

    for (int i = 0; i < samples.length; i++) {
      _ringBuffer[_bufferIndex] = samples[i];
      _bufferIndex = (_bufferIndex + 1) % bufferSize;
    }

    final freq = _yinDetector.pitch(_ringBuffer, sampleRate);

    _result.set(freq > 0 ? freq : null, 0.0);

    return _result;
  }
}
