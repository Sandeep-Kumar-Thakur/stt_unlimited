# stt_unlimited

A high-performance, on-device streaming speech-to-text (STT) library for Flutter powered by **Sherpa-ONNX** (Next-gen Kaldi) and **record**.

Overcomes the **30-second / 1-minute hard timeout limit** imposed by standard mobile operating system speech recognition APIs (`SpeechRecognizer` on Android and `SFSpeechRecognizer` on iOS).

---

## Why Most STT Packages Fail After 30 Seconds

- **Android's `SpeechRecognizer`:** Delegates to Google Speech Services / Google App. It enforces aggressive silence timeouts and hard session caps (typically 20–30 seconds), terminating with `ERROR_SPEECH_TIMEOUT` or `ERROR_NO_MATCH`.
- **iOS's `SFSpeechRecognizer`:** Imposes a strict 1-minute ceiling per recognition task and frequently halts on natural pauses, audio interruptions, or server quota limits.
- **How `stt_unlimited` Solves This:** `stt_unlimited` runs **100% on-device** using Sherpa-ONNX neural acoustic models. Raw 16kHz PCM audio is continuously streamed into a dedicated background Dart Isolate. Built-in endpoint detection automatically resets utterance buffers upon natural speech pauses without stopping the microphone recording session, enabling **continuous speech recognition for hours with zero timeouts and flat memory usage**.

---

## Features

- ⏱️ **Unlimited Continuous STT:** Transcribe continuously for minutes or hours with zero timeouts or session drops.
- 📦 **Bundled & On-Demand Models:** Pre-bundles the **English** model inside package assets for zero-setup execution. Large Indic models (**Hindi** & **Punjabi**) are supported as optional on-demand downloads via `SttModelManager` to keep app sizes lean and comply with GitHub's 100 MB file limit.
- ⚡ **Zero UI Jank:** Native C++ FFI inference runs inside a dedicated background Dart Isolate (`SttWorkerIsolate`), keeping the UI at 60/120 FPS.
- 🎙️ **Microphone Stream Powered by `record`:** Clean 16kHz 16-bit PCM streaming with hardware auto-gain, echo cancellation, and noise suppression.
- 📶 **100% Offline & Private:** Zero network calls or cloud costs; audio never leaves the device.
- 📊 **Real-Time Visualizer RMS:** Emits live normalized audio volume levels (0.0 to 1.0) for UI sound wave meters.
- 🎛️ **Customizable Endpointing:** Fine-tune trailing silence duration rules to control sentence finalization.

---

## Supported Platforms

| Platform | Supported | Notes |
| :--- | :---: | :--- |
| **Android** | ✅ | Native ARM64, ARMv7, x86_64 via Sherpa-ONNX C++ FFI & background Isolate |
| **iOS** | ✅ | Native ARM64 via Sherpa-ONNX C++ FFI & background Isolate |
| **Windows** | ✅ | Native x64 / ARM64 Desktop |
| **macOS** | ✅ | Native ARM64 (Apple Silicon) / x64 |
| **Linux** | ✅ | Native x64 |
| **Web** | ❌ | **Not supported**. Web browsers do not support local POSIX file systems (`path_provider`), Dart background isolates with C++ FFI bindings, or on-device streaming Sherpa-ONNX. |

---

## Models & Language Support

| Language | Distribution | Architecture | Files / Size |
| :--- | :--- | :--- | :--- |
| **English** (`SttLanguage.english`) | **Bundled in Assets** (Zero-setup) | Streaming Zipformer (`chunk-16-left-128`, int8) | `tokens.txt`, `encoder.int8.onnx`, `decoder.int8.onnx`, `joiner.int8.onnx` (~73 MB total) |
| **Hindi** (`SttLanguage.hindi`) | **Optional On-Demand** (Downloadable) | Indic Conformer (NeMo CTC, int8) | `tokens.txt`, `model.int8.onnx` (~131 MB) |
| **Punjabi** (`SttLanguage.punjabi`) | **Optional On-Demand** (Downloadable) | Indic Conformer Gurmukhi (NeMo CTC, int8) | `tokens.txt`, `model.int8.onnx` (~188 MB) |

> [!NOTE]
> Hindi and Punjabi models exceed GitHub's 100 MB single-file limit and would bloat package download sizes if bundled directly. They are configured as **optional on-demand downloads** that can be cached on first use with progress callbacks.

---

## Platform Permissions Setup

### Android (`android/app/src/main/AndroidManifest.xml`)

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <!-- Required: Microphone access -->
    <uses-permission android:name="android.permission.RECORD_AUDIO" />
    
    <!-- Optional: If you want speech recognition to continue when screen is locked/backgrounded -->
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE" />
</manifest>
```

### iOS (`ios/Runner/Info.plist`)

```xml
<key>NSMicrophoneUsageDescription</key>
<string>This app requires microphone access for continuous speech-to-text transcription.</string>
```

---

## Getting Started

### 1. English (Bundled Package Assets - Zero-Setup)

The English model is pre-packaged. Call `SttModelConfig.fromPackageAssets` to automatically unpack and initialize:

```dart
import 'package:stt_unlimited/stt_unlimited.dart';

final config = await SttModelConfig.fromPackageAssets(
  language: SttLanguage.english,
);

final stt = SttUnlimited.instance;
await stt.initialize(config);
```

### 2. Hindi & Punjabi (Optional On-Demand Download)

Use `SttModelConfig.loadOrDownload` to automatically download and cache the model on first launch, or retrieve it from cache on subsequent launches:

```dart
// Automatically downloads on first run (with live progress) or loads from local cache:
final config = await SttModelConfig.loadOrDownload(
  language: SttLanguage.hindi, // or SttLanguage.punjabi
  onProgress: (progress, currentFile) {
    print('Downloading $currentFile: ${(progress * 100).toStringAsFixed(1)}%');
  },
);

final stt = SttUnlimited.instance;
await stt.initialize(config);
```

You can also manually check or download via `SttModelManager`:
```dart
final isDownloaded = await SttModelManager.isPresetDownloaded(SttLanguage.hindi);
if (!isDownloaded) {
  await SttModelManager.downloadPreset(
    language: SttLanguage.hindi,
    onProgress: (p, f) => print('Download progress: $p'),
  );
}
```

### 3. Custom App Assets (Optional)

If you wish to provide your own custom trained ONNX models:

```dart
final config = await SttModelConfig.fromAssets(
  tokensAsset: 'assets/custom/tokens.txt',
  encoderAsset: 'assets/custom/encoder.onnx',
  decoderAsset: 'assets/custom/decoder.onnx',
  joinerAsset: 'assets/custom/joiner.onnx',
  language: SttLanguage.custom,
);
```

---

## Full Usage Example

```dart
import 'package:flutter/material.dart';
import 'package:stt_unlimited/stt_unlimited.dart';

void main() {
  runApp(const MaterialApp(home: SpeechScreen()));
}

class SpeechScreen extends StatefulWidget {
  const SpeechScreen({super.key});

  @override
  State<SpeechScreen> createState() => _SpeechScreenState();
}

class _SpeechScreenState extends State<SpeechScreen> {
  final _stt = SttUnlimited.instance;
  String _transcript = '';
  double _volume = 0.0;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    _initEngine();
  }

  Future<void> _initEngine() async {
    // 1. Load model directly from bundled package assets
    final config = await SttModelConfig.fromPackageAssets(
      language: SttLanguage.english, // or SttLanguage.hindi / SttLanguage.punjabi
    );

    // 2. Initialize engine and spawn background isolate
    await _stt.initialize(config);

    // 3. Listen to live recognition stream
    _stt.onResult.listen((segment) {
      setState(() {
        _transcript = _stt.fullTranscript;
      });
      if (segment.isFinal) {
        print('Finalized sentence: ${segment.text}');
      } else {
        print('Live interim: ${segment.text}');
      }
    });

    // 4. Listen to live microphone RMS volume for audio meters
    _stt.onVolume.listen((vol) {
      setState(() => _volume = vol);
    });

    setState(() => _isInitialized = true);
  }

  Future<void> _toggleListening() async {
    if (_stt.isListening) {
      final fullText = await _stt.stopListening();
      print('Recognition session finished: $fullText');
    } else {
      await _stt.startListening();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _stt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Unlimited Speech to Text')),
      body: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          children: [
            // Volume wave bar
            LinearProgressIndicator(value: _volume),
            const SizedBox(height: 20),

            // Live transcript view
            Expanded(
              child: SingleChildScrollView(
                child: Text(
                  _transcript.isEmpty ? 'Tap microphone and start speaking...' : _transcript,
                  style: const TextStyle(fontSize: 18, height: 1.5),
                ),
              ),
            ),

            // Controls
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Clear Transcript',
                  onPressed: () {
                    _stt.clearTranscript();
                    setState(() => _transcript = '');
                  },
                ),
                FloatingActionButton(
                  onPressed: _isInitialized ? _toggleListening : null,
                  child: Icon(_stt.isListening ? Icons.mic_off : Icons.mic),
                ),
                IconButton(
                  icon: Icon(_stt.status == SttStatus.paused ? Icons.play_arrow : Icons.pause),
                  tooltip: _stt.status == SttStatus.paused ? 'Resume' : 'Pause',
                  onPressed: _stt.isListening
                      ? () async {
                          await _stt.pause();
                          setState(() {});
                        }
                      : _stt.status == SttStatus.paused
                          ? () async {
                              await _stt.resume();
                              setState(() {});
                            }
                          : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
```

---

## API Reference

### `SttUnlimited`
| Property / Method | Description |
| :--- | :--- |
| `SttUnlimited.instance` | Default singleton instance of `SttUnlimitedController`. Automatically re-creates if previously disposed. |
| `initialize(SttModelConfig)` | Spawns background worker isolate and loads the ONNX acoustic model. |
| `startListening({autoRequestPermission, autoGain, echoCancel, noiseSuppress})` | Starts continuous 16kHz PCM capture and streaming ASR (hardware DSP flags default to `false` for raw PCM clarity). |
| `pause()` / `resume()` | Temporarily pauses or resumes mic capture. |
| `stopListening()` | Stops recording, flushes trailing speech, and returns the full transcript. |
| `clearTranscript()` | Resets the cumulative transcript and active stream state. |
| `fullTranscript` | String containing all finalized sentences and active interim speech. |
| `onResult` | `Stream<SttSegment>` emitting both live partial tokens and finalized sentences. |
| `onVolume` | `Stream<double>` emitting RMS normalized audio volume (0.0 to 1.0). |
| `onStatus` | `Stream<SttStatus>` emitting lifecycle state changes. |

### `SttSegment`
| Property | Type | Description |
| :--- | :--- | :--- |
| `text` | `String` | The recognized text hypothesis. |
| `isFinal` | `bool` | `true` if utterance reached an endpoint (sentence completed), `false` if interim. |
| `tokens` | `List<String>` | Acoustic model sub-word tokens. |
| `timestamps` | `List<double>` | Timestamps for tokens (if provided by model). |
| `timestamp` | `DateTime` | Generation timestamp. |

### `SttEndpointConfig`
| Parameter | Default | Description |
| :--- | :--- | :--- |
| `enableEndpoint` | `true` | Enables automatic utterance boundary detection. |
| `rule1MinTrailingSilence` | `2.4s` | Silence duration required to finalize after a short utterance. |
| `rule2MinTrailingSilence` | `1.6s` | Silence duration required to finalize after a longer utterance. |
| `rule3MinUtteranceLength` | `20.0s` | Maximum utterance duration before forcing segment finalization. |

---

## Continuous Session Architecture

```
[ AudioRecorder (record) ]
            │ (16kHz PCM chunks)
[ AudioProcessor ] ──► Normalized Float32 [-1.0, 1.0] + RMS volume
            │
[ SttWorkerIsolate (Background Dart Isolate) ] ──► Zero UI jank
            │ (stream.acceptWaveform)
[ Sherpa-ONNX OnlineRecognizer ]
            │ (recognizer.decode)
    ┌───────┴──────────────────────────────┐
    │ Check Endpoint (Utterance Boundary)  │
    └───────┬──────────────────────────────┘
            ├─► Emits Finalized Segment (isFinal = true)
            └─► recognizer.reset(stream)  ──► Constant O(1) Memory, No Time Limit
```

---

## License

MIT License
