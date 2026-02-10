// lib/utility/tuner_note.dart
import 'dart:math';

class TunerNote {
  final String noteName;
  final int octave;
  final double detectedFreq;
  final double targetFreq;
  final double cents;

  TunerNote({
    required this.noteName,
    required this.octave,
    required this.detectedFreq,
    required this.targetFreq,
    required this.cents,
  });

  @override
  String toString() {
    String sharpFlat = cents > 0 ? "sharp" : "flat";
    return "$noteName$octave, ${cents.abs().toStringAsFixed(1)} cents $sharpFlat, detected: ${detectedFreq.toStringAsFixed(2)} Hz, target ${targetFreq.toStringAsFixed(2)} Hz";
  }
}

TunerNote frequencyToNote(
  double detectedFreq, {
  double targetFreq = 0,
  double concertPitch = 440.0,
}) {
  const List<String> noteNames = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];

  int midi = (69 + 12 * log(detectedFreq / concertPitch) / ln2).round();
  String noteName = noteNames[midi % 12];
  int octave = (midi ~/ 12) - 1;
  if (targetFreq == 0) targetFreq = concertPitch * pow(2, (midi - 69) / 12);
  double cents = 1200 * log(detectedFreq / targetFreq) / ln2;

  return TunerNote(
    noteName: noteName,
    octave: octave,
    detectedFreq: detectedFreq,
    targetFreq: targetFreq,
    cents: cents,
  );
}
