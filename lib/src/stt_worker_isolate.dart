import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'stt_model_config.dart';
import 'stt_result.dart';

/// Messages sent from Main Isolate to Worker Isolate
abstract class _WorkerCommand {}

class _InitCommand extends _WorkerCommand {
  _InitCommand(this.config);
  final SttModelConfig config;
}

class _AudioChunkCommand extends _WorkerCommand {
  _AudioChunkCommand(this.samples);
  final Float32List samples;
}

class _FlushAndFinalizeCommand extends _WorkerCommand {}

class _ResetStreamCommand extends _WorkerCommand {}

class _DisposeCommand extends _WorkerCommand {}

/// Messages sent from Worker Isolate to Main Isolate
abstract class _WorkerEvent {}

class _ReadyEvent extends _WorkerEvent {}

class _FlushedEvent extends _WorkerEvent {}

class _DisposedEvent extends _WorkerEvent {}

class _ErrorEvent extends _WorkerEvent {
  _ErrorEvent(this.message, [this.stackTrace]);
  final String message;
  final String? stackTrace;
}

class _SegmentEvent extends _WorkerEvent {
  _SegmentEvent({
    required this.text,
    required this.isFinal,
    required this.tokens,
    required this.timestamps,
  });

  final String text;
  final bool isFinal;
  final List<String> tokens;
  final List<double> timestamps;
}

/// Dedicated background isolate manager to run Sherpa-ONNX onnx runtime inference
/// without causing UI thread jank.
class SttWorkerIsolate {
  Isolate? _isolate;
  SendPort? _workerSendPort;
  ReceivePort? _receivePort;
  StreamSubscription? _subscription;

  Completer<void>? _flushCompleter;
  Completer<void>? _disposeCompleter;

  final StreamController<SttSegment> _segmentController =
      StreamController<SttSegment>.broadcast();

  final StreamController<String> _errorController =
      StreamController<String>.broadcast();

  bool _isInitialized = false;

  /// Stream of recognized speech segments from the worker isolate.
  Stream<SttSegment> get segmentStream => _segmentController.stream;

  /// Stream of worker errors.
  Stream<String> get errorStream => _errorController.stream;

  bool get isInitialized => _isInitialized;

  /// Starts the background isolate and initializes the native Sherpa-ONNX recognizer.
  Future<void> initialize(SttModelConfig config) async {
    if (_isInitialized) {
      await dispose();
    }

    final initCompleter = Completer<void>();
    _receivePort = ReceivePort();

    _subscription = _receivePort!.listen((dynamic message) {
      if (message is SendPort) {
        _workerSendPort = message;
        _workerSendPort!.send(_InitCommand(config));
      } else if (message is _ReadyEvent) {
        _isInitialized = true;
        if (!initCompleter.isCompleted) {
          initCompleter.complete();
        }
      } else if (message is _SegmentEvent) {
        _segmentController.add(
          SttSegment(
            text: message.text,
            isFinal: message.isFinal,
            tokens: message.tokens,
            timestamps: message.timestamps,
          ),
        );
      } else if (message is _FlushedEvent) {
        if (_flushCompleter != null && !_flushCompleter!.isCompleted) {
          _flushCompleter!.complete();
        }
      } else if (message is _DisposedEvent) {
        if (_disposeCompleter != null && !_disposeCompleter!.isCompleted) {
          _disposeCompleter!.complete();
        }
      } else if (message is _ErrorEvent) {
        _errorController.add(message.message);
        if (!initCompleter.isCompleted) {
          initCompleter.completeError(Exception(message.message));
        }
      }
    });

    _isolate = await Isolate.spawn(
      _isolateEntryPoint,
      _receivePort!.sendPort,
      debugName: 'SttUnlimitedWorkerIsolate',
    );

    return initCompleter.future;
  }

  /// Feeds a chunk of normalized 16kHz float32 audio samples to the background worker.
  void sendAudioChunk(Float32List samples) {
    if (!_isInitialized || _workerSendPort == null) return;
    _workerSendPort!.send(_AudioChunkCommand(samples));
  }

  /// Flushes any pending audio in the stream and forces finalization (e.g. on stop/pause).
  ///
  /// Awaits until the isolate has finished decoding trailing audio and emitted the final segment.
  Future<void> flushAndFinalize() async {
    if (!_isInitialized || _workerSendPort == null) return;
    _flushCompleter = Completer<void>();
    _workerSendPort!.send(_FlushAndFinalizeCommand());
    try {
      await _flushCompleter!.future.timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      // Gracefully continue on timeout to prevent deadlock
    } finally {
      _flushCompleter = null;
    }
  }

  /// Manually resets the current recognizer stream.
  void resetStream() {
    if (!_isInitialized || _workerSendPort == null) return;
    _workerSendPort!.send(_ResetStreamCommand());
  }

  /// Shuts down the isolate and cleans up native resources.
  Future<void> dispose() async {
    _isInitialized = false;
    if (_workerSendPort != null) {
      _disposeCompleter = Completer<void>();
      _workerSendPort!.send(_DisposeCommand());
      try {
        await _disposeCompleter!.future.timeout(const Duration(milliseconds: 500));
      } catch (_) {
        // Fallback: kill if worker isolate does not exit within timeout
        _isolate?.kill(priority: Isolate.immediate);
      } finally {
        _disposeCompleter = null;
      }
    }
    await _subscription?.cancel();
    _subscription = null;
    _receivePort?.close();
    _receivePort = null;
    _isolate = null;
    _workerSendPort = null;
  }

  // --- Background Isolate Entry Point ---
  static void _isolateEntryPoint(SendPort mainSendPort) {
    final isolateReceivePort = ReceivePort();
    mainSendPort.send(isolateReceivePort.sendPort);

    sherpa.OnlineRecognizer? recognizer;
    sherpa.OnlineStream? stream;
    SttModelConfig? currentConfig;
    String lastPartialText = '';

    // Initialize native bindings in this isolate
    sherpa.initBindings();

    isolateReceivePort.listen((dynamic message) {
      try {
        if (message is _InitCommand) {
          currentConfig = message.config;

          // Build Sherpa-ONNX model config based on architecture
          final sherpa.OnlineModelConfig modelConfig;
          if (currentConfig!.modelPath.isNotEmpty) {
            // Single model (Zipformer2 CTC or NeMo CTC)
            final isNemo = currentConfig!.modelType == 'nemo_ctc';
            modelConfig = sherpa.OnlineModelConfig(
              zipformer2Ctc: isNemo
                  ? const sherpa.OnlineZipformer2CtcModelConfig()
                  : sherpa.OnlineZipformer2CtcModelConfig(
                      model: currentConfig!.modelPath,
                    ),
              nemoCtc: isNemo
                  ? sherpa.OnlineNemoCtcModelConfig(
                      model: currentConfig!.modelPath,
                    )
                  : const sherpa.OnlineNemoCtcModelConfig(),
              tokens: currentConfig!.tokensPath,
              numThreads: currentConfig!.numThreads,
              provider: currentConfig!.provider,
              modelType: currentConfig!.modelType,
              debug: false,
            );
          } else {
            // Transducer (encoder, decoder, joiner)
            modelConfig = sherpa.OnlineModelConfig(
              transducer: sherpa.OnlineTransducerModelConfig(
                encoder: currentConfig!.encoderPath,
                decoder: currentConfig!.decoderPath,
                joiner: currentConfig!.joinerPath,
              ),
              tokens: currentConfig!.tokensPath,
              numThreads: currentConfig!.numThreads,
              provider: currentConfig!.provider,
              modelType: currentConfig!.modelType,
              debug: false,
            );
          }

          final ep = currentConfig!.endpoint;
          final decodingMethod = currentConfig!.modelPath.isNotEmpty
              ? 'greedy_search'
              : currentConfig!.decodingMethod;
          final recognizerConfig = sherpa.OnlineRecognizerConfig(
            feat: sherpa.FeatureConfig(
              sampleRate: currentConfig!.sampleRate,
              featureDim: currentConfig!.featureDim,
            ),
            model: modelConfig,
            decodingMethod: decodingMethod,
            maxActivePaths: currentConfig!.maxActivePaths,
            enableEndpoint: ep.enableEndpoint,
            rule1MinTrailingSilence: ep.rule1MinTrailingSilence,
            rule2MinTrailingSilence: ep.rule2MinTrailingSilence,
            rule3MinUtteranceLength: ep.rule3MinUtteranceLength,
          );

          recognizer = sherpa.OnlineRecognizer(recognizerConfig);
          stream = recognizer!.createStream();
          lastPartialText = '';

          mainSendPort.send(_ReadyEvent());
        } else if (message is _AudioChunkCommand) {
          if (recognizer == null || stream == null || currentConfig == null) {
            return;
          }

          // 1. Accept waveform chunk
          stream!.acceptWaveform(
            samples: message.samples,
            sampleRate: currentConfig!.sampleRate,
          );

          // 2. Decode while ready
          while (recognizer!.isReady(stream!)) {
            recognizer!.decode(stream!);
          }

          // 3. Check for endpoint (utterance boundary)
          final isEndpoint = recognizer!.isEndpoint(stream!);
          final res = recognizer!.getResult(stream!);
          final trimmedText = res.text.trim();

          if (isEndpoint) {
            if (trimmedText.isNotEmpty) {
              mainSendPort.send(
                _SegmentEvent(
                  text: trimmedText,
                  isFinal: true,
                  tokens: res.tokens,
                  timestamps: res.timestamps,
                ),
              );
            }
            // Reset the stream to start a fresh utterance segment.
            // This is the core mechanism that prevents memory leak and timeout caps!
            recognizer!.reset(stream!);
            lastPartialText = '';
          } else {
            // Partial interim hypothesis
            if (trimmedText.isNotEmpty && trimmedText != lastPartialText) {
              lastPartialText = trimmedText;
              mainSendPort.send(
                _SegmentEvent(
                  text: trimmedText,
                  isFinal: false,
                  tokens: res.tokens,
                  timestamps: res.timestamps,
                ),
              );
            }
          }
        } else if (message is _FlushAndFinalizeCommand) {
          if (recognizer != null && stream != null) {
            stream!.inputFinished();
            while (recognizer!.isReady(stream!)) {
              recognizer!.decode(stream!);
            }
            final res = recognizer!.getResult(stream!);
            final trimmedText = res.text.trim();
            if (trimmedText.isNotEmpty) {
              mainSendPort.send(
                _SegmentEvent(
                  text: trimmedText,
                  isFinal: true,
                  tokens: res.tokens,
                  timestamps: res.timestamps,
                ),
              );
            }
            // Re-create a pristine stream for subsequent recognition sessions
            stream!.free();
            stream = recognizer!.createStream();
            lastPartialText = '';
          }
          mainSendPort.send(_FlushedEvent());
        } else if (message is _ResetStreamCommand) {
          if (recognizer != null && stream != null) {
            stream!.free();
            stream = recognizer!.createStream();
            lastPartialText = '';
          }
        } else if (message is _DisposeCommand) {
          stream?.free();
          stream = null;
          recognizer?.free();
          recognizer = null;
          isolateReceivePort.close();
          mainSendPort.send(_DisposedEvent());
        }
      } catch (e, st) {
        mainSendPort.send(_ErrorEvent(e.toString(), st.toString()));
      }
    });
  }
}
