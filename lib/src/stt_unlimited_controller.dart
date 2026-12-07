import 'dart:async';
import 'package:flutter/foundation.dart';

import 'package:record/record.dart';

import 'audio_processor.dart';
import 'stt_model_config.dart';
import 'stt_result.dart';
import 'stt_worker_isolate.dart';

/// The core controller providing unlimited, continuous, offline speech-to-text.
class SttUnlimitedController {
  SttUnlimitedController({
    AudioRecorder? recorder,
  }) : _recorder = recorder ?? AudioRecorder();

  final AudioRecorder _recorder;
  final SttWorkerIsolate _worker = SttWorkerIsolate();

  StreamSubscription<Uint8List>? _recordSubscription;
  StreamSubscription<SttSegment>? _workerSubscription;
  StreamSubscription<String>? _errorSubscription;

  final StreamController<SttSegment> _resultController =
      StreamController<SttSegment>.broadcast();

  final StreamController<SttStatus> _statusController =
      StreamController<SttStatus>.broadcast();

  final StreamController<double> _volumeController =
      StreamController<double>.broadcast();

  SttStatus _status = SttStatus.idle;
  final List<SttSegment> _finalizedSegments = [];
  String _currentInterimText = '';

  /// Stream of recognized segments (both real-time interim tokens and finalized phrases).
  Stream<SttSegment> get onResult => _resultController.stream;

  /// Stream of current engine status.
  Stream<SttStatus> get onStatus => _statusController.stream;

  /// Stream of audio volume RMS levels (0.0 to 1.0) for visualizer feedback.
  Stream<double> get onVolume => _volumeController.stream;

  /// Current lifecycle status.
  SttStatus get status => _status;

  /// Whether the engine is currently listening and transcribing.
  bool get isListening => _status == SttStatus.listening;

  /// All finalized speech segments recorded in this session.
  List<SttSegment> get finalizedSegments => List.unmodifiable(_finalizedSegments);

  /// Current in-progress interim hypothesis text.
  String get currentInterimText => _currentInterimText;

  /// The complete accumulated transcript across all finalized sentences and active interim speech.
  String get fullTranscript {
    final buffer = StringBuffer();
    for (int i = 0; i < _finalizedSegments.length; i++) {
      if (i > 0) buffer.write(' ');
      buffer.write(_finalizedSegments[i].text);
    }
    if (_currentInterimText.isNotEmpty) {
      if (buffer.isNotEmpty) buffer.write(' ');
      buffer.write(_currentInterimText);
    }
    return buffer.toString();
  }

  /// Initializes the onnx model and spawns the background worker isolate.
  Future<void> initialize(SttModelConfig config) async {
    if (kIsWeb) {
      _setStatus(SttStatus.error);
      throw UnsupportedError(
        'stt_unlimited is not supported on web. It requires native C++ ONNX runtime and isolates.',
      );
    }
    _setStatus(SttStatus.initializing);

    if (!config.validateFiles()) {
      _setStatus(SttStatus.error);
      throw StateError(
        'Required model files do not exist on disk. Check tokensPath, encoderPath, etc.',
      );
    }

    // Cancel existing listeners if re-initializing
    await _workerSubscription?.cancel();
    await _errorSubscription?.cancel();

    _workerSubscription = _worker.segmentStream.listen(_onSegmentReceived);
    _errorSubscription = _worker.errorStream.listen((err) {
      _setStatus(SttStatus.error);
    });

    await _worker.initialize(config);
    _setStatus(SttStatus.idle);
  }

  /// Checks if microphone recording permission is granted.
  Future<bool> hasPermission() async {
    return _recorder.hasPermission();
  }

  /// Starts continuous, unlimited speech-to-text recording.
  ///
  /// Feeds 16kHz raw PCM audio chunks continuously to the Sherpa-ONNX background isolate.
  /// Utterance boundaries (silence pauses) automatically finalize phrases and reset stream buffers,
  /// guaranteeing flat memory usage and no time caps (can run indefinitely).
  ///
  /// [autoGain], [echoCancel], and [noiseSuppress] default to `false` so raw,
  /// undistorted PCM audio reaches the neural acoustic model. Enable them only if
  /// testing in far-field or noisy environments where OS DSP improves clarity.
  Future<void> startListening({
    bool autoRequestPermission = true,
    bool autoGain = false,
    bool echoCancel = false,
    bool noiseSuppress = false,
  }) async {
    if (_status == SttStatus.listening) return;

    if (!_worker.isInitialized) {
      throw StateError(
        'SttUnlimitedController must be initialized with a SttModelConfig before startListening()',
      );
    }

    if (autoRequestPermission) {
      final hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        _setStatus(SttStatus.error);
        throw StateError('Microphone permission not granted.');
      }
    }

    _setStatus(SttStatus.listening);

    final recordConfig = RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      autoGain: autoGain,
      echoCancel: echoCancel,
      noiseSuppress: noiseSuppress,
    );

    final audioStream = await _recorder.startStream(recordConfig);

    await _recordSubscription?.cancel();
    _recordSubscription = audioStream.listen(
      (pcmBytes) {
        if (_status != SttStatus.listening) return;

        // Convert 16-bit PCM bytes to normalized float32 samples [-1.0, 1.0]
        final samples = AudioProcessor.pcm16BytesToFloat32(pcmBytes);
        if (samples.isEmpty) return;

        // Emit RMS volume for UI meter
        final rms = AudioProcessor.calculateRms(samples);
        _volumeController.add(rms);

        // Stream audio chunk into background isolate
        _worker.sendAudioChunk(samples);
      },
      onError: (Object error) {
        _setStatus(SttStatus.error);
      },
      cancelOnError: false,
    );
  }

  /// Temporarily pauses audio capture.
  Future<void> pause() async {
    if (_status != SttStatus.listening) return;
    await _recorder.pause();
    await _worker.flushAndFinalize();
    _setStatus(SttStatus.paused);
  }

  /// Resumes recording and transcribing.
  Future<void> resume() async {
    if (_status != SttStatus.paused) return;
    await _recorder.resume();
    _setStatus(SttStatus.listening);
  }

  /// Stops recording, flushes any trailing speech, and returns the accumulated [fullTranscript].
  Future<String> stopListening() async {
    if (_status == SttStatus.idle || _status == SttStatus.stopped) {
      return fullTranscript;
    }

    await _recordSubscription?.cancel();
    _recordSubscription = null;

    await _recorder.stop();
    await _worker.flushAndFinalize();

    _setStatus(SttStatus.stopped);
    return fullTranscript;
  }

  /// Clears previously accumulated transcripts and resets session state.
  void clearTranscript() {
    _finalizedSegments.clear();
    _currentInterimText = '';
    _worker.resetStream();
  }

  bool _isDisposed = false;

  /// Whether this controller instance has been disposed.
  bool get isDisposed => _isDisposed;

  /// Releases all recorder, worker, and native C++ resources.
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;

    await stopListening();
    await _recordSubscription?.cancel();
    await _workerSubscription?.cancel();
    await _errorSubscription?.cancel();
    await _worker.dispose();
    await _recorder.dispose();

    await _resultController.close();
    await _statusController.close();
    await _volumeController.close();
  }

  void _onSegmentReceived(SttSegment segment) {
    if (segment.isFinal) {
      _finalizedSegments.add(segment);
      _currentInterimText = '';
    } else {
      _currentInterimText = segment.text;
    }
    _resultController.add(segment);
  }

  void _setStatus(SttStatus newStatus) {
    if (_status != newStatus) {
      _status = newStatus;
      _statusController.add(_status);
    }
  }
}
