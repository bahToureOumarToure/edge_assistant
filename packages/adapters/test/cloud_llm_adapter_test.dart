import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adapters/adapters.dart';
import 'package:domain/contract_tests.dart';
import 'package:domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturedRequest {
  new({
    required this.uri,
    required this.headers,
    required this.bodyBytes,
  });

  final Uri uri;
  final Map<String, String> headers;
  final List<int> bodyBytes;
}

class _FakeCloudHttpTransport implements CloudHttpTransport {
  new({
    required this.onPost,
  });

  final Future<CloudHttpStreamResponse> Function(_CapturedRequest req) onPost;
  final List<_CapturedRequest> requests = [];
  bool closed = false;

  @override
  Future<CloudHttpStreamResponse> postStream({
    required Uri uri,
    required Map<String, String> headers,
    required List<int> bodyBytes,
    required Duration timeout,
  }) {
    final req = _CapturedRequest(
      uri: uri,
      headers: headers,
      bodyBytes: bodyBytes,
    );
    requests.add(req);
    return onPost(req);
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _IllegalThinkingParams extends GenerationParams {
  const new()
      : super(
          maxTokens: 32,
          contextSize: 512,
          threads: 2,
        );

  @override
  bool get enableThinking => true;
}

CloudHttpStreamResponse _sseResponse(
  List<String> lines, {
  int statusCode = 200,
  Duration? delayPerLine,
}) {
  final controller = StreamController<List<int>>();
  var aborted = false;

  unawaited(() async {
    for (final line in lines) {
      if (aborted || controller.isClosed) break;
      if (delayPerLine != null) {
        await Future<void>.delayed(delayPerLine);
      }
      if (aborted || controller.isClosed) break;
      controller.add(utf8.encode('$line\n'));
    }
    if (!controller.isClosed) {
      await controller.close();
    }
  }());

  return CloudHttpStreamResponse(
    statusCode: statusCode,
    headers: const {'content-type': 'text/event-stream; charset=utf-8'},
    bodyStream: controller.stream,
    abort: () {
      aborted = true;
      if (!controller.isClosed) {
        unawaited(controller.close());
      }
    },
  );
}

void main() {
  final validConfig = CloudLlmConfig.fromSupabase(
    supabaseUrl: 'https://demo-project.supabase.co',
    anonKey: 'sb_anon_demo_key',
    requestTimeout: const Duration(seconds: 5),
    chunkIdleTimeout: const Duration(seconds: 2),
  );

  runLlmPortContractTests(
    group: group,
    test: test,
    createUnloadedPort: () async => CloudLlmAdapter(
      config: validConfig,
      transport: _FakeCloudHttpTransport(
        onPost: (_) async => _sseResponse([
          'data: {"delta":"Bonjour ","done":false}',
          'data: {"delta":"cloud.","done":false}',
          'data: {"delta":"","done":true,"server_duration_ms":37}',
        ]),
      ),
    ),
    createReadyPort: () async => CloudLlmAdapter(
      config: validConfig,
      initiallyLoaded: true,
      transport: _FakeCloudHttpTransport(
        onPost: (_) async => _sseResponse([
          'data: {"delta":"Bonjour ","done":false}',
          'data: {"delta":"cloud.","done":false}',
          'data: {"delta":"","done":true,"server_duration_ms":37}',
        ]),
      ),
    ),
    createSlowCancellablePort: () async => CloudLlmAdapter(
      config: validConfig,
      initiallyLoaded: true,
      transport: _FakeCloudHttpTransport(
        onPost: (_) async => _sseResponse(
          [
            'data: {"delta":"Chunk 1 ","done":false}',
            'data: {"delta":"Chunk 2 ","done":false}',
            'data: {"delta":"","done":true,"server_duration_ms":80}',
          ],
          delayPerLine: const Duration(milliseconds: 60),
        ),
      ),
    ),
    createFailingPort: () async => CloudLlmAdapter(
      config: validConfig,
      initiallyLoaded: true,
      transport: _FakeCloudHttpTransport(
        onPost: (_) async => throw const SocketException('Network down'),
      ),
    ),
    disposePort: (port) => (port as CloudLlmAdapter).dispose(),
  );

  group('CloudLlmAdapter details & security', () {
    test('CloudLlmConfig validates placeholders and builds proxy URL', () {
      expect(validConfig.isValid, isTrue);
      expect(
        validConfig.endpointUri.toString(),
        equals('https://demo-project.supabase.co/functions/v1/llm-proxy'),
      );

      final placeholder = CloudLlmConfig.fromSupabase(
        supabaseUrl: 'https://YOUR_PROJECT_REF.supabase.co',
        anonKey: 'YOUR_SUPABASE_ANON_KEY_HERE',
      );
      expect(placeholder.isValid, isFalse);

      final adapter = CloudLlmAdapter(config: placeholder);
      expect(adapter.preload(), completion(isA<Err<void>>()));
    });

    test(
      'blocks sensitive prompts and illegal enableThinking with zero network',
      () async {
      final transport = _FakeCloudHttpTransport(
        onPost: (_) async => _sseResponse([
          'data: {"delta":"never","done":true}',
        ]),
      );
      final adapter = CloudLlmAdapter(
        config: validConfig,
        transport: transport,
        initiallyLoaded: true,
      );

      final sensitiveEvents = await adapter
          .generate(
            const Prompt(
              systemPrompt: 'sys',
              userMessage: 'Mon email est test@example.com',
              containsSensitiveData: true,
            ),
            const GenerationParams(
              maxTokens: 32,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      expect(
        sensitiveEvents.single.failureOrNull,
        isA<PrivacyViolationFailure>(),
      );

      final thinkingEvents = await adapter
          .generate(
            const Prompt(systemPrompt: 'sys', userMessage: 'Question neutre'),
            const _IllegalThinkingParams(),
            CancelToken(),
          )
          .toList();
      expect(thinkingEvents.single.failureOrNull, isA<ValidationFailure>());
      expect(transport.requests, isEmpty);
    });

    test(
      'emits serverDurationMs and handles mid-stream socket cut cleanly',
      () async {
      final cutController = StreamController<List<int>>();
      final adapter = CloudLlmAdapter(
        config: validConfig,
        initiallyLoaded: true,
        transport: _FakeCloudHttpTransport(
          onPost: (req) async {
            final jsonBody = jsonDecode(utf8.decode(req.bodyBytes))
                as Map<String, Object?>;
            expect(jsonBody['enable_thinking'], isFalse);
            expect(jsonBody['contains_sensitive_data'], isFalse);
            expect(req.headers['apikey'], equals('sb_anon_demo_key'));

            unawaited(() async {
              cutController.add(
                utf8.encode('data: {"delta":"Début ","done":false}\n'),
              );
              await Future<void>.delayed(const Duration(milliseconds: 5));
              cutController.addError(const SocketException('TCP reset'));
              await cutController.close();
            }());

            return CloudHttpStreamResponse(
              statusCode: 200,
              headers: const {'content-type': 'text/event-stream'},
              bodyStream: cutController.stream,
              abort: () {},
            );
          },
        ),
      );

      final events = await adapter
          .generate(
            const Prompt(systemPrompt: 'sys', userMessage: 'Explique UDP'),
            const GenerationParams(
              maxTokens: 64,
              contextSize: 512,
              threads: 4,
            ),
            CancelToken(),
          )
          .toList();

      expect(events, hasLength(2));
      expect(events[0].valueOrNull?.text, equals('Début '));
      expect(events[1].failureOrNull, isA<NetworkFailure>());
    });

    test(
      'maps HTTP 404, 429, 401, 503 and omits Bearer for sb_publishable_ keys',
      () async {
      final capturedHeaders = <Map<String, String>>[];
      final pubAdapter = CloudLlmAdapter(
        config: CloudLlmConfig.fromSupabase(
          supabaseUrl: 'https://proj.supabase.co',
          anonKey: 'sb_publishable_demo_public_key',
        ),
        initiallyLoaded: true,
        transport: _FakeCloudHttpTransport(
          onPost: (req) async {
            capturedHeaders.add(req.headers);
            return _sseResponse(const [], statusCode: 404);
          },
        ),
      );
      final pubEvents = await pubAdapter
          .generate(
            const Prompt(systemPrompt: 'sys', userMessage: 'Ping'),
            const GenerationParams(
              maxTokens: 32,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      expect(capturedHeaders.single['apikey'],
          equals('sb_publishable_demo_public_key'));
      expect(capturedHeaders.single.containsKey('authorization'), isFalse);
      expect(pubEvents.single.failureOrNull?.message, contains('404'));

      for (final code in [429, 401, 503]) {
        final adapter = CloudLlmAdapter(
          config: validConfig,
          initiallyLoaded: true,
          transport: _FakeCloudHttpTransport(
            onPost: (_) async => _sseResponse(const [], statusCode: code),
          ),
        );
        final events = await adapter
            .generate(
              const Prompt(systemPrompt: 'sys', userMessage: 'Ping'),
              const GenerationParams(
                maxTokens: 32,
                contextSize: 512,
                threads: 2,
              ),
              CancelToken(),
            )
            .toList();
        expect(events.single.failureOrNull, isA<NetworkFailure>());
      }

      // Premature EOF without done=true after 1 partial token.
      final prematureAdapter = CloudLlmAdapter(
        config: validConfig,
        initiallyLoaded: true,
        transport: _FakeCloudHttpTransport(
          onPost: (_) async => _sseResponse([
            'data: {"delta":"Partiel","done":false}',
          ]),
        ),
      );
      final prematureEvents = await prematureAdapter
          .generate(
            const Prompt(systemPrompt: 'sys', userMessage: 'Ping'),
            const GenerationParams(
              maxTokens: 32,
              contextSize: 512,
              threads: 2,
            ),
            CancelToken(),
          )
          .toList();
      expect(prematureEvents.last.failureOrNull, isA<NetworkFailure>());
    });

    test(
      'DartIoCloudHttpTransport streams real loopback HTTP SSE and JSON',
      () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var modeJson = false;
      server.listen((httpReq) async {
        final reqBody = await utf8.decoder.bind(httpReq).join();
        final decoded = jsonDecode(reqBody) as Map<String, Object?>;
        expect(httpReq.headers.value('apikey'), equals('anon_loopback'));
        expect(decoded['enable_thinking'], isFalse);

        if (modeJson) {
          httpReq.response.statusCode = 200;
          httpReq.response.headers.contentType = ContentType.json;
          httpReq.response.headers.set('x-edge-server-duration-ms', '51');
          httpReq.response.write(
            jsonEncode({
              'text': 'Réponse JSON cloud.',
              'server_duration_ms': 51,
            }),
          );
          await httpReq.response.close();
          return;
        }

        httpReq.response.statusCode = 200;
        httpReq.response.headers.set('content-type', 'text/event-stream');
        httpReq.response.write('data: {"delta":"Salut ","done":false}\n\n');
        await httpReq.response.flush();
        httpReq.response.write(
          'data: {"delta":"","done":true,"server_duration_ms":42}\n\n',
        );
        await httpReq.response.close();
      });

      final cfg = CloudLlmConfig(
        endpointUri: Uri.parse(
          'http://127.0.0.1:${server.port}/functions/v1/llm-proxy',
        ),
        anonKey: 'anon_loopback',
      );
      final adapter = CloudLlmAdapter(config: cfg, initiallyLoaded: true);
      addTearDown(adapter.dispose);

      const prompt = Prompt(systemPrompt: 'sys', userMessage: 'Bonjour');
      const params = GenerationParams(
        maxTokens: 32,
        contextSize: 512,
        threads: 4,
      );

      final sseEvents = await adapter
          .generate(prompt, params, CancelToken())
          .toList();
      expect(sseEvents.every((e) => e.isSuccess), isTrue);
      expect(
        sseEvents.map((e) => e.valueOrNull!.text).join(),
        equals('Salut '),
      );
      expect(sseEvents.last.valueOrNull?.isFinal, isTrue);
      expect(sseEvents.last.valueOrNull?.serverDurationMs, equals(42));

      modeJson = true;
      final jsonEvents = await adapter
          .generate(prompt, params, CancelToken())
          .toList();
      expect(
        jsonEvents.single.valueOrNull?.text,
        equals('Réponse JSON cloud.'),
      );
      expect(jsonEvents.single.valueOrNull?.serverDurationMs, equals(51));
    });
  });

  group('CloudLlmAdapter unconfigured proxy', () {
    const prompt = Prompt(systemPrompt: 'sys', userMessage: 'Ping');
    const params = GenerationParams(
      maxTokens: 32,
      contextSize: 512,
      threads: 2,
    );

    CloudHttpStreamResponse jsonResponse(
      int statusCode,
      Map<String, Object?> body,
    ) =>
        CloudHttpStreamResponse(
          statusCode: statusCode,
          headers: const {'content-type': 'application/json'},
          bodyStream: Stream.value(utf8.encode(jsonEncode(body))),
          abort: () {},
        );

    test('503 cloud_llm_unconfigured disables further cloud requests',
        () async {
      final transport = _FakeCloudHttpTransport(
        onPost: (_) async =>
            jsonResponse(503, {'error': 'cloud_llm_unconfigured'}),
      );
      final adapter = CloudLlmAdapter(
        config: validConfig,
        initiallyLoaded: true,
        transport: transport,
      );
      final changes = <bool>[];
      final sub = adapter.configuredChanges.listen(changes.add);

      final first =
          await adapter.generate(prompt, params, CancelToken()).toList();
      expect(first.single.failureOrNull, isA<ModelNotReadyFailure>());
      expect(adapter.isConfigured, isFalse);
      expect(adapter.isLoaded, isFalse);

      final second =
          await adapter.generate(prompt, params, CancelToken()).toList();
      expect(second.single.failureOrNull, isA<ModelNotReadyFailure>());
      expect(transport.requests, hasLength(1));

      await pumpEventQueue();
      expect(changes, equals([false]));
      await sub.cancel();
    });

    test('preload probe marks the cloud unconfigured without an LLM call',
        () async {
      final transport = _FakeCloudHttpTransport(
        onPost: (_) async =>
            jsonResponse(503, {'error': 'cloud_llm_unconfigured'}),
      );
      final adapter = CloudLlmAdapter(
        config: validConfig,
        transport: transport,
        probeOnPreload: true,
      );

      final res = await adapter.preload();

      expect(res.failureOrNull, isA<ModelNotReadyFailure>());
      expect(adapter.isConfigured, isFalse);
      final sent = transport.requests.single.bodyBytes;
      final body = jsonDecode(utf8.decode(sent));
      expect(body, equals({'probe': true}));
    });

    test('probe answered by an older proxy keeps the cloud available',
        () async {
      final adapter = CloudLlmAdapter(
        config: validConfig,
        transport: _FakeCloudHttpTransport(
          onPost: (_) async =>
              jsonResponse(400, {'error': 'empty_user_message'}),
        ),
        probeOnPreload: true,
      );

      expect((await adapter.preload()).isSuccess, isTrue);
      expect(adapter.isConfigured, isTrue);
      expect(adapter.isLoaded, isTrue);
    });

    test('probe network error keeps the cloud available', () async {
      final adapter = CloudLlmAdapter(
        config: validConfig,
        transport: _FakeCloudHttpTransport(
          onPost: (_) async => throw const SocketException('offline'),
        ),
        probeOnPreload: true,
      );

      expect((await adapter.preload()).isSuccess, isTrue);
      expect(adapter.isConfigured, isTrue);
    });
  });
}
