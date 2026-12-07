import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'stt_model_manager.dart';

/// Supported primary languages for pre-configured models.
enum SttLanguage {
  english,
  hindi,
  punjabi,
  custom,
}

/// Endpointing configuration to detect silence pauses and reset segments for unlimited STT.
class SttEndpointConfig {
  const SttEndpointConfig({
    this.enableEndpoint = true,
    this.rule1MinTrailingSilence = 2.4,
    this.rule2MinTrailingSilence = 1.6,
    this.rule3MinUtteranceLength = 20.0,
  });

  /// Whether endpoint detection is enabled. When true, pauses in speech
  /// finalize the current utterance and automatically reset the stream.
  final bool enableEndpoint;

  /// Silence duration (seconds) required to finalize after a short utterance.
  final double rule1MinTrailingSilence;

  /// Silence duration (seconds) required to finalize after a longer utterance.
  final double rule2MinTrailingSilence;

  /// Maximum utterance length (seconds) before forcing a segment finalization.
  final double rule3MinUtteranceLength;

  Map<String, dynamic> toJson() => {
        'enableEndpoint': enableEndpoint,
        'rule1MinTrailingSilence': rule1MinTrailingSilence,
        'rule2MinTrailingSilence': rule2MinTrailingSilence,
        'rule3MinUtteranceLength': rule3MinUtteranceLength,
      };

  factory SttEndpointConfig.fromJson(Map<String, dynamic> json) =>
      SttEndpointConfig(
        enableEndpoint: json['enableEndpoint'] as bool? ?? true,
        rule1MinTrailingSilence:
            (json['rule1MinTrailingSilence'] as num?)?.toDouble() ?? 2.4,
        rule2MinTrailingSilence:
            (json['rule2MinTrailingSilence'] as num?)?.toDouble() ?? 1.6,
        rule3MinUtteranceLength:
            (json['rule3MinUtteranceLength'] as num?)?.toDouble() ?? 20.0,
      );
}

/// Configuration defining the onnx model files needed for local streaming inference.
class SttModelConfig {
  const SttModelConfig({
    required this.tokensPath,
    this.encoderPath = '',
    this.decoderPath = '',
    this.joinerPath = '',
    this.modelPath = '',
    this.modelType = 'zipformer2',
    this.language = SttLanguage.custom,
    this.numThreads = 2,
    this.provider = 'cpu',
    this.sampleRate = 16000,
    this.featureDim = 80,
    this.decodingMethod = 'modified_beam_search',
    this.maxActivePaths = 4,
    this.endpoint = const SttEndpointConfig(),
  });

  /// Absolute file system path to the tokens.txt file.
  final String tokensPath;

  /// Transducer/Zipformer encoder file path.
  final String encoderPath;

  /// Transducer/Zipformer decoder file path.
  final String decoderPath;

  /// Transducer/Zipformer joiner file path.
  final String joinerPath;

  /// Single model file path (used for Zipformer2 CTC or NeMo CTC).
  final String modelPath;

  /// Architecture type (e.g. 'zipformer2', 'transducer', 'nemo_ctc').
  final String modelType;

  /// Target language.
  final SttLanguage language;

  /// Number of CPU inference threads (typically 1 or 2 on mobile to balance speed & battery).
  final int numThreads;

  /// Hardware execution provider ('cpu' is standard and stable across all devices).
  final String provider;

  /// Expected audio sample rate in Hz (Sherpa-ONNX standard is 16000).
  final int sampleRate;

  /// Acoustic feature dimension (usually 80 for fbank).
  final int featureDim;

  /// Decoding algorithm for transducer models ('modified_beam_search' or 'greedy_search').
  final String decodingMethod;

  /// Beam width used when [decodingMethod] is `'modified_beam_search'`.
  final int maxActivePaths;

  /// Endpointing rules for continuous speech.
  final SttEndpointConfig endpoint;

  /// Verifies that all required files exist on disk.
  bool validateFiles() {
    if (!File(tokensPath).existsSync()) return false;
    if (encoderPath.isNotEmpty && !File(encoderPath).existsSync()) return false;
    if (decoderPath.isNotEmpty && !File(decoderPath).existsSync()) return false;
    if (joinerPath.isNotEmpty && !File(joinerPath).existsSync()) return false;
    if (modelPath.isNotEmpty && !File(modelPath).existsSync()) return false;
    return true;
  }

  /// Automatically loads and extracts models bundled inside the package assets
  /// for [language] (English, Hindi, Punjabi) to device storage for native inference.
  static Future<SttModelConfig> fromPackageAssets({
    required SttLanguage language,
    int numThreads = 2,
    String decodingMethod = 'modified_beam_search',
    int maxActivePaths = 4,
    SttEndpointConfig endpoint = const SttEndpointConfig(),
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'stt_unlimited is designed for native platforms (Android, iOS, Windows, macOS, Linux). '
        'Web is not supported because sherpa_onnx streaming ASR and native file system storage are not available in the browser.',
      );
    }
    switch (language) {
      case SttLanguage.english:
        return fromAssets(
          tokensAsset: 'assets/models/en/tokens.txt',
          encoderAsset: 'assets/models/en/encoder.int8.onnx',
          decoderAsset: 'assets/models/en/decoder.int8.onnx',
          joinerAsset: 'assets/models/en/joiner.int8.onnx',
          modelType: 'zipformer2',
          language: SttLanguage.english,
          numThreads: numThreads,
          decodingMethod: decodingMethod,
          maxActivePaths: maxActivePaths,
          endpoint: endpoint,
        );
      case SttLanguage.hindi:
      case SttLanguage.punjabi:
        final langName = language == SttLanguage.hindi ? 'Hindi' : 'Punjabi';
        final isCached = await SttModelManager.isPresetDownloaded(language);
        if (isCached) {
          return SttModelManager.getLocalPresetConfig(
            language,
            numThreads: numThreads,
            endpoint: endpoint,
          );
        }
        throw StateError(
          '$langName model is an optional on-demand model and is not pre-bundled in package assets '
          'to keep package download sizes small and comply with GitHub file size limits (>100MB).\n'
          'To use $langName speech-to-text, download it before first use:\n'
          '  await SttModelManager.downloadPreset(language: SttLanguage.${language.name});\n'
          'or automatically load/download using:\n'
          '  await SttModelConfig.loadOrDownload(language: SttLanguage.${language.name});',
        );
      case SttLanguage.custom:
        throw ArgumentError(
          'For SttLanguage.custom, use SttModelConfig.fromAssets(...) and specify exact asset paths.',
        );
    }
  }

  /// Automatically loads the model from package assets (English) or from local cache / downloads on demand (Hindi, Punjabi).
  static Future<SttModelConfig> loadOrDownload({
    required SttLanguage language,
    void Function(double progress, String currentFile)? onProgress,
    int numThreads = 2,
    String decodingMethod = 'modified_beam_search',
    int maxActivePaths = 4,
    SttEndpointConfig endpoint = const SttEndpointConfig(),
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'stt_unlimited is designed for native platforms (Android, iOS, Windows, macOS, Linux). '
        'Web is not supported because sherpa_onnx streaming ASR and native file system storage are not available in the browser.',
      );
    }
    if (language == SttLanguage.english) {
      return fromPackageAssets(
        language: language,
        numThreads: numThreads,
        decodingMethod: decodingMethod,
        maxActivePaths: maxActivePaths,
        endpoint: endpoint,
      );
    }
    if (await SttModelManager.isPresetDownloaded(language)) {
      return SttModelManager.getLocalPresetConfig(
        language,
        numThreads: numThreads,
        endpoint: endpoint,
      );
    }
    return SttModelManager.downloadPreset(
      language: language,
      onProgress: onProgress,
      numThreads: numThreads,
      endpoint: endpoint,
    );
  }

  /// Helper to unpack Flutter asset files to the app's local document directory
  /// so that native C++ ONNX runtime can access them via direct file paths.
  static Future<SttModelConfig> fromAssets({
    required String tokensAsset,
    String? encoderAsset,
    String? decoderAsset,
    String? joinerAsset,
    String? modelAsset,
    String modelType = 'zipformer2',
    SttLanguage language = SttLanguage.custom,
    int numThreads = 2,
    String decodingMethod = 'modified_beam_search',
    int maxActivePaths = 4,
    SttEndpointConfig endpoint = const SttEndpointConfig(),
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
        'stt_unlimited is designed for native platforms (Android, iOS, Windows, macOS, Linux). '
        'Web is not supported because sherpa_onnx streaming ASR and native file system storage are not available in the browser.',
      );
    }
    final docDir = await getApplicationDocumentsDirectory();
    final targetDir = Directory(p.join(docDir.path, 'sherpa_models', language.name));
    if (!targetDir.existsSync()) {
      await targetDir.create(recursive: true);
    }

    Future<String> copyAsset(String assetPath) async {
      final fileName = p.basename(assetPath);
      final destFile = File(p.join(targetDir.path, fileName));

      ByteData byteData;
      final packagePath = 'packages/stt_unlimited/$assetPath';
      try {
        byteData = await rootBundle.load(packagePath);
      } catch (_) {
        byteData = await rootBundle.load(assetPath);
      }

      if (!destFile.existsSync() || destFile.lengthSync() != byteData.lengthInBytes) {
        await destFile.writeAsBytes(
          byteData.buffer.asUint8List(byteData.offsetInBytes, byteData.lengthInBytes),
          flush: true,
        );
      }
      return destFile.path;
    }

    final localTokens = await copyAsset(tokensAsset);
    final localEncoder = encoderAsset != null ? await copyAsset(encoderAsset) : '';
    final localDecoder = decoderAsset != null ? await copyAsset(decoderAsset) : '';
    final localJoiner = joinerAsset != null ? await copyAsset(joinerAsset) : '';
    final localModel = modelAsset != null ? await copyAsset(modelAsset) : '';

    return SttModelConfig(
      tokensPath: localTokens,
      encoderPath: localEncoder,
      decoderPath: localDecoder,
      joinerPath: localJoiner,
      modelPath: localModel,
      modelType: modelType,
      language: language,
      numThreads: numThreads,
      decodingMethod: decodingMethod,
      maxActivePaths: maxActivePaths,
      endpoint: endpoint,
    );
  }

  Map<String, dynamic> toJson() => {
        'tokensPath': tokensPath,
        'encoderPath': encoderPath,
        'decoderPath': decoderPath,
        'joinerPath': joinerPath,
        'modelPath': modelPath,
        'modelType': modelType,
        'language': language.name,
        'numThreads': numThreads,
        'provider': provider,
        'sampleRate': sampleRate,
        'featureDim': featureDim,
        'decodingMethod': decodingMethod,
        'maxActivePaths': maxActivePaths,
        'endpoint': endpoint.toJson(),
      };

  factory SttModelConfig.fromJson(Map<String, dynamic> json) => SttModelConfig(
        tokensPath: json['tokensPath'] as String,
        encoderPath: json['encoderPath'] as String? ?? '',
        decoderPath: json['decoderPath'] as String? ?? '',
        joinerPath: json['joinerPath'] as String? ?? '',
        modelPath: json['modelPath'] as String? ?? '',
        modelType: json['modelType'] as String? ?? 'zipformer2',
        language: SttLanguage.values.firstWhere(
          (e) => e.name == json['language'],
          orElse: () => SttLanguage.custom,
        ),
        numThreads: json['numThreads'] as int? ?? 2,
        provider: json['provider'] as String? ?? 'cpu',
        sampleRate: json['sampleRate'] as int? ?? 16000,
        featureDim: json['featureDim'] as int? ?? 80,
        decodingMethod:
            json['decodingMethod'] as String? ?? 'modified_beam_search',
        maxActivePaths: json['maxActivePaths'] as int? ?? 4,
        endpoint: SttEndpointConfig.fromJson(
            json['endpoint'] as Map<String, dynamic>? ?? const {}),
      );
}
