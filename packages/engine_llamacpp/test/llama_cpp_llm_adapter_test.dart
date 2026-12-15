import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:domain/contract_tests.dart';
import 'package:domain/domain.dart';
import 'package:engine_llamacpp/engine_llamacpp.dart';
import 'package:fllama_cpp/fllama_cpp.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryLlamaCppBackend implements LlamaCppBackend {
  new({
    this.hasModelFile = true,
    this.chunks = const ["L'edge ", 'computing ', 'fonctionne ', 'hors ligne.'],
    this.chunkDelay = Duration.zero,
    this.emitDoneOnlyAfterLastChunk = false,
  });

  bool hasModelFile;
  final List<String> chunks;
  final Duration chunkDelay;
  final bool emitDoneOnlyAfterLastChunk;
  FllamaErrorType? errorType;
  String? errorMessage;
  bool throwOnStart = false;

  int nextRequestId = 1;
  int startCount = 0;
  final List<int> cancelledRequestIds = [];
  int? lastThreads;
  int? lastContextSize;
  int? lastNumGpuLayers;
  double? lastRepeatPenalty;
  final Set<int> _cancelled = {};

  @override
  Future<bool> modelExists(String path) async => hasModelFile;

  @override
  Future<int> startInference({
    required String modelPath,
    required String systemPrompt,
    required String userMessage,
    required int maxTokens,
    required int contextSize,
    required int threads,
    required int numGpuLayers,
    required double temperature,
    required LlamaRawChunkCallback onChunk,
    double repeatPenalty = 1.0,
    void Function(String log)? logger,
  }) async {
    startCount++;
    lastThreads = threads;
    lastContextSize = contextSize;
    lastNumGpuLayers = numGpuLayers;
    lastRepeatPenalty = repeatPenalty;

    if (throwOnStart) {
      throw StateError('Simulated FFI crash');
    }

    final id = nextRequestId++;
    unawaited(
      _runStream(
        id: id,
        maxTokens: maxTokens,
        onChunk: onChunk,
      ),
    );
    return id;
  }

  Future<void> _runStream({
    required int id,
    required int maxTokens,
    required LlamaRawChunkCallback onChunk,
  }) async {
    if (errorType != null || errorMessage != null) {
      await Future<void>.delayed(Duration.zero);
      onChunk(
        LlamaRawChunk(
          response: '',
          done: true,
          errorType: errorType,
          errorMessage: errorMessage,
        ),
      );
      return;
    }

    final buffer = StringBuffer();
    final count = maxTokens < chunks.length ? maxTokens : chunks.length;
    for (var i = 0; i < count; i++) {
      if (chunkDelay > Duration.zero) {
        await Future<void>.delayed(chunkDelay);
      } else {
        await Future<void>.delayed(Duration.zero);
      }
      if (_cancelled.contains(id)) {
        // Real fllama_cpp emits terminal done=true with text so far on cancel.
        onChunk(LlamaRawChunk(response: buffer.toString(), done: true));
        return;
      }
      buffer.write(chunks[i]);
      final isLast = i == count - 1;
      onChunk(
        LlamaRawChunk(
          response: buffer.toString(),
          done: isLast && !emitDoneOnlyAfterLastChunk,
        ),
      );
    }

    if (emitDoneOnlyAfterLastChunk) {
      await Future<void>.delayed(Duration.zero);
      onChunk(LlamaRawChunk(response: buffer.toString(), done: true));
    }
  }

  @override
  Future<void> cancelInference(int requestId) async {
    cancelledRequestIds.add(requestId);
    _cancelled.add(requestId);
  }
}

Future<GenerationParamsSnapshot> _defaultPreloadParams() async =>
    const GenerationParamsSnapshot(
      threads: 4,
      contextSize: 2048,
      numGpuLayers: 0,
    );

void main() {
  runLlmPortContractTests(
    group: group,
    test: test,
    createUnloadedPort: () async => LlamaCppLlmAdapter(
      modelPathResolver: () async => '/data/app/model.gguf',
      preloadParamsResolver: _defaultPreloadParams,
      backend: _InMemoryLlamaCppBackend(),
    ),
    createReadyPort: () async {
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: _InMemoryLlamaCppBackend(),
      );
      await adapter.preload();
      return adapter;
    },
    createSlowCancellablePort: () async {
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: _InMemoryLlamaCppBackend(
          chunkDelay: const Duration(milliseconds: 25),
        ),
      );
      await adapter.preload();
      return adapter;
    },
    createFailingPort: () async => LlamaCppLlmAdapter(
      modelPathResolver: () async => '/data/app/missing.gguf',
      preloadParamsResolver: _defaultPreloadParams,
      backend: _InMemoryLlamaCppBackend(hasModelFile: false),
    ),
  );

  group('LlamaCppLlmAdapter details', () {
    test('buildInferenceRequest disables thinking and wires threads', () {
      final req = FllamaCppBackend.buildInferenceRequest(
        modelPath: '/tmp/qwen.gguf',
        systemPrompt: 'Système',
        userMessage: 'Bonjour',
        maxTokens: 64,
        contextSize: 2048,
        threads: 3,
        numGpuLayers: 0,
        temperature: 0,
      );

      expect(req.modelPath, equals('/tmp/qwen.gguf'));
      expect(req.maxTokens, equals(64));
      expect(req.contextSize, equals(2048));
      expect(req.numThreads, equals(3));
      expect(req.numGpuLayers, equals(0));
      expect(req.temperature, equals(0.0));

      final payload =
          jsonDecode(req.openAiRequestJsonString!) as Map<String, dynamic>;
      expect(payload['enable_thinking'], isFalse);
      final kwargs = payload['chat_template_kwargs'] as Map<String, dynamic>;
      expect(kwargs['enable_thinking'], isFalse);
      expect(req.penaltyRepeat, equals(1.0));
    });

    test('buildInferenceRequest forwards the repeat penalty', () {
      final req = FllamaCppBackend.buildInferenceRequest(
        modelPath: '/tmp/qwen.gguf',
        systemPrompt: 'Système',
        userMessage: 'Bonjour',
        maxTokens: 64,
        contextSize: 2048,
        threads: 3,
        numGpuLayers: 0,
        temperature: 0,
        repeatPenalty: 1.1,
      );

      expect(req.penaltyRepeat, closeTo(1.1, 1e-9));
    });

    test('mapCallbackToChunk converts FllamaError fields cleanly', () {
      final chunk = FllamaCppBackend.mapCallbackToChunk(
        response: 'partiel',
        done: true,
        error: const FllamaError(FllamaErrorType.modelLoad, 'GGUF corrompu'),
      );
      expect(chunk.response, equals('partiel'));
      expect(chunk.done, isTrue);
      expect(chunk.isModelLoadError, isTrue);
      expect(chunk.isCancelledError, isFalse);
      expect(chunk.errorMessage, equals('GGUF corrompu'));
    });

    test('concurrent preload calls coalesce into a single native warmup',
        () async {
      final backend = _InMemoryLlamaCppBackend(
        chunkDelay: const Duration(milliseconds: 10),
      );
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: backend,
      );

      final results = await Future.wait([adapter.preload(), adapter.preload()]);
      expect(results.every((r) => r.isSuccess), isTrue);
      expect(backend.startCount, equals(1));
      expect(backend.lastThreads, equals(4));
    });

    test('handles cumulative UTF-8 text and final empty done chunk', () async {
      final backend = _InMemoryLlamaCppBackend(
        chunks: const ['Énergie ', 'locale ', 'économe.'],
        emitDoneOnlyAfterLastChunk: true,
      );
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: backend,
      );
      await adapter.preload();

      final events = await adapter
          .generate(
            const Prompt(systemPrompt: 'sys', userMessage: 'user'),
            const GenerationParams(
              maxTokens: 16,
              contextSize: 1024,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();

      final tokens = events.map((e) => e.valueOrNull!).toList();
      expect(
        tokens.map((t) => t.text).join(),
        equals('Énergie locale économe.'),
      );
      expect(tokens.last.isFinal, isTrue);
      expect(backend.lastThreads, equals(2));
    });

    test('propagates cancellation to backend cancelInference', () async {
      final backend = _InMemoryLlamaCppBackend(
        chunkDelay: const Duration(milliseconds: 30),
      );
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: backend,
      );
      await adapter.preload();

      final cancelToken = CancelToken();
      final results = <Result<Token>>[];
      await for (final item in adapter.generate(
        const Prompt(systemPrompt: 'sys', userMessage: 'user'),
        const GenerationParams(maxTokens: 16, contextSize: 1024, threads: 4),
        cancelToken,
      )) {
        results.add(item);
        if (results.length == 1) {
          cancelToken.cancel();
        }
      }

      expect(results.last.failureOrNull, isA<CancelledFailure>());
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(backend.cancelledRequestIds, isNotEmpty);
    });

    test('generate forwards the repeat penalty to the backend', () async {
      final backend = _InMemoryLlamaCppBackend(chunks: const ['ok']);
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: backend,
      );

      await adapter
          .generate(
            const Prompt(systemPrompt: 'sys', userMessage: 'user'),
            const GenerationParams(
              maxTokens: 16,
              contextSize: 1024,
              threads: 4,
              repeatPenalty: 1.1,
            ),
            CancelToken(),
          )
          .drain<void>();

      expect(backend.lastRepeatPenalty, closeTo(1.1, 1e-9));
    });

    test('maps backend errors and thrown exceptions to typed Failure',
        () async {
      final backend = _InMemoryLlamaCppBackend(
        chunks: const ['ok'],
      );
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: backend,
      );
      await adapter.preload();

      backend
        ..errorType = FllamaErrorType.backend
        ..errorMessage = 'CPU backend fault';
      final errEvents = await adapter
          .generate(
            const Prompt(systemPrompt: 's', userMessage: 'u'),
            const GenerationParams(
              maxTokens: 8,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      expect(errEvents.single.failureOrNull, isA<InferenceFailure>());

      backend
        ..errorType = null
        ..errorMessage = null
        ..throwOnStart = true;
      final crashEvents = await adapter
          .generate(
            const Prompt(systemPrompt: 's', userMessage: 'u'),
            const GenerationParams(
              maxTokens: 8,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      expect(crashEvents.single.failureOrNull, isA<InferenceFailure>());
    });

    test('validates invalid generation params cleanly', () async {
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: _InMemoryLlamaCppBackend(),
      );
      await adapter.preload();

      final events = await adapter
          .generate(
            const Prompt(systemPrompt: 's', userMessage: 'u'),
            const GenerationParams(
              maxTokens: 0,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      expect(events.single.failureOrNull, isA<ValidationFailure>());
    });

    test(
      'FllamaCppBackend.modelExists checks file presence and non-empty size',
      () async {
      const backend = FllamaCppBackend();
      expect(await backend.modelExists('   '), isFalse);

      final tmpDir = Directory.systemTemp.createTempSync('ea_llama_test_');
      try {
        final emptyFile = File('${tmpDir.path}/empty.gguf')..createSync();
        expect(await backend.modelExists(emptyFile.path), isFalse);

        final validFile = File('${tmpDir.path}/model.gguf')
          ..writeAsBytesSync([1, 2, 3, 4]);
        expect(await backend.modelExists(validFile.path), isTrue);
      } finally {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test(
      'preload validates config params and serializes inference calls FIFO',
      () async {
      final invalidPreload = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: () async => const GenerationParamsSnapshot(
          threads: 0,
          contextSize: 2048,
          numGpuLayers: 0,
        ),
        backend: _InMemoryLlamaCppBackend(),
      );
      final badPreload = await invalidPreload.preload();
      expect(badPreload.failureOrNull, isA<ValidationFailure>());

      final backend = _InMemoryLlamaCppBackend(
        chunks: const ['un ', 'deux'],
        chunkDelay: const Duration(milliseconds: 8),
      );
      final adapter = LlamaCppLlmAdapter(
        modelPathResolver: () async => '/data/app/model.gguf',
        preloadParamsResolver: _defaultPreloadParams,
        backend: backend,
      );
      await adapter.preload();

      final f1 = adapter
          .generate(
            const Prompt(systemPrompt: 's', userMessage: 'q1'),
            const GenerationParams(
              maxTokens: 8,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      final f2 = adapter
          .generate(
            const Prompt(systemPrompt: 's', userMessage: 'q2'),
            const GenerationParams(
              maxTokens: 8,
              contextSize: 512,
              threads: 3,
            ),
            CancelToken(),
          )
          .toList();

      final both = await Future.wait([f1, f2]);
      expect(both[0].last.valueOrNull?.isFinal, isTrue);
      expect(both[1].last.valueOrNull?.isFinal, isTrue);
      expect(backend.startCount, equals(3));
    });
  });
}
