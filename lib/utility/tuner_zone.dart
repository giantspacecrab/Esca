// lib/utility/tuner_zone.dart
enum TunerZone {
  farFlat,
  midFlat,
  nearFlat,
  inTune,
  nearSharp,
  midSharp,
  farSharp,
  none,
}

TunerZone getTunerZone(double cents) {
  final absCents = cents.abs();

  if (absCents < 0.9) return TunerZone.inTune;

  if (cents < 0) {
    if (absCents > 40) return TunerZone.farFlat;
    if (absCents > 15) return TunerZone.midFlat;
    return TunerZone.nearFlat;
  } else {
    if (absCents > 40) return TunerZone.farSharp;
    if (absCents > 15) return TunerZone.midSharp;
    return TunerZone.nearSharp;
  }
}
