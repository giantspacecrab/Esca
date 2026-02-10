// lib/utility/tunings.dart
import 'dart:math';

class Tuning {
  final String name;
  final List<String> stringNotes;

  const Tuning(this.name, this.stringNotes);

  List<double> getFrequencies(double concertPitch) {
    return stringNotes
        .map((note) => _noteToFrequency(note, concertPitch))
        .toList();
  }
}

// Gets frequency of a note
double _noteToFrequency(String noteName, double concertPitch) {
  final match = RegExp(r'^([A-G][#b]?)(\d+)$').firstMatch(noteName);
  if (match == null) throw ArgumentError('Invalid note: $noteName');

  final note = match.group(1)!;
  final octave = int.parse(match.group(2)!);

  // Semitone offsets from C
  const semitones = {
    'C': 0,
    'C#': 1,
    'Db': 1,
    'D': 2,
    'D#': 3,
    'Eb': 3,
    'E': 4,
    'F': 5,
    'F#': 6,
    'Gb': 6,
    'G': 7,
    'G#': 8,
    'Ab': 8,
    'A': 9,
    'A#': 10,
    'Bb': 10,
    'B': 11,
  };

  final semitoneIndex =
      semitones[note] ?? (throw ArgumentError('Unknown note: $note'));

  // A4 = semitone 57 from C0 (octave 4 * 12 + 9 for A)
  final semitonesFromA4 = (octave * 12 + semitoneIndex) - 57;

  return concertPitch * pow(2, semitonesFromA4 / 12);
}

// Standard Down Tunings
const standardTuning = Tuning('Standard', ['E2', 'A2', 'D3', 'G3', 'B3', 'E4']);

const halfStepDownTuning = Tuning('Half-Step Down', [
  'Eb2',
  'Ab2',
  'Db3',
  'Gb3',
  'Bb3',
  'Eb4',
]);

const dStandardTuning = Tuning('D Standard', [
  'D2',
  'G2',
  'C3',
  'F3',
  'A3',
  'D4',
]);

const dbStandardTuning = Tuning('Db Standard', [
  'Db2',
  'Gb2',
  'B2',
  'E3',
  'Ab3',
  'Db4',
]);

const cStandardTuning = Tuning('C Standard', [
  'C2',
  'F2',
  'Bb2',
  'Eb3',
  'G3',
  'C4',
]);

const baritoneStandardTuning = Tuning('Baritone Standard', [
  'B1',
  'E2',
  'A2',
  'D3',
  'F#3',
  'B3',
]);

// Drop Tunings
const dropDTuning = Tuning('Drop D', ['D2', 'A2', 'D3', 'G3', 'B3', 'E4']);

const dropCTuning = Tuning('Drop C', ['C2', 'G2', 'C3', 'F3', 'A3', 'D4']);

const dropBTuning = Tuning('Drop B', ['B1', 'F#2', 'B2', 'E3', 'G#3', 'C#4']);

const dropATuning = Tuning('Drop A', ['A1', 'E2', 'A2', 'D3', 'F#3', 'B3']);

// Open Major Tunings
const openDTuning = Tuning('Open D', ['D2', 'A2', 'D3', 'F#3', 'A3', 'D4']);

const openETuning = Tuning('Open E', ['E2', 'B2', 'E3', 'G#3', 'B3', 'E4']);

const openCTuning = Tuning('Open C', ['C2', 'G2', 'C3', 'G3', 'C4', 'E4']);

const openGTuning = Tuning('Open G', ['D2', 'G2', 'D3', 'G3', 'B3', 'D4']);

const openATuning = Tuning('Open A', ['E2', 'A2', 'E3', 'A3', 'C#4', 'E4']);

// Open Minor Tunings
const openDMinorTuning = Tuning('Open D Minor', [
  'D2',
  'A2',
  'D3',
  'F3',
  'A3',
  'D4',
]);

const openEMinorTuning = Tuning('Open E Minor', [
  'E2',
  'B2',
  'E3',
  'G3',
  'B3',
  'E4',
]);

const openAMinorTuning = Tuning('Open A Minor', [
  'E2',
  'A2',
  'E3',
  'A3',
  'C4',
  'E4',
]);

// Alternate tunings
const dadgadTuning = Tuning('DADGAD', ['D2', 'A2', 'D3', 'G3', 'A3', 'D4']);

const dadgcdTuning = Tuning('DADGCD', ['D2', 'A2', 'D3', 'G3', 'C4', 'D4']);

const cgcgcdTuning = Tuning('CGCGCD', ['C2', 'G2', 'C3', 'G3', 'C4', 'D4']);

final Map<String, List<Tuning>> tuningCategories = {
  'Standard Down': [
    standardTuning,
    halfStepDownTuning,
    dStandardTuning,
    dbStandardTuning,
    cStandardTuning,
    baritoneStandardTuning,
  ],
  'Drop Tunings': [dropDTuning, dropCTuning, dropBTuning, dropATuning],
  'Open Major': [
    openDTuning,
    openETuning,
    openCTuning,
    openGTuning,
    openATuning,
  ],
  'Open Minor': [openDMinorTuning, openEMinorTuning, openAMinorTuning],
  'Alternate': [dadgadTuning, dadgcdTuning, cgcgcdTuning],
};
