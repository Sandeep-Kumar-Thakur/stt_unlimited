/// A production-ready, on-device streaming speech-to-text library for Flutter
/// powered by Sherpa-ONNX, offering unlimited continuous recording without the
/// 30-second OS timeouts.
library;

export 'src/audio_processor.dart';
export 'src/stt_model_config.dart';
export 'src/stt_model_manager.dart';
export 'src/stt_result.dart';
export 'src/stt_unlimited_controller.dart';

import 'src/stt_unlimited_controller.dart';

/// Top-level convenient singleton/factory for quick access to [SttUnlimitedController].
class SttUnlimited {
  SttUnlimited._();

  static SttUnlimitedController? _instance;

  /// Default singleton instance of [SttUnlimitedController].
  ///
  /// If the existing singleton instance was previously disposed,
  /// this automatically creates a fresh, active instance.
  static SttUnlimitedController get instance {
    if (_instance == null || _instance!.isDisposed) {
      _instance = SttUnlimitedController();
    }
    return _instance!;
  }

  /// Creates a new independent instance of [SttUnlimitedController].
  static SttUnlimitedController createInstance() => SttUnlimitedController();

  /// Safely stops, disposes, and resets the singleton instance.
  static Future<void> reset() async {
    await _instance?.dispose();
    _instance = null;
  }
}
