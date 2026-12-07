import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'stt_model_config.dart';

/// Metadata for a downloadable pre-trained Sherpa-ONNX streaming model.
class SttModelPreset {
  const SttModelPreset({
    required this.language,
    required this.name,
    required this.description,
    required this.baseUrl,
    required this.tokensFile,
    this.encoderFile = '',
    this.decoderFile = '',
    this.joinerFile = '',
    this.modelFile = '',
    this.modelType = 'zipformer2',
    this.decodingMethod = 'modified_beam_search',
    this.tokensUrl,
  });

  final SttLanguage language;
  final String name;
  final String description;
  final String baseUrl;
  final String tokensFile;
  final String encoderFile;
  final String decoderFile;
  final String joinerFile;
  final String modelFile;
  final String modelType;
  final String decodingMethod;
  final String? tokensUrl;

  List<String> get allFiles => [
        tokensFile,
        if (encoderFile.isNotEmpty) encoderFile,
        if (decoderFile.isNotEmpty) decoderFile,
        if (joinerFile.isNotEmpty) joinerFile,
        if (modelFile.isNotEmpty) modelFile,
      ];
}

/// Manages downloading, local storage, and caching of Sherpa-ONNX models.
class SttModelManager {
  const SttModelManager._();

  /// Official streaming presets for English (bundled) and Indic languages (optional on-demand downloads).
  static final Map<SttLanguage, SttModelPreset> presets = {
    SttLanguage.english: const SttModelPreset(
      language: SttLanguage.english,
      name: 'English Streaming Zipformer (int8)',
      description: 'Low-latency, lightweight int8 quantized English streaming model.',
      baseUrl:
          'https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-2023-06-26/resolve/main/',
      tokensFile: 'tokens.txt',
      encoderFile: 'encoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      decoderFile: 'decoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      joinerFile: 'joiner-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      modelType: 'zipformer2',
      decodingMethod: 'modified_beam_search',
    ),
    SttLanguage.hindi: const SttModelPreset(
      language: SttLanguage.hindi,
      name: 'Hindi Indic Conformer (int8)',
      description: 'Optimized on-device NeMo CTC streaming model for Hindi speech.',
      baseUrl:
          'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/hi/',
      tokensFile: 'tokens.txt',
      tokensUrl:
          'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/tokens.txt',
      modelFile: 'model.int8.onnx',
      modelType: 'nemo_ctc',
      decodingMethod: 'greedy_search',
    ),
    SttLanguage.punjabi: const SttModelPreset(
      language: SttLanguage.punjabi,
      name: 'Punjabi Indic Conformer (int8)',
      description: 'Optimized on-device NeMo CTC streaming model for Punjabi speech.',
      baseUrl:
          'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/pa/',
      tokensFile: 'tokens.txt',
      tokensUrl:
          'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/tokens.txt',
      modelFile: 'model.int8.onnx',
      modelType: 'nemo_ctc',
      decodingMethod: 'greedy_search',
    ),
  };

  /// Returns the local directory where models for [language] are stored.
  static Future<Directory> getModelDirectory(SttLanguage language) async {
    final docDir = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docDir.path, 'sherpa_models', language.name));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Checks if all files for a given preset are already downloaded and cached locally.
  static Future<bool> isPresetDownloaded(SttLanguage language) async {
    final preset = presets[language];
    if (preset == null) return false;

    final dir = await getModelDirectory(language);
    for (final fileName in preset.allFiles) {
      final f = File(p.join(dir.path, fileName));
      if (!f.existsSync() || f.lengthSync() == 0) {
        return false;
      }
    }
    return true;
  }

  /// Downloads and caches the model files for the specified [language] with progress updates.
  static Future<SttModelConfig> downloadPreset({
    required SttLanguage language,
    void Function(double progress, String currentFile)? onProgress,
    HttpClient? customHttpClient,
    int numThreads = 2,
    SttEndpointConfig endpoint = const SttEndpointConfig(),
  }) async {
    final preset = presets[language];
    if (preset == null) {
      throw ArgumentError('No preset configured for language: $language');
    }

    final dir = await getModelDirectory(language);
    final client = customHttpClient ?? HttpClient();

    final filesToDownload = preset.allFiles;
    for (int i = 0; i < filesToDownload.length; i++) {
      final fileName = filesToDownload[i];
      final destFile = File(p.join(dir.path, fileName));

      // Skip already downloaded non-empty file
      if (destFile.existsSync() && destFile.lengthSync() > 0) {
        onProgress?.call((i + 1) / filesToDownload.length, fileName);
        continue;
      }

      final String fileUrl;
      if (fileName == preset.tokensFile && preset.tokensUrl != null) {
        fileUrl = preset.tokensUrl!;
      } else {
        fileUrl = '${preset.baseUrl}$fileName';
      }

      final url = Uri.parse(fileUrl);
      final request = await client.getUrl(url);
      final response = await request.close();

      if (response.statusCode != 200) {
        throw HttpException(
          'Failed to download $fileName: HTTP status ${response.statusCode}',
          uri: url,
        );
      }

      final sink = destFile.openWrite();
      final contentLength = response.contentLength;
      int downloadedBytes = 0;

      await for (final chunk in response) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        if (contentLength > 0) {
          final fileProgress = downloadedBytes / contentLength;
          final totalProgress = (i + fileProgress) / filesToDownload.length;
          onProgress?.call(totalProgress.clamp(0.0, 1.0), fileName);
        }
      }

      await sink.flush();
      await sink.close();
    }

    if (customHttpClient == null) {
      client.close();
    }

    return SttModelConfig(
      tokensPath: p.join(dir.path, preset.tokensFile),
      encoderPath: preset.encoderFile.isNotEmpty ? p.join(dir.path, preset.encoderFile) : '',
      decoderPath: preset.decoderFile.isNotEmpty ? p.join(dir.path, preset.decoderFile) : '',
      joinerPath: preset.joinerFile.isNotEmpty ? p.join(dir.path, preset.joinerFile) : '',
      modelPath: preset.modelFile.isNotEmpty ? p.join(dir.path, preset.modelFile) : '',
      modelType: preset.modelType,
      language: language,
      numThreads: numThreads,
      decodingMethod: preset.decodingMethod,
      endpoint: endpoint,
    );
  }

  /// Builds a [SttModelConfig] from an already downloaded preset directory.
  static Future<SttModelConfig> getLocalPresetConfig(
    SttLanguage language, {
    int numThreads = 2,
    SttEndpointConfig endpoint = const SttEndpointConfig(),
  }) async {
    final preset = presets[language];
    if (preset == null) {
      throw ArgumentError('No preset configured for language: $language');
    }

    final dir = await getModelDirectory(language);
    return SttModelConfig(
      tokensPath: p.join(dir.path, preset.tokensFile),
      encoderPath: preset.encoderFile.isNotEmpty ? p.join(dir.path, preset.encoderFile) : '',
      decoderPath: preset.decoderFile.isNotEmpty ? p.join(dir.path, preset.decoderFile) : '',
      joinerPath: preset.joinerFile.isNotEmpty ? p.join(dir.path, preset.joinerFile) : '',
      modelPath: preset.modelFile.isNotEmpty ? p.join(dir.path, preset.modelFile) : '',
      modelType: preset.modelType,
      language: language,
      numThreads: numThreads,
      decodingMethod: preset.decodingMethod,
      endpoint: endpoint,
    );
  }
}
