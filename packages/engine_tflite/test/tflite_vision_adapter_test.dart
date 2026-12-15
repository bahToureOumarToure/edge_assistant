import 'package:domain/contract_tests.dart';
import 'package:domain/domain.dart';
import 'package:engine_tflite/engine_tflite.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryTfliteVisionClient implements TfliteVisionClient {
  new({
    this.nextResult = const TfliteVisionClassification(
      label: 'tench',
      confidence: 0.867,
      latencyMs: 65,
      modelName: 'EfficientNet-Lite0-int8',
    ),
  });

  final TfliteVisionClassification? nextResult;
  PlatformException? initError;
  PlatformException? classifyError;

  int initCount = 0;
  int classifyCount = 0;
  int disposeCount = 0;
  String? lastLabelsPath;

  @override
  Future<void> initModel({
    required String modelPath,
    String? labelsPath,
    int numThreads = 2,
  }) async {
    initCount++;
    lastLabelsPath = labelsPath;
    final err = initError;
    if (err != null) throw err;
  }

  @override
  Future<TfliteVisionClassification?> classify({
    required Uint8List bytes,
    required String modelName,
  }) async {
    classifyCount++;
    final err = classifyError;
    if (err != null) throw err;
    return nextResult;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  runVisionPortContractTests(
    group: group,
    test: test,
    createUnloadedPort: () async => TfliteVisionAdapter(
      modelPathResolver: () async =>
          '/data/app/efficientnet_lite0_int8.tflite',
      labelsPathResolver: () async => '/data/app/imagenet_labels.txt',
      fileExistsChecker: (_) => true,
      client: _InMemoryTfliteVisionClient(),
    ),
    createReadyPort: () async {
      final adapter = TfliteVisionAdapter(
        modelPathResolver: () async =>
            '/data/app/efficientnet_lite0_int8.tflite',
        labelsPathResolver: () async => '/data/app/imagenet_labels.txt',
        fileExistsChecker: (_) => true,
        client: _InMemoryTfliteVisionClient(),
      );
      await adapter.preload();
      return adapter;
    },
    sampleImage: () => ImageBytes(
      bytes: Uint8List.fromList(const [0xFF, 0xD8, 0xFF, 0xE0]),
      width: 224,
      height: 224,
    ),
    maxLatencyMs: 200,
    createFailingPort: () async => TfliteVisionAdapter(
      modelPathResolver: () async => '/missing/efficientnet_lite0_int8.tflite',
      fileExistsChecker: (_) => false,
      client: _InMemoryTfliteVisionClient(),
    ),
    disposePort: (port) => (port as TfliteVisionAdapter).dispose(),
  );

  group('TfliteVisionAdapter & MethodChannelTfliteVisionClient details', () {
    test('parseTfliteVisionResponse validates, clamps & defaults fields', () {
      expect(parseTfliteVisionResponse(null), isNull);
      expect(parseTfliteVisionResponse({'label': '  '}), isNull);

      final parsed = parseTfliteVisionResponse({
        'label': '  golden retriever ',
        'confidence': 1.4,
        'latencyMs': 84.6,
        'modelName': '',
      });
      expect(parsed, isNotNull);
      expect(parsed!.label, equals('golden retriever'));
      expect(parsed.confidence, equals(1.0));
      expect(parsed.latencyMs, equals(85));
      expect(parsed.modelName, equals('EfficientNet-Lite0-int8'));
    });

    test('parseTfliteVisionResponse keeps valid runner-up labels', () {
      final parsed = parseTfliteVisionResponse({
        'label': 'tabby',
        'confidence': 0.31,
        'alternatives': [
          {'label': ' tiger cat ', 'confidence': 0.22},
          {'label': '', 'confidence': 0.1},
          'invalide',
          {'label': 'lynx', 'confidence': 'n/a'},
        ],
      });

      expect(parsed, isNotNull);
      expect(parsed!.alternatives, hasLength(2));
      expect(parsed.alternatives.first.label, equals('tiger cat'));
      expect(parsed.alternatives.first.confidence, equals(0.22));
      expect(parsed.alternatives.last.confidence, equals(0.0));
      expect(
        parseTfliteVisionResponse({'label': 'x', 'alternatives': 3})!
            .alternatives,
        isEmpty,
      );
    });

    test('classify maps runner-up labels and flags low confidence', () async {
      final adapter = TfliteVisionAdapter(
        modelPathResolver: () async => '/data/app/model.tflite',
        labelsPathResolver: () async => '/data/app/imagenet_labels.txt',
        fileExistsChecker: (_) => true,
        client: _InMemoryTfliteVisionClient(
          nextResult: const TfliteVisionClassification(
            label: 'tabby',
            confidence: 0.31,
            latencyMs: 40,
            modelName: 'EfficientNet-Lite0-int8',
            alternatives: [(label: 'tiger cat', confidence: 0.22)],
          ),
        ),
      );
      await adapter.preload();

      final result = await adapter.classify(
        ImageBytes(bytes: Uint8List.fromList(const [0xFF, 0xD8])),
      );
      final label = result.valueOrNull!;

      expect(label.isUncertain, isTrue);
      expect(
        label.alternatives,
        equals(
          const [ImageLabelCandidate(label: 'tiger cat', confidence: 0.22)],
        ),
      );
    });

    test('preload is deduplicated & fails cleanly when model is absent',
        () async {
      final client = _InMemoryTfliteVisionClient();
      final missing = TfliteVisionAdapter(
        modelPathResolver: () async => '/missing.tflite',
        fileExistsChecker: (_) => false,
        client: client,
      );
      final missingRes = await missing.preload();
      expect(missingRes.failureOrNull, isA<ModelNotReadyFailure>());
      expect(client.initCount, equals(0));

      final ready = TfliteVisionAdapter(
        modelPathResolver: () async => '/model.tflite',
        labelsPathResolver: () async => '/labels.txt',
        fileExistsChecker: (p) => p == '/model.tflite',
        client: client,
      );
      final results = await Future.wait([ready.preload(), ready.preload()]);
      expect(results.every((r) => r.isSuccess), isTrue);
      expect(client.initCount, equals(1));
      expect(client.lastLabelsPath, isNull);
    });

    test('maps PlatformException codes and null responses to typed Failures',
        () async {
      final client = _InMemoryTfliteVisionClient()
        ..classifyError = PlatformException(
          code: 'INVALID_IMAGE',
          message: 'Bad JPEG',
        );
      final adapter = TfliteVisionAdapter(
        modelPathResolver: () async => '/model.tflite',
        fileExistsChecker: (_) => true,
        client: client,
      );
      await adapter.preload();

      final badImage = await adapter.classify(
        ImageBytes(bytes: Uint8List.fromList(const [1, 2, 3])),
      );
      expect(badImage.failureOrNull, isA<ValidationFailure>());

      client.classifyError = PlatformException(
        code: 'CLASSIFY_FAILED',
        message: 'Native fail',
      );
      final failed = await adapter.classify(
        ImageBytes(bytes: Uint8List.fromList(const [1, 2, 3])),
      );
      expect(failed.failureOrNull, isA<InferenceFailure>());

      final emptyRespAdapter = TfliteVisionAdapter(
        modelPathResolver: () async => '/model.tflite',
        fileExistsChecker: (_) => true,
        client: _InMemoryTfliteVisionClient(nextResult: null),
      );
      await emptyRespAdapter.preload();
      final emptyResp = await emptyRespAdapter.classify(
        ImageBytes(bytes: Uint8List.fromList(const [1, 2, 3])),
      );
      expect(emptyResp.failureOrNull, isA<InferenceFailure>());
    });

    test('MethodChannelTfliteVisionClient invokes initModel/classify/dispose',
        () async {
      const channel = MethodChannel('test_engine_tflite/methods');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'classify') {
          return <String, Object?>{
            'label': 'espresso',
            'confidence': 0.91,
            'latencyMs': 48,
            'modelName': 'EfficientNet-Lite0-int8',
          };
        }
        return null;
      });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final client = MethodChannelTfliteVisionClient(methodChannel: channel);
      await client.initModel(
        modelPath: '/tmp/model.tflite',
        labelsPath: '/tmp/labels.txt',
      );
      final out = await client.classify(
        bytes: Uint8List.fromList(const [1, 2, 3]),
        modelName: 'EfficientNet-Lite0-int8',
      );
      await client.dispose();

      expect(calls.map((c) => c.method), ['initModel', 'classify', 'dispose']);
      expect(out?.label, equals('espresso'));
      expect(out?.confidence, closeTo(0.91, 1e-6));
      expect(out?.latencyMs, equals(48));
    });
  });
}
