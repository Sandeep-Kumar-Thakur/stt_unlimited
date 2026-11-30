## 0.0.1

* Initial release of `stt_unlimited`.
* Unlimited continuous offline speech-to-text without mobile OS timeouts.
* Dedicated background Dart worker isolate (`SttWorkerIsolate`) for 60/120 FPS zero UI jank.
* Pre-bundled quantized English streaming Zipformer model in package assets (~43 MB total).
* Support for optional on-demand downloadable Indic models (Hindi, Punjabi) via `SttModelManager`.
* Real-time microphone RMS volume visualizer stream.
* Configurable endpointing silence duration rules.
