// lib/utility/pitch_worker.dart
import 'dart:isolate';
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../utility/pitch_result.dart';
import '../core/audio_processor.dart';

class PitchWorker {
  late Isolate _isolate;
  SendPort? _sendPort;
  final _receivePort = ReceivePort();
  bool _disposed = false;
  final _sendPortCompleter = Completer<SendPort>();

  int _requestId = 0;
  final Map<int, Completer<PitchResult>> _pendingCompleters = {};

  static final PitchResult _droppedResult = PitchResult();

  Future<void> start() async {
    // listener before spawning isolate to catch all messages
    _receivePort.listen((message) {
      if (message is SendPort) {
        // First message is the SendPort from isolate
        _sendPort = message;
        if (!_sendPortCompleter.isCompleted) {
          _sendPortCompleter.complete(message);
        }
      } else if (message is List && message.length == 3) {
        // Subsequent messages are results with [requestId, frequency, rms]
        final requestId = message[0] as int;
        final frequency = message[1] as double?;
        final rms = message[2] as double;
        final completer = _pendingCompleters.remove(requestId);
        if (completer != null && !completer.isCompleted) {
          final result = PitchResult(frequency: frequency, rms: rms);
          completer.complete(result);
        }
      }
    });

    _isolate = await Isolate.spawn(_entry, _receivePort.sendPort);

    await _sendPortCompleter.future;
  }

  /// Send raw PCM bytes to isolate for processing
  Future<PitchResult> processAudio(Uint8List pcmBytes) async {
    if (_disposed) throw StateError('PitchWorker disposed');
    if (_sendPort == null) {
      _droppedResult.reset();
      return _droppedResult;
    }

    // Drop request if too many pending
    if (_pendingCompleters.isNotEmpty) {
      // Cancel oldest request
      final oldestId = _pendingCompleters.keys.first;
      final completer = _pendingCompleters.remove(oldestId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(_droppedResult);
      }
    }

    final requestId = ++_requestId;
    final completer = Completer<PitchResult>();
    _pendingCompleters[requestId] = completer;

    try {
      // Use TransferableTypedData for zero-copy transfer
      final transferable = TransferableTypedData.fromList([pcmBytes]);
      _sendPort!.send([requestId, transferable]);

      final result = await completer.future.timeout(
        const Duration(milliseconds: 500),
        onTimeout: () {
          _pendingCompleters.remove(requestId);
          _droppedResult.reset();
          return _droppedResult;
        },
      );

      return result;
    } catch (e) {
      _pendingCompleters.remove(requestId);
      _droppedResult.reset();
      if (kDebugMode) {
        print('[MAIN] Request $requestId error: $e');
      }
      return _droppedResult;
    }
  }

  void dispose() {
    _disposed = true;
    _receivePort.close();
    _isolate.kill(priority: Isolate.immediate);
  }

  static void _entry(SendPort mainPort) {
    final port = ReceivePort();
    mainPort.send(port.sendPort);

    final processor = AudioProcessor();
    bool processing = false;
    int? currentRequestId;
    TransferableTypedData? currentPcmBytes;

    void processCurrent() {
      if (processing || currentRequestId == null || currentPcmBytes == null) {
        return;
      }
      processing = true;

      final requestId = currentRequestId!;
      final transferable = currentPcmBytes!;
      currentRequestId = null;
      currentPcmBytes = null;

      try {
        final pcmBytes = transferable.materialize().asUint8List();

        final result = processor.processChunk(pcmBytes);

        mainPort.send([requestId, result.frequency, result.rms]);
      } catch (e) {
        mainPort.send([requestId, null, 0.0]);
        if (kDebugMode) {
          print('[ISOLATE] Error processing request $requestId: $e');
        }
      }

      processing = false;

      // Process next if one arrived while processing
      if (currentRequestId != null) {
        processCurrent();
      }
    }

    port.listen((message) {
      if (message is List && message.length == 2) {
        final requestId = message[0] as int;
        final transferable = message[1] as TransferableTypedData;

        // Drop old request if new one arrives
        currentRequestId = requestId;
        currentPcmBytes = transferable;

        if (!processing) {
          processCurrent();
        }
      }
    });
  }
}
