import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stt_unlimited/stt_unlimited.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(pathChannel, (methodCall) async {
    return Directory.systemTemp.path;
  });

  const recordChannel = MethodChannel('com.llfbandit.record/messages');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(recordChannel, (methodCall) async {
    return null;
  });

  group('AudioProcessor Tests', () {
    test('pcm16BytesToFloat32 correctly normalizes 16-bit PCM values', () {
      // Create PCM 16-bit little-endian samples:
      // 0 -> 0.0
      // 32767 -> ~1.0
      // -32768 -> -1.0
      final byteData = ByteData(6);
      byteData.setInt16(0, 0, Endian.little);
      byteData.setInt16(2, 32767, Endian.little);
      byteData.setInt16(4, -32768, Endian.little);

      final uint8Bytes = byteData.buffer.asUint8List();
      final floatSamples = AudioProcessor.pcm16BytesToFloat32(uint8Bytes);

      expect(floatSamples.length, 3);
      expect(floatSamples[0], closeTo(0.0, 0.0001));
      expect(floatSamples[1], closeTo(32767 / 32768.0, 0.0001));
      expect(floatSamples[2], closeTo(-1.0, 0.0001));
    });

    test('calculateRms computes correct normalized volume', () {
      final silence = Float32List.fromList([0.0, 0.0, 0.0, 0.0]);
      expect(AudioProcessor.calculateRms(silence), 0.0);

      final fullWave = Float32List.fromList([1.0, -1.0, 1.0, -1.0]);
      expect(AudioProcessor.calculateRms(fullWave), 1.0);
    });
  });

  group('SttModelConfig & Endpointing Tests', () {
    test('SttModelConfig defaults and serialization/deserialization', () {
      const defaultEndpoint = SttEndpointConfig();
      expect(defaultEndpoint.rule1MinTrailingSilence, 2.4);
      expect(defaultEndpoint.rule2MinTrailingSilence, 1.6);
      expect(defaultEndpoint.rule3MinUtteranceLength, 20.0);

      const config = SttModelConfig(
        tokensPath: '/test/tokens.txt',
        encoderPath: '/test/encoder.onnx',
        decoderPath: '/test/decoder.onnx',
        joinerPath: '/test/joiner.onnx',
        language: SttLanguage.english,
        decodingMethod: 'modified_beam_search',
        maxActivePaths: 6,
        endpoint: SttEndpointConfig(
          rule1MinTrailingSilence: 2.0,
          rule2MinTrailingSilence: 0.8,
          rule3MinUtteranceLength: 15.0,
        ),
      );

      final json = config.toJson();
      final parsed = SttModelConfig.fromJson(json);

      expect(parsed.tokensPath, '/test/tokens.txt');
      expect(parsed.encoderPath, '/test/encoder.onnx');
      expect(parsed.language, SttLanguage.english);
      expect(parsed.decodingMethod, 'modified_beam_search');
      expect(parsed.maxActivePaths, 6);
      expect(parsed.endpoint.rule1MinTrailingSilence, 2.0);
      expect(parsed.endpoint.rule2MinTrailingSilence, 0.8);
      expect(parsed.endpoint.rule3MinUtteranceLength, 15.0);
    });
  });

  group('SttModelPresets & Assets Tests', () {
    test('Bundled English package model assets exist on disk', () {
      expect(File('assets/models/en/tokens.txt').existsSync(), isTrue);
      expect(File('assets/models/en/encoder.int8.onnx').existsSync(), isTrue);
      expect(File('assets/models/en/decoder.int8.onnx').existsSync(), isTrue);
      expect(File('assets/models/en/joiner.int8.onnx').existsSync(), isTrue);

      expect(File('assets/models/hi/tokens.txt').existsSync(), isTrue);
      expect(File('assets/models/pa/tokens.txt').existsSync(), isTrue);
    });

    test('English, Hindi, and Punjabi presets are configured', () {
      expect(SttModelManager.presets.containsKey(SttLanguage.english), isTrue);
      expect(SttModelManager.presets.containsKey(SttLanguage.hindi), isTrue);
      expect(SttModelManager.presets.containsKey(SttLanguage.punjabi), isTrue);

      final english = SttModelManager.presets[SttLanguage.english]!;
      expect(english.tokensFile, 'tokens.txt');
      expect(
        english.encoderFile,
        'encoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      );
      expect(
        english.decoderFile,
        'decoder-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      );
      expect(
        english.joinerFile,
        'joiner-epoch-99-avg-1-chunk-16-left-128.int8.onnx',
      );
      expect(english.decodingMethod, 'modified_beam_search');
      expect(english.allFiles.length, 4);

      final hindi = SttModelManager.presets[SttLanguage.hindi]!;
      expect(hindi.tokensFile, 'tokens.txt');
      expect(hindi.modelFile, 'model.int8.onnx');
      expect(hindi.modelType, 'nemo_ctc');
      expect(hindi.decodingMethod, 'greedy_search');

      final punjabi = SttModelManager.presets[SttLanguage.punjabi]!;
      expect(punjabi.tokensFile, 'tokens.txt');
      expect(punjabi.modelFile, 'model.int8.onnx');
      expect(punjabi.modelType, 'nemo_ctc');
      expect(punjabi.decodingMethod, 'greedy_search');
    });

    test('fromPackageAssets throws StateError for optional un-downloaded models', () async {
      expect(
        () => SttModelConfig.fromPackageAssets(language: SttLanguage.hindi),
        throwsA(isA<StateError>()),
      );
      expect(
        () => SttModelConfig.fromPackageAssets(language: SttLanguage.punjabi),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('SttSegment Tests', () {
    test('creates segment with final flag and tokens', () {
      final segment = SttSegment(
        text: 'hello world',
        isFinal: true,
        tokens: ['hello', 'world'],
      );

      expect(segment.text, 'hello world');
      expect(segment.isFinal, isTrue);
      expect(segment.tokens, ['hello', 'world']);
      expect(segment.timestamp, isNotNull);
    });
  });

  group('SttUnlimited Factory Tests', () {
    test('instance returns singleton controller', () {
      final instance1 = SttUnlimited.instance;
      final instance2 = SttUnlimited.instance;
      expect(identical(instance1, instance2), isTrue);

      final independent = SttUnlimited.createInstance();
      expect(identical(instance1, independent), isFalse);
    });

    test('reset and disposed singleton auto-recreation', () async {
      final instance1 = SttUnlimited.instance;
      await SttUnlimited.reset();

      final instance2 = SttUnlimited.instance;
      expect(identical(instance1, instance2), isFalse);

      await instance2.dispose();
      expect(instance2.isDisposed, isTrue);

      // Accessing instance after disposal returns a fresh active instance
      final instance3 = SttUnlimited.instance;
      expect(identical(instance2, instance3), isFalse);
      expect(instance3.isDisposed, isFalse);
    });
  });
}
