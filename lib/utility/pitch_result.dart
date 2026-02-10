// lib/utility/pitch_worker.dart
class PitchResult {
  double? frequency; // null if silence
  double rms;

  PitchResult({this.frequency, this.rms = 0.0});

  // Reuse this instance to avoid allocations
  void reset() {
    frequency = null;
    rms = 0.0;
  }

  void set(double? freq, double rmsValue) {
    frequency = freq;
    rms = rmsValue;
  }
}
