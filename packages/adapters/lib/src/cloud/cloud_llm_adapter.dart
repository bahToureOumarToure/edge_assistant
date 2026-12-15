/// HTTP SSE adapter calling Supabase Edge Function `llm-proxy` (Increment I5).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:domain/domain.dart';
import 'package:flutter/foundation.dart';

/// Public client configuration targeting the Supabase `llm-proxy` function.
///
/// Carries only the public project endpoint and Supabase `anon` key. Cloud LLM
/// provider API keys live strictly in server-side Edge Function secrets.
@immutable
class CloudLlmConfig {
  /// Creates a [CloudLlmConfig].
  const new({
    required this.endpointUri,
    required this.anonKey,
    this.requestTimeout = const Duration(seconds: 15),
    this.chunkIdleTimeout = const Duration(seconds: 10),
  });

  /// Builds a [CloudLlmConfig] targeting `<supabaseUrl>/functions/v1/<slug>`.
  factory fromSupabase({
    required String supabaseUrl,
    required String anonKey,
    String functionSlug = 'llm-proxy',
    Duration requestTimeout = const Duration(seconds: 15),
    Duration chunkIdleTimeout = const Duration(seconds: 10),
  }) {
    final trimmed = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final slug =
        functionSlug.trim().isEmpty ? 'llm-proxy' : functionSlug.trim();
    final parsed = Uri.tryParse('$trimmed/functions/v1/$slug') ?? Uri();
    return CloudLlmConfig(
      endpointUri: parsed,
      anonKey: anonKey.trim(),
      requestTimeout: requestTimeout,
      chunkIdleTimeout: chunkIdleTimeout,
    );
  }

  /// HTTPS endpoint of the `llm-proxy` Supabase Edge Function.
  final Uri endpointUri;

  /// Public Supabase `anon` key (`apikey` / `Authorization` header).
  final String anonKey;

  /// Connection + response-header timeout.
  final Duration requestTimeout;

  /// Maximum idle gap between consecutive SSE chunks.
  final Duration chunkIdleTimeout;

  /// Whether [endpointUri] and [anonKey] contain non-placeholder values.
  bool get isValid {
    final rawUri = endpointUri.toString();
    final validScheme =
        endpointUri.scheme == 'https' || endpointUri.scheme == 'http';
    if (!validScheme || endpointUri.host.isEmpty) return false;
    if (rawUri.contains('YOUR_PROJECT_REF')) return false;
    if (anonKey.trim().isEmpty) return false;
    if (anonKey.contains('YOUR_SUPABASE_ANON_KEY_HERE')) return false;
    return true;
  }
}

/// Streaming HTTP response returned by [CloudHttpTransport.postStream].
class CloudHttpStreamResponse {
  /// Creates a [CloudHttpStreamResponse].
  const new({
    required this.statusCode,
    required this.headers,
    required this.bodyStream,
    required this.abort,
  });

  /// HTTP status code returned by the proxy.
  final int statusCode;

  /// Lowercase response headers.
  final Map<String, String> headers;

  /// Raw UTF-8 response byte stream.
  final Stream<List<int>> bodyStream;

  /// Aborts the underlying HTTP connection immediately on cancellation.
  final void Function() abort;
}

/// Abstract streaming POST transport enabling deterministic contract tests.
abstract interface class CloudHttpTransport {
  /// Sends a JSON POST request and streams the response body.
  Future<CloudHttpStreamResponse> postStream({
    required Uri uri,
    required Map<String, String> headers,
    required List<int> bodyBytes,
    required Duration timeout,
  });

  /// Releases underlying sockets/clients.
  Future<void> close();
}

/// Default `dart:io` [HttpClient] implementation of [CloudHttpTransport].
class DartIoCloudHttpTransport implements CloudHttpTransport {
  /// Creates a [DartIoCloudHttpTransport].
  new({HttpClient? httpClient})
      : _client = httpClient ?? HttpClient(),
        _ownsClient = httpClient == null;

  final HttpClient _client;
  final bool _ownsClient;

  @override
  Future<CloudHttpStreamResponse> postStream({
    required Uri uri,
    required Map<String, String> headers,
    required List<int> bodyBytes,
    required Duration timeout,
  }) async {
    _client.connectionTimeout = timeout;
    final request = await _client.openUrl('POST', uri).timeout(timeout);
    headers.forEach(request.headers.set);
    request.add(bodyBytes);
    final response = await request.close().timeout(timeout);

    final normalizedHeaders = <String, String>{};
    response.headers.forEach((name, values) {
      if (values.isNotEmpty) {
        normalizedHeaders[name.toLowerCase()] = values.join(', ');
      }
    });

    return CloudHttpStreamResponse(
      statusCode: response.statusCode,
      headers: normalizedHeaders,
      bodyStream: response,
      abort: request.abort,
    );
  }

  @override
  Future<void> close() async {
    if (_ownsClient) {
      _client.close(force: true);
    }
  }
}

/// Streaming [LlmPort] communicating with the `llm-proxy` Edge Function.
class CloudLlmAdapter implements LlmPort {
  /// Creates a [CloudLlmAdapter].
  ///
  /// With [probeOnPreload], [preload] asks the proxy (`{"probe": true}`, no
  /// LLM call) whether a cloud backend is configured server-side.
  new({
    required this._config,
    CloudHttpTransport? transport,
    bool initiallyLoaded = false,
    this.probeOnPreload = false,
  }) : _transport = transport ?? DartIoCloudHttpTransport(),
       _isLoaded = initiallyLoaded;

  /// Error code returned by `llm-proxy` when no cloud LLM is configured.
  static const String unconfiguredErrorCode = 'cloud_llm_unconfigured';

  static const Duration _probeTimeout = Duration(seconds: 5);

  final CloudLlmConfig _config;
  final CloudHttpTransport _transport;
  bool _isLoaded;
  bool _isConfigured = true;
  final StreamController<bool> _configuredChanges =
      StreamController<bool>.broadcast();

  /// Whether [preload] checks the server-side configuration first.
  final bool probeOnPreload;

  @override
  bool get isLoaded => _isLoaded;

  /// Whether the proxy has a cloud backend configured.
  ///
  /// Starts `true` and becomes `false` as soon as the proxy reports
  /// [unconfiguredErrorCode]; it then stays `false` for the app session, so
  /// no further request is sent to a proxy that cannot answer.
  bool get isConfigured => _isConfigured;

  /// Emits the new [isConfigured] value whenever it changes.
  Stream<bool> get configuredChanges => _configuredChanges.stream;

  @override
  Future<Result<void>> preload() async {
    if (!_config.isValid) {
      _isLoaded = false;
      return const Err(
        ModelNotReadyFailure(
          message: 'Configuration Supabase llm-proxy absente ou incomplète.',
        ),
      );
    }
    if (probeOnPreload && _isConfigured) {
      await _probeServerConfiguration();
    }
    if (!_isConfigured) {
      _isLoaded = false;
      return const Err(_unconfiguredFailure);
    }
    _isLoaded = true;
    return const Success(null);
  }

  static const ModelNotReadyFailure _unconfiguredFailure =
      ModelNotReadyFailure(
        message: 'Aucun LLM cloud configuré sur le serveur (llm-proxy).',
      );

  void _markUnconfigured() {
    _isLoaded = false;
    if (!_isConfigured) return;
    _isConfigured = false;
    if (!_configuredChanges.isClosed) {
      _configuredChanges.add(false);
    }
  }

  /// Best-effort probe: only an explicit "not configured" answer changes
  /// state. Older proxies without probe support, timeouts or offline errors
  /// leave the adapter as it was (runtime 503 detection still applies).
  Future<void> _probeServerConfiguration() async {
    CloudHttpStreamResponse? response;
    try {
      response = await _transport.postStream(
        uri: _config.endpointUri,
        headers: _buildHeaders(),
        bodyBytes: utf8.encode(jsonEncode({'probe': true})),
        timeout: _probeTimeout,
      );
      final body = await _readSmallBody(response);
      final error = body['error'];
      if (error == unconfiguredErrorCode ||
          (response.statusCode == 200 && body['configured'] == false)) {
        _markUnconfigured();
      }
    } on Object {
      // Offline or unreachable proxy: availability rules handle it later.
    } finally {
      response?.abort();
    }
  }

  Future<Map<String, Object?>> _readSmallBody(
    CloudHttpStreamResponse response,
  ) async {
    try {
      final raw = await utf8.decoder
          .bind(response.bodyStream)
          .join()
          .timeout(_probeTimeout);
      final decoded = jsonDecode(raw);
      if (decoded is Map<Object?, Object?>) {
        return decoded.cast<String, Object?>();
      }
    } on Object {
      // Non-JSON or truncated body: treated as no information.
    }
    return const {};
  }

  Map<String, String> _buildHeaders() => <String, String>{
    'apikey': _config.anonKey,
    if (!_config.anonKey.startsWith('sb_publishable_'))
      'authorization': 'Bearer ${_config.anonKey}',
    'content-type': 'application/json',
    'accept': 'text/event-stream, application/json',
  };

  @override
  Stream<Result<Token>> generate(
    Prompt prompt,
    GenerationParams params,
    CancelToken cancelToken,
  ) async* {
    if (prompt.containsSensitiveData) {
      yield const Err(
        PrivacyViolationFailure(
          message: 'Le proxy cloud refuse toute requête contenant des données '
              'personnelles.',
        ),
      );
      return;
    }

    if (params.enableThinking) {
      yield const Err(
        ValidationFailure(
          message: 'Le mode réflexion du LLM est interdit.',
        ),
      );
      return;
    }

    if (params.maxTokens <= 0) {
      yield const Err(
        ValidationFailure(
          message: 'Le nombre maximal de jetons doit être positif.',
        ),
      );
      return;
    }

    if (!_isLoaded || !_config.isValid) {
      yield const Err(
        ModelNotReadyFailure(
          message: 'Adaptateur LLM cloud non initialisé.',
        ),
      );
      return;
    }

    if (cancelToken.isCancelled) {
      yield const Err(CancelledFailure());
      return;
    }

    final sw = Stopwatch()..start();
    CloudHttpStreamResponse? activeResponse;
    StreamIterator<String>? lineIterator;
    var abortedByCancel = false;

    final removeCancelListener = cancelToken.onCancel(() {
      abortedByCancel = true;
      activeResponse?.abort();
      final it = lineIterator;
      if (it != null) {
        unawaited(it.cancel());
      }
    });

    try {
      final bodyBytes = utf8.encode(
        jsonEncode({
          'system_prompt': prompt.systemPrompt,
          'user_message': prompt.userMessage,
          'max_tokens': params.maxTokens,
          'context_size': params.contextSize,
          'temperature': params.temperature,
          'stream': true,
          'enable_thinking': false,
          'contains_sensitive_data': false,
        }),
      );

      final headers = _buildHeaders();

      final response = await _transport.postStream(
        uri: _config.endpointUri,
        headers: headers,
        bodyBytes: bodyBytes,
        timeout: _config.requestTimeout,
      );
      activeResponse = response;

      if (cancelToken.isCancelled || abortedByCancel) {
        response.abort();
        yield const Err(CancelledFailure());
        return;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 503) {
          final body = await _readSmallBody(response);
          if (body['error'] == unconfiguredErrorCode) {
            response.abort();
            _markUnconfigured();
            yield const Err(_unconfiguredFailure);
            return;
          }
        }
        response.abort();
        yield Err(_mapHttpFailure(response.statusCode));
        return;
      }

      final contentType =
          (response.headers['content-type'] ?? '').toLowerCase();
      final isJsonFallback =
          contentType.contains('application/json') &&
          !contentType.contains('text/event-stream');

      if (isJsonFallback) {
        final rawText = await utf8.decoder
            .bind(response.bodyStream)
            .join()
            .timeout(_config.chunkIdleTimeout);
        if (cancelToken.isCancelled || abortedByCancel) {
          yield const Err(CancelledFailure());
          return;
        }
        final decoded = jsonDecode(rawText);
        if (decoded is! Map<Object?, Object?>) {
          yield const Err(
            NetworkFailure(message: 'Réponse JSON cloud invalide.'),
          );
          return;
        }
        final map = decoded.cast<String, Object?>();
        final text = map['text'] as String? ?? '';
        final serverMs =
            (map['server_duration_ms'] as num?)?.toInt() ??
            int.tryParse(
              response.headers['x-edge-server-duration-ms'] ?? '',
            );
        if (text.trim().isEmpty) {
          yield const Err(
            InferenceFailure(message: 'Réponse cloud vide.'),
          );
          return;
        }
        yield Success(
          Token(
            text: text,
            index: 0,
            isFinal: true,
            elapsedMs: sw.elapsedMilliseconds,
            serverDurationMs: serverMs,
          ),
        );
        return;
      }

      final lines = const LineSplitter().bind(
        utf8.decoder.bind(response.bodyStream),
      );
      lineIterator = StreamIterator<String>(lines);

      var nextIndex = 0;
      var sawFinal = false;
      var lastEventIsError = false;
      int? lastServerDurationMs;

      while (await lineIterator.moveNext().timeout(_config.chunkIdleTimeout)) {
        if (cancelToken.isCancelled || abortedByCancel) {
          yield const Err(CancelledFailure());
          return;
        }

        final line = lineIterator.current.trim();
        if (line.isEmpty || line.startsWith(':')) continue;

        if (line.startsWith('event:')) {
          final eventName = line.substring(6).trim().toLowerCase();
          lastEventIsError = eventName == 'error';
          continue;
        }

        if (!line.startsWith('data:')) continue;
        final rawData = line.substring(5).trim();
        if (rawData.isEmpty) continue;

        if (rawData == '[DONE]') {
          if (!sawFinal && nextIndex > 0) {
            sawFinal = true;
            yield Success(
              Token(
                text: '',
                index: nextIndex++,
                isFinal: true,
                elapsedMs: sw.elapsedMilliseconds,
                serverDurationMs: lastServerDurationMs,
              ),
            );
          }
          break;
        }

        final decoded = jsonDecode(rawData);
        if (decoded is! Map<Object?, Object?>) continue;
        final payload = decoded.cast<String, Object?>();

        final errorCode = payload['error'] as String?;
        if (lastEventIsError || errorCode != null) {
          yield Err(
            NetworkFailure(
              message: errorCode == 'upstream_stream_interrupted'
                  ? 'Flux cloud interrompu en cours de génération.'
                  : 'Erreur proxy cloud ($errorCode).',
            ),
          );
          return;
        }

        final serverMs = (payload['server_duration_ms'] as num?)?.toInt();
        if (serverMs != null) {
          lastServerDurationMs = serverMs;
        }
        final delta = payload['delta'] as String? ?? '';
        final done = payload['done'] as bool? ?? false;

        if (done) {
          sawFinal = true;
          yield Success(
            Token(
              text: delta,
              index: nextIndex++,
              isFinal: true,
              elapsedMs: sw.elapsedMilliseconds,
              serverDurationMs: lastServerDurationMs,
            ),
          );
          break;
        }

        if (delta.isNotEmpty) {
          yield Success(
            Token(
              text: delta,
              index: nextIndex++,
              elapsedMs: sw.elapsedMilliseconds,
              serverDurationMs: serverMs,
            ),
          );
        }
      }

      if (cancelToken.isCancelled || abortedByCancel) {
        yield const Err(CancelledFailure());
        return;
      }

      if (!sawFinal) {
        if (nextIndex > 0) {
          yield const Err(
            NetworkFailure(
              message: 'Connexion cloud coupée avant fin du stream.',
            ),
          );
        } else {
          yield const Err(
            NetworkFailure(message: 'Flux cloud vide ou fermé prématurément.'),
          );
        }
      }
    } on TimeoutException catch (err) {
      if (cancelToken.isCancelled || abortedByCancel) {
        yield const Err(CancelledFailure());
      } else {
        yield Err(
          NetworkFailure(
            message: 'Délai dépassé sur le proxy cloud.',
            cause: err,
          ),
        );
      }
    } on Object catch (err) {
      if (cancelToken.isCancelled || abortedByCancel) {
        yield const Err(CancelledFailure());
      } else {
        yield Err(
          NetworkFailure(
            message: 'Échec réseau lors de la requête cloud.',
            cause: err,
          ),
        );
      }
    } finally {
      sw.stop();
      removeCancelListener();
      if (lineIterator != null) {
        unawaited(lineIterator.cancel());
      }
    }
  }

  /// Releases underlying transport sockets and the status stream.
  Future<void> dispose() async {
    await _configuredChanges.close();
    await _transport.close();
  }

  NetworkFailure _mapHttpFailure(int statusCode) {
    if (statusCode == 404) {
      return const NetworkFailure(
        message: 'Fonction proxy cloud introuvable (HTTP 404) : déployer '
            'llm-proxy sur Supabase.',
      );
    }
    if (statusCode == 503) {
      return const NetworkFailure(
        message: 'Service LLM cloud momentanément indisponible (HTTP 503).',
      );
    }
    if (statusCode == 429) {
      return const NetworkFailure(
        message: 'Quota requêtes cloud atteint (HTTP 429).',
      );
    }
    if (statusCode == 401 || statusCode == 403) {
      return NetworkFailure(
        message: 'Authentification proxy cloud refusée (HTTP $statusCode).',
      );
    }
    return NetworkFailure(
      message: 'Erreur proxy cloud (HTTP $statusCode).',
    );
  }
}
