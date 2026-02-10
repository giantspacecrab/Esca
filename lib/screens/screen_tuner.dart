// lib/screens/screen_tuner.dart
import '../utility/tuner_zone.dart';
import '../utility/tuner_note.dart';
import '../utility/tunings.dart';
import '../utility/pitch_worker.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:audio_streamer/audio_streamer.dart';
import 'dart:typed_data';
import 'dart:math';

class TunerScreen extends StatefulWidget {
  const TunerScreen({super.key});

  @override
  State<TunerScreen> createState() => _TunerScreenState();
}

class _TunerScreenState extends State<TunerScreen>
    with SingleTickerProviderStateMixin {
  String currentNote = '-';
  String currentOctave = '-';
  double currentFreq = 0.0;
  double get targetFreq {
    if (selectedStringIndex < 0 ||
        selectedStringIndex >= currentTuning.stringNotes.length) {
      return 0.0;
    }
    return currentTuning.getFrequencies(concertPitch)[selectedStringIndex];
  }

  double centsOffset = 0.0;
  double centsUi = 0.0;
  int scaleCentsMult = 10;
  Tuning currentTuning = standardTuning;
  double concertPitch = 440.0; //A4
  int selectedStringIndex = -1; //string the user tapped (0-5)
  List<bool> stringTuned = List.filled(6, false); // for 6 strings

  Timer? _silenceTimer;
  Timer? _decayTimer;

  bool _detecting = false;
  bool manualMode = false;
  final AudioStreamer _audioStreamer = AudioStreamer();
  StreamSubscription<List<double>>? _audioSub;
  int? _actualSampleRate;
  int _lastPitchMs = 0;
  static const int pitchIntervalMs = 100; // interval between pictch detections
  late PitchWorker _pitchWorker;
  TunerZone activeZone = TunerZone.none;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnim;
  int _inTuneConsecutiveCount = 0;
  static const int minConsecutiveInTune = 2;
  final Map<TunerZone, ValueNotifier<double>> zoneIntensity = {
    for (var z in TunerZone.values) z: ValueNotifier<double>(0.0),
  };

  double? _lockedFreq; // null = unlocked
  DateTime? _lastSoundTime;
  static const Duration silenceThreshold = Duration(milliseconds: 500);
  static const double lockRange = 0.30; // to handle string tuning
  int _consecutiveDiscards = 0;
  static const int maxConsecutiveDiscards = 7;

  @override
  void initState() {
    super.initState();
    requestMicrophonePermission();

    _pitchWorker = PitchWorker();
    _pitchWorker.start();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _pulseAnim = Tween(
      begin: 0.85,
      end: 1.15,
    ).chain(CurveTween(curve: Curves.easeInOut)).animate(_pulseController);

    _startDecayTimerIfNeeded();
  }

  // Convert float samples to PCM16 bytes
  Uint8List _floatToPCM16(List<double> input) {
    final buffer = Int16List(input.length);
    for (int i = 0; i < input.length; i++) {
      final s = (input[i].clamp(-1.0, 1.0) * 32767).round();
      buffer[i] = s;
    }
    return buffer.buffer.asUint8List();
  }

  // Locks to first played frequency to discard noise/fix octave errors
  // Unlocks on silence interval or n number discarded frequencies
  double? _lockToFrequency(double detectedFreq) {
    final now = DateTime.now();

    // check for silence unlock
    if (_lastSoundTime != null) {
      final silenceDuration = now.difference(_lastSoundTime!);
      if (silenceDuration > silenceThreshold) {
        _lockedFreq = null;
        _consecutiveDiscards = 0;
        if (kDebugMode) {
          print("UNLOCKED after ${silenceDuration.inMilliseconds}ms silence");
        }
      }
    }

    _lastSoundTime = now;

    // lock to first detected frequency
    if (_lockedFreq == null) {
      _lockedFreq = detectedFreq;
      _consecutiveDiscards = 0;
      if (kDebugMode) {
        print("LOCKED to ${detectedFreq.toStringAsFixed(1)} Hz");
      }
      return detectedFreq;
    }

    // discard frequencies that are not within locked range
    final minFreq = _lockedFreq! * (1 - lockRange);
    final maxFreq = _lockedFreq! * (1 + lockRange);

    if (detectedFreq >= minFreq && detectedFreq <= maxFreq) {
      _consecutiveDiscards = 0; // reset on accepted frequency
      return detectedFreq;
    } else {
      _consecutiveDiscards++;

      // unlock after n consecutives discards
      if (_consecutiveDiscards >= maxConsecutiveDiscards) {
        final oldLockedFreq = _lockedFreq;
        _lockedFreq = null;
        _consecutiveDiscards = 0;
        if (kDebugMode) {
          print(
            "UNLOCKED after $maxConsecutiveDiscards consecutive discards (was locked to ${oldLockedFreq!.toStringAsFixed(1)} Hz)",
          );
        }
        return null; // after this next detection will lock fresh freq
      }

      if (kDebugMode) {
        print(
          "DISCARDED #$_consecutiveDiscards: ${detectedFreq.toStringAsFixed(1)} Hz (locked to ${_lockedFreq!.toStringAsFixed(1)} Hz ±${(lockRange * 100).toInt()}%)",
        );
      }
      return null;
    }
  }

  // MAIN AUDIO PROCESSING
  Future<void> processAudioChunk(Uint8List pcmBytes) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPitchMs < pitchIntervalMs || _detecting) return;

    _detecting = true;
    _lastPitchMs = now;

    // Process audio in isolate
    final result = await _pitchWorker.processAudio(pcmBytes);
    _detecting = false;

    if (!mounted) return;

    // Handle silence
    if (result.frequency == null) {
      _silenceTimer ??= Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() {
          currentFreq = 0.0;
          centsOffset = 0.0;
          centsUi = 0.0;
          activeZone = TunerZone.none;

          if (!manualMode) {
            currentNote = '-';
            currentOctave = '-';
            selectedStringIndex = -1;
          }
        });
        _silenceTimer = null;
      });
      return;
    }

    // Detection happens - cancel silence timer
    _silenceTimer?.cancel();
    _silenceTimer = null;

    final detectedFreq = result.frequency!;
    if (detectedFreq <= 0) return;

    // Locks to first played frequency to discard noise/fix octave errors
    final acceptedFreq = _lockToFrequency(detectedFreq);
    if (acceptedFreq == null) return;

    double calculatedCents;
    String displayNote;
    String displayOctave;
    int newIndex = 0;

    if (manualMode) {
      // MANUAL MODE: Target = selected string's frequency
      calculatedCents = 1200 * log(acceptedFreq / targetFreq) / ln2;
      final targetNote = frequencyToNote(
        targetFreq,
        concertPitch: concertPitch,
      );
      displayNote = targetNote.noteName;
      displayOctave = targetNote.octave.toString();

      if (kDebugMode) {
        print(
          "${calculatedCents.abs().toStringAsFixed(1)} cents , detected: ${acceptedFreq.toStringAsFixed(2)} Hz, target ${targetFreq.toStringAsFixed(2)} Hz",
        );
      }
    } else {
      // AUTO MODE: Target = closest semitone to detected frequency
      newIndex = _findClosestStringIndex(acceptedFreq);
      final targetFreq = currentTuning.getFrequencies(concertPitch)[newIndex];

      final tunerNote = frequencyToNote(
        acceptedFreq,
        concertPitch: concertPitch,
        targetFreq: targetFreq,
      );
      final fullNote = currentTuning.stringNotes[newIndex]; // "F#3"
      final noteName = fullNote.substring(0, fullNote.length - 1); // "F#"
      final octave = fullNote.substring(fullNote.length - 1); // "3"
      calculatedCents = tunerNote.cents;
      displayNote = noteName;
      displayOctave = octave;

      // Auto-select closest string in tuning
      if (newIndex != selectedStringIndex) {
        selectedStringIndex = newIndex;
      }

      if (kDebugMode) print(tunerNote);
    }

    double scaledCents = calculatedCents / scaleCentsMult;
    final newZone = getTunerZone(scaledCents);

    // Track consecutive in-tune detections
    if (newZone == TunerZone.inTune) {
      _inTuneConsecutiveCount++;
    } else {
      _inTuneConsecutiveCount = 0;
      _pulseController.stop(); // Stop circle pulse if cents not stable
    }

    // Only trigger circle pulse after n consecutive stable in tune readings
    if (_inTuneConsecutiveCount >= minConsecutiveInTune) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else {
      _pulseController.stop();
    }

    setState(() {
      currentNote = displayNote;
      currentOctave = displayOctave;
      currentFreq = acceptedFreq;
      centsOffset = calculatedCents;
      centsUi = scaledCents;
      activeZone = newZone;
      if (!manualMode) selectedStringIndex = newIndex;
      if (activeZone == TunerZone.inTune &&
          _inTuneConsecutiveCount >= minConsecutiveInTune) {
        stringTuned[selectedStringIndex] = true;
      }
    });

    zoneIntensity[newZone]!.value = 1.0;
    _startDecayTimerIfNeeded();
  }

  void _resetTunedStrings() {
    stringTuned = List.filled(6, false);
  }

  int _findClosestStringIndex(double detectedFreq) {
    final freqs = currentTuning.getFrequencies(concertPitch);
    double minDiff = double.infinity;
    int closestIndex = 0;
    for (int i = 0; i < freqs.length; i++) {
      final diff = (detectedFreq - freqs[i]).abs();
      if (diff < minDiff) {
        minDiff = diff;
        closestIndex = i;
      }
    }
    return closestIndex;
  }

  // Handles ui indicators decay
  void _startDecayTimerIfNeeded() {
    bool hasActiveZone = false;
    for (final notifier in zoneIntensity.values) {
      if (notifier.value > 0) {
        hasActiveZone = true;
        break;
      }
    }

    if (hasActiveZone && _decayTimer == null) {
      _decayTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
        bool stillActive = false;
        for (final notifier in zoneIntensity.values) {
          final newValue = (notifier.value - 0.02).clamp(0.0, 1.0);
          notifier.value = newValue;
          if (newValue > 0) stillActive = true;
        }
        if (!stillActive) {
          _decayTimer?.cancel();
          _decayTimer = null;
        }
      });
    }
  }

  Future<void> requestMicrophonePermission() async {
    var status = await Permission.microphone.status;
    if (!status.isGranted) {
      status = await Permission.microphone.request();
    }

    if (status.isGranted) {
      if (kDebugMode) print('Microphone permission granted');
      unawaited(startListening());
    } else {
      if (kDebugMode) print('Microphone permission denied');
    }
  }

  Future<void> startListening() async {
    if (!(await Permission.microphone.isGranted)) {
      await Permission.microphone.request();
    }

    _audioStreamer.sampleRate = 44100;

    _audioSub = _audioStreamer.audioStream.listen(
      (List<double> buffer) async {
        if (_detecting) return;

        _actualSampleRate ??= await _audioStreamer.actualSampleRate;

        final pcmBytes = _floatToPCM16(buffer);
        unawaited(processAudioChunk(pcmBytes));
      },
      onError: (e) {
        if (kDebugMode) {
          print('Audio streamer error: $e');
        }
      },
    );

    if (kDebugMode) {
      print('Started listening (audio_streamer)');
    }
  }

  Future<void> stopListening() async {
    await _audioSub?.cancel();
    _audioSub = null;

    if (kDebugMode) {
      print('Stopped listening');
    }
  }

  // Handle string tap (manual mode only)
  void _onStringTapped(int index) {
    if (!manualMode) return;
    if (index == -1) return;
    setState(() {
      selectedStringIndex = index;
      final targetNote = frequencyToNote(
        targetFreq,
        concertPitch: concertPitch,
      );
      currentNote = targetNote.noteName;
      currentOctave = targetNote.octave.toString();
      centsOffset = 0.0;
      centsUi = 0.0;
      activeZone = TunerZone.none;
    });
  }

  void _toggleManualMode(bool isAutoMode) {
    final enableManual = !isAutoMode;

    setState(() {
      manualMode = enableManual;
      if (enableManual) {
        // Reset to any string, otherwise error
        selectedStringIndex = 0;

        final targetNote = frequencyToNote(targetFreq);
        currentNote = targetNote.noteName;
        currentOctave = targetNote.octave.toString();
        centsOffset = 0.0;
        centsUi = 0.0;
        activeZone = TunerZone.none;

        _silenceTimer?.cancel();
        _silenceTimer = null;
      }
    });
  }

  @override
  void dispose() {
    _silenceTimer?.cancel();
    _decayTimer?.cancel();
    _audioSub?.cancel();
    _pulseController.dispose();
    _pitchWorker.dispose();

    for (final notifier in zoneIntensity.values) {
      notifier.dispose();
    }
    super.dispose();
  }

  // UI ahead
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black87,
      appBar: AppBar(
        backgroundColor: Colors.black87,
        elevation: 0,
        title: Text(
          currentTuning.name,
          style: const TextStyle(
            color: Colors.deepPurpleAccent,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.menu),
          onPressed: () => _showTuningSelector(context),
          color: Colors.deepPurpleAccent,
          iconSize: 40,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: () => _showA4Selector(context),
            color: Colors.deepPurpleAccent,
            iconSize: 40,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
            child: Container(
              height: 250,
              decoration: BoxDecoration(
                color: Color(0xFF0a0a0d),
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(16),
                  bottom: Radius.circular(16),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(height: 20),
                        // indicators
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final maxHeight = constraints.maxHeight;
                              final maxWidth = constraints.maxWidth;
                              final barWidth = maxWidth * 0.06;
                              final greenDotSize = maxWidth * 0.14;

                              return Center(
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      "\u2009♭",
                                      style: TextStyle(
                                        fontSize: 45,
                                        color: Colors.white,
                                      ),
                                    ),

                                    // flat zones
                                    ..._buildZoneBars(maxHeight, barWidth, [
                                      TunerZone.farFlat,
                                      TunerZone.midFlat,
                                      TunerZone.nearFlat,
                                    ]),

                                    // in tune circle
                                    AnimatedBuilder(
                                      animation: _pulseAnim,
                                      builder: (context, child) {
                                        final isActive =
                                            activeZone == TunerZone.inTune;

                                        return Transform.scale(
                                          scale:
                                              isActive ? _pulseAnim.value : 1.0,
                                          child: AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 250,
                                            ),
                                            width: greenDotSize,
                                            height: greenDotSize,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color:
                                                  isActive
                                                      ? Colors.greenAccent
                                                      : Colors.white10,
                                              boxShadow:
                                                  isActive
                                                      ? [
                                                        BoxShadow(
                                                          color: Colors
                                                              .greenAccent
                                                              .withValues(
                                                                alpha: .9,
                                                              ),
                                                          blurRadius:
                                                              25 *
                                                              _pulseAnim.value,
                                                          spreadRadius: 4,
                                                        ),
                                                      ]
                                                      : [],
                                            ),
                                          ),
                                        );
                                      },
                                    ),

                                    // sharp zones
                                    ..._buildZoneBars(maxHeight, barWidth, [
                                      TunerZone.nearSharp,
                                      TunerZone.midSharp,
                                      TunerZone.farSharp,
                                    ]),

                                    const Text(
                                      "♯\u2009",
                                      style: TextStyle(
                                        fontSize: 35,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),

                        const SizedBox(height: 4),

                        //cents offset text
                        Transform.translate(
                          offset: const Offset(0, -6),
                          child: Text(
                            activeZone == TunerZone.inTune
                                ? 'IN TUNE'
                                : (centsUi > 0
                                    ? '+${centsUi.toStringAsFixed(0)}'
                                    : centsUi.toStringAsFixed(0)),
                            style: TextStyle(
                              fontSize: 28,
                              color:
                                  activeZone == TunerZone.inTune
                                      ? Colors.greenAccent
                                      : Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // headstock + strings
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 400 / 450,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    final h = constraints.maxHeight;
                    return _buildHeadstock(w, h);
                  },
                ),
              ),
            ),
          ),
        ],
      ),

      // auto/manual mode switch
      floatingActionButton: Padding(
        padding: const EdgeInsets.only(bottom: 8, right: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "AUTO",
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 4),
            Transform(
              transform: Matrix4.diagonal3Values(1.5, 1.4, 1),
              alignment: Alignment.center,
              child: Switch(
                value: !manualMode,
                onChanged: _toggleManualMode,
                activeThumbColor: Colors.deepPurpleAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Helper widgets
  List<Widget> _buildZoneBars(
    double maxHeight,
    double barWidth,
    List<TunerZone> zones,
  ) {
    final colors = {
      TunerZone.farFlat: Colors.red[800]!,
      TunerZone.midFlat: Colors.orange[700]!,
      TunerZone.nearFlat: Colors.yellow[700]!,
      TunerZone.nearSharp: Colors.yellow[700]!,
      TunerZone.midSharp: Colors.orange[700]!,
      TunerZone.farSharp: Colors.red[800]!,
    };

    final heights = {
      TunerZone.farFlat: maxHeight * 0.95,
      TunerZone.midFlat: maxHeight * 0.7,
      TunerZone.nearFlat: maxHeight * 0.5,
      TunerZone.nearSharp: maxHeight * 0.5,
      TunerZone.midSharp: maxHeight * 0.7,
      TunerZone.farSharp: maxHeight * 0.95,
    };

    return zones.map((zone) {
      return ValueListenableBuilder<double>(
        valueListenable: zoneIntensity[zone]!,
        builder:
            (context, intensity, _) => _tunerBar(
              height: heights[zone]!,
              width: barWidth,
              activeColor: colors[zone]!,
              intensity: intensity,
            ),
      );
    }).toList();
  }

  Widget _buildHeadstock(double w, double h) {
    return Stack(
      children: [
        // Headstock
        Positioned.fill(
          child: Image.asset('assets/images/acoustic.png', fit: BoxFit.contain),
        ),

        // Note display panel
        Positioned(
          left: w * 0.22,
          top: h * 0.05,
          width: w * 0.56,
          height: h * 0.18,
          child: FittedBox(fit: BoxFit.contain, child: _notePanel()),
        ),

        // Left side
        _buildStringLabel(
          note: currentTuning.stringNotes[0],
          index: 0,
          position: Offset(w * 0.10, h * 0.56),
          w: w,
          h: h,
        ),
        _buildStringLabel(
          note: currentTuning.stringNotes[1],
          index: 1,
          position: Offset(w * 0.10, h * 0.365),
          w: w,
          h: h,
        ),
        _buildStringLabel(
          note: currentTuning.stringNotes[2],
          index: 2,
          position: Offset(w * 0.10, h * 0.168),
          w: w,
          h: h,
        ),

        // Right side
        _buildStringLabel(
          note: currentTuning.stringNotes[5],
          index: 5,
          position: Offset(w * 0.90 - 48, h * 0.56),
          w: w,
          h: h,
        ),
        _buildStringLabel(
          note: currentTuning.stringNotes[4],
          index: 4,
          position: Offset(w * 0.90 - 48, h * 0.365),
          w: w,
          h: h,
        ),
        _buildStringLabel(
          note: currentTuning.stringNotes[3],
          index: 3,
          position: Offset(w * 0.90 - 48, h * 0.168),
          w: w,
          h: h,
        ),
      ],
    );
  }

  Widget _buildStringLabel({
    required String note,
    required int index,
    required Offset position,
    required double w,
    required double h,
  }) {
    final isSelected = selectedStringIndex == index;
    final isTuned = stringTuned[index];

    final tuningStatusColor =
        isTuned ? Colors.green.shade500 : Colors.redAccent;

    return Positioned(
      left: position.dx,
      top: position.dy,
      child: GestureDetector(
        onTap: () => _onStringTapped(index),
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: tuningStatusColor,
            border:
                isSelected ? Border.all(color: Colors.white, width: 2.5) : null,
            boxShadow:
                isSelected
                    ? [
                      BoxShadow(
                        color: tuningStatusColor.withValues(alpha: .8),
                        blurRadius: 12,
                        spreadRadius: 2,
                      ),
                    ]
                    : null,
          ),
          alignment: Alignment.center,
          child: Text(
            note,
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),
      ),
    );
  }

  Widget _tunerBar({
    required double height,
    required double width,
    required Color activeColor,
    required double intensity,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Color.lerp(Colors.white10, activeColor, intensity),
        borderRadius: BorderRadius.circular(width * 0.2),
        boxShadow:
            intensity > 0
                ? [
                  BoxShadow(
                    color: activeColor.withValues(alpha: intensity),
                    blurRadius: 18 * intensity,
                    spreadRadius: 2 * intensity,
                  ),
                ]
                : [],
      ),
    );
  }

  void _showA4Selector(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder:
          (context) => AlertDialog(
            backgroundColor: Colors.black87,
            title: Center(
              child: Text(
                'Concert Pitch (A4)',
                style: TextStyle(
                  color: Colors.deepPurpleAccent,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            content: StatefulBuilder(
              builder: (context, setStateInner) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${concertPitch.toStringAsFixed(1)} Hz',
                      style: const TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.bold,
                        color: Colors.greenAccent,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Slider(
                      value: concertPitch,
                      min: 416.0,
                      max: 466.0,
                      divisions: 50,
                      label: '${concertPitch.toStringAsFixed(1)} Hz',
                      onChanged: (value) {
                        setState(() => concertPitch = value);
                        setStateInner(() {});
                      },
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.deepPurpleAccent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () {
                        setState(() => concertPitch = 440.0);
                        setStateInner(() {});
                      },
                      child: const Text(
                        'DEFAULT',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            actions: [
              // Only CLOSE button in actions bar
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  'CLOSE',
                  style: TextStyle(color: Colors.deepPurpleAccent),
                ),
              ),
            ],
          ),
    );
  }

  void _showTuningSelector(BuildContext context) {
    // Auto-expand category containing current tuning
    final expandedCategory =
        tuningCategories.entries
            .firstWhere(
              (e) => e.value.contains(currentTuning),
              orElse: () => tuningCategories.entries.first,
            )
            .key;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black87,
      builder: (BuildContext context) {
        return Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 20),
              const Text(
                'Select Tuning',
                style: TextStyle(
                  color: Colors.deepPurpleAccent,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              // Category list
              Expanded(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: tuningCategories.length,
                  itemBuilder: (context, index) {
                    final category = tuningCategories.keys.elementAt(index);
                    final tunings = tuningCategories[category]!;

                    return _buildCategoryTile(
                      context,
                      category,
                      tunings,
                      isInitiallyExpanded: category == expandedCategory,
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              // Close button
              InkWell(
                onTap: () => Navigator.pop(context),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: double.infinity, // ← Full width
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    color: Colors.deepPurpleAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Text(
                      'CLOSE',
                      style: TextStyle(
                        color: Colors.deepPurpleAccent,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCategoryTile(
    BuildContext context,
    String category,
    List<Tuning> tunings, {
    bool isInitiallyExpanded = false,
  }) {
    return Card(
      color: Colors.black,
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        initiallyExpanded: isInitiallyExpanded,
        title: Text(
          category,
          style: const TextStyle(
            color: Colors.deepPurpleAccent,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
        trailing: Icon(
          Icons.keyboard_arrow_down,
          color: Colors.deepPurpleAccent,
        ),
        childrenPadding: const EdgeInsets.symmetric(vertical: 8),
        children:
            tunings.map((tuning) {
              final isActive = tuning == currentTuning;
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 4,
                ),
                leading:
                    isActive
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : const Icon(Icons.circle_outlined, color: Colors.grey),
                title: Text(
                  tuning.name,
                  style: TextStyle(
                    color: isActive ? Colors.green : Colors.white,
                    fontSize: 17,
                    fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                subtitle: Text(
                  tuning.stringNotes.join(' • '),
                  style: const TextStyle(color: Colors.grey, fontSize: 13),
                ),
                tileColor:
                    isActive ? Colors.green.withValues(alpha: .08) : null,
                onTap: () {
                  setState(() {
                    currentTuning = tuning;
                    _resetTunedStrings();
                    selectedStringIndex = 0;
                    if (manualMode) {
                      final targetNote = frequencyToNote(
                        targetFreq,
                        concertPitch: concertPitch,
                      );
                      currentNote = targetNote.noteName;
                      currentOctave = targetNote.octave.toString();
                    }
                  });
                  Navigator.pop(context);
                },
              );
            }).toList(),
      ),
    );
  }

  Widget _notePanel() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.cyanAccent, width: 2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: currentNote,
                  style: const TextStyle(
                    fontSize: 44,
                    color: Colors.cyanAccent,
                  ),
                ),
                TextSpan(
                  text: currentOctave,
                  style: const TextStyle(
                    fontSize: 26,
                    color: Colors.cyanAccent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${targetFreq.toStringAsFixed(2)} Hz',
            style: const TextStyle(fontSize: 16, color: Colors.cyanAccent),
          ),
        ],
      ),
    );
  }
}
