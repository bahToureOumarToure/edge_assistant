import 'dart:typed_data';

import 'package:adapters/adapters.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:edge_assistant/src/decorators/cached_llm_port.dart';
import 'package:edge_assistant/src/decorators/metered_llm_port.dart';
import 'package:edge_assistant/src/decorators/metered_vision_port.dart';
import 'package:flutter_test/flutter_test.dart';

class _SlowMetricsPort implements MetricsPort {
  new({required this.delay});

  final Duration delay;
  final List<Measurement> recorded = [];

  @override
  Future<Result<void>> record(Measurement measurement) async {
    await Future<void>.delayed(delay);
    recorded.add(measurement);
    return const Success(null);
  }

  @override
  Future<Result<String>> exportCsv() async => const Success('');
}

void main() {
  group('MeteredLlmPort & MeteredVisionPort', () {
    test('LLM stopwatch stops strictly before slow SQLite/outbox I/O',
        () async {
      final delegate = FakeLlmPort(
        tokens: const ['Bonjour ', 'local.'],
        tokenDelay: const Duration(milliseconds: 5),
      );
      final slowMetrics = _SlowMetricsPort(
        delay: const Duration(milliseconds: 250),
      );
      final metered = MeteredLlmPort(
        delegate: delegate,
        metricsPort: slowMetrics,
        deviceStatePort: FakeDeviceStatePort(),
        configPort: FakeConfigPort(),
      );

      final tokens = await metered
          .generate(
            const Prompt(systemPrompt: 'Sys', userMessage: 'Salut'),
            const GenerationParams(
              maxTokens: 64,
              contextSize: 2048,
              threads: 4,
            ),
            CancelToken(),
          )
          .toList();

      expect(tokens, hasLength(2));
      expect(slowMetrics.recorded, hasLength(1));
      final m = slowMetrics.recorded.single;
      expect(m.useCase, equals(UseCaseType.askQuestion));
      expect(m.provenance, equals(Provenance.local));
      expect(m.generatedTokens, equals(2));
      expect(m.totalMs, lessThan(100));
    });

    test('records the routing rule decided by the router', () async {
      final metrics = _SlowMetricsPort(delay: Duration.zero);
      final metered = MeteredLlmPort(
        delegate: FakeLlmPort(tokens: const ['OK']),
        metricsPort: metrics,
        deviceStatePort: FakeDeviceStatePort(),
        configPort: FakeConfigPort(),
      );
      const params = GenerationParams(
        maxTokens: 16,
        contextSize: 2048,
        threads: 4,
      );

      await metered
          .generate(
            const Prompt(
              systemPrompt: 'Sys',
              userMessage: 'Mode test',
              routingRule: RoutingRule.testMode,
            ),
            params,
            CancelToken(),
          )
          .drain<void>();
      await metered
          .generate(
            const Prompt(systemPrompt: 'Sys', userMessage: 'Sans routeur'),
            params,
            CancelToken(),
          )
          .drain<void>();

      expect(
        metrics.recorded.map((m) => m.routingRule),
        equals([RoutingRule.testMode, RoutingRule.defaultLocal]),
      );
    });

    test('Vision stopwatch excludes slow SQLite/outbox persistence I/O',
        () async {
      final vision = FakeVisionPort(
        defaultLabel: const ImageLabel(
          label: 'tasse',
          confidence: 0.94,
          provenance: Provenance.local,
          latencyMs: 0,
          modelName: 'EfficientNet-Lite0',
        ),
      );
      final slowMetrics = _SlowMetricsPort(
        delay: const Duration(milliseconds: 250),
      );
      final metered = MeteredVisionPort(
        delegate: vision,
        metricsPort: slowMetrics,
        deviceStatePort: FakeDeviceStatePort(),
        configPort: FakeConfigPort(),
      );

      final res = await metered.classify(
        ImageBytes(bytes: Uint8List.fromList([1, 2, 3, 4])),
      );

      expect(res.isSuccess, isTrue);
      expect(slowMetrics.recorded, hasLength(1));
      final m = slowMetrics.recorded.single;
      expect(m.useCase, equals(UseCaseType.classifyImage));
      expect(m.totalMs, lessThan(100));
    });
  });

  group('CachedLlmPort', () {
    test('hits persistent Drift cache on repeated clean prompt in normal mode',
        () async {
      final db = EdgeAssistantDatabase.forTesting();
      final cache = DriftCacheAdapter(db);
      final delegate = FakeLlmPort(tokens: const ['Réponse ', 'en cache.']);
      final config = FakeConfigPort();
      final cached = CachedLlmPort(
        delegate: delegate,
        cachePort: cache,
        configPort: config,
      );

      try {
        const prompt = Prompt(systemPrompt: 'Sys', userMessage: 'Question A');
        const params = GenerationParams(
          maxTokens: 64,
          contextSize: 2048,
          threads: 4,
          temperature: 0.1,
        );

        final first = await cached
            .generate(prompt, params, CancelToken())
            .toList();
        expect(first, hasLength(2));
        expect(delegate.callCount, equals(1));

        final second = await cached
            .generate(prompt, params, CancelToken())
            .toList();
        expect(delegate.callCount, equals(1));
        expect(
          second.single.valueOrNull?.text,
          equals('Réponse en cache.'),
        );
      } finally {
        await db.close();
      }
    });

    test('bypasses cache on sensitive prompt, test mode, and high temp',
        () async {
      final cache = FakeCachePort();
      final delegate = FakeLlmPort(tokens: const ['Frais.']);
      final config = FakeConfigPort();
      final cached = CachedLlmPort(
        delegate: delegate,
        cachePort: cache,
        configPort: config,
      );

      const sensitivePrompt = Prompt(
        systemPrompt: 'Sys',
        userMessage: 'Mon email est alice@example.com',
        containsSensitiveData: true,
      );
      const deterministicParams = GenerationParams(
        maxTokens: 64,
        contextSize: 2048,
        threads: 4,
      );
      await cached
          .generate(sensitivePrompt, deterministicParams, CancelToken())
          .drain<void>();
      await cached
          .generate(sensitivePrompt, deterministicParams, CancelToken())
          .drain<void>();
      expect(cache.entries, isEmpty);
      expect(delegate.callCount, equals(2));

      config.config = const Config(mode: AppMode.test);
      const cleanPrompt = Prompt(systemPrompt: 'Sys', userMessage: 'Clean');
      await cached
          .generate(cleanPrompt, deterministicParams, CancelToken())
          .drain<void>();
      expect(cache.entries, isEmpty);
      expect(delegate.callCount, equals(3));

      config.config = const Config();
      await cached
          .generate(
            cleanPrompt,
            const GenerationParams(
              maxTokens: 64,
              contextSize: 2048,
              threads: 4,
              temperature: 0.8,
            ),
            CancelToken(),
          )
          .drain<void>();
      expect(cache.entries, isEmpty);
      expect(delegate.callCount, equals(4));
    });
  });
}
