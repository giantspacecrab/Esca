// lib/core/yin_pitch_detector.dart
import 'dart:typed_data';

class YinPitchDetector {
  int _n = 0;
  int _maxTau = 0;
  Float64List _s = Float64List(0);
  Float64List _d = Float64List(0);
  Float64List _dPrime = Float64List(0);

  void _ensureCapacity(int n) {
    if (n == _n) return;
    _n = n;
    _maxTau = n ~/ 2;
    _s = Float64List(n);
    _d = Float64List(_maxTau);
    _dPrime = Float64List(_maxTau);
  }

  double pitch(
    List<int> samples,
    int sampleRate, {
    double threshold = 0.2,
    double confidenceThreshold = 0.7,
  }) {
    final int n = samples.length;
    if (n < 32) return 0.0;
    _ensureCapacity(n);

    // Remove DC offset + build s[] in one pass.
    double mean = 0.0;
    for (int i = 0; i < n; i++) {
      mean += samples[i];
    }
    mean /= n;
    for (int i = 0; i < n; i++) {
      _s[i] = samples[i] - mean;
    }

    // Difference function d[tau]
    for (int tau = 1; tau < _maxTau; tau++) {
      double sum = 0.0;
      for (int j = 0; j < n - tau; j++) {
        final double delta = _s[j] - _s[j + tau];
        sum += delta * delta;
      }
      _d[tau] = sum;
    }

    // Cumulative mean normalized difference dPrime[tau]
    _dPrime[0] = 1.0;
    double runningSum = 0.0;
    for (int tau = 1; tau < _maxTau; tau++) {
      runningSum += _d[tau];
      _dPrime[tau] = runningSum == 0.0 ? 1.0 : (_d[tau] * tau / runningSum);
    }

    // Absolute threshold + local minimum
    int tauEstimate = -1;
    for (int tau = 2; tau < _maxTau; tau++) {
      if (_dPrime[tau] < threshold) {
        while (tau + 1 < _maxTau && _dPrime[tau + 1] < _dPrime[tau]) {
          tau++;
        }
        tauEstimate = tau;
        break;
      }
    }
    if (tauEstimate == -1) return 0.0;

    final double confidence = 1.0 - _dPrime[tauEstimate];
    if (confidence < confidenceThreshold) return 0.0;

    // Parabolic interpolation around tauEstimate
    double tauD = tauEstimate.toDouble();
    if (tauEstimate > 1 && tauEstimate < _maxTau - 1) {
      final x0 = _dPrime[tauEstimate - 1];
      final x1 = _dPrime[tauEstimate];
      final x2 = _dPrime[tauEstimate + 1];
      final a = (x0 + x2 - 2 * x1) / 2.0;
      if (a != 0.0) {
        final b = (x2 - x0) / 2.0;
        tauD -= b / (2.0 * a);
      }
    }

    return tauD <= 0.0 ? 0.0 : (sampleRate / tauD);
  }
}
