/// `LlmPort` decorator caching deterministic, non-sensitive responses.
library;

import 'dart:async';
import 'dart:convert';

import 'package:domain/domain.dart';

/// Wraps an [LlmPort] with persistent [CachePort] lookup & population.
///
/// Strictly bypasses the cache when:
/// - [Prompt.containsSensitiveData] is `true` ;
/// - [AppMode.test] is active (benchmarks must hit the real engine) ;
/// - [GenerationParams.temperature] exceeds `0.3` (unstable sampling).
class CachedLlmPort implements LlmPort {
  /// Creates a [CachedLlmPort].
  const new({
    required this._delegate,
    required this._cachePort,
    required this._configPort,
    this.provenance = Provenance.local,
  });

  final LlmPort _delegate;
  final CachePort _cachePort;
  final ConfigPort _configPort;

  /// Cache namespace distinguishing local vs cloud model outputs.
  final Provenance provenance;

  @override
  bool get isLoaded => _delegate.isLoaded;

  @override
  Future<Result<void>> preload() => _delegate.preload();

  @override
  Stream<Result<Token>> generate(
    Prompt prompt,
    GenerationParams params,
    CancelToken cancelToken,
  ) async* {
    if (cancelToken.isCancelled) {
      yield const Err(CancelledFailure());
      return;
    }

    final cfgRes = await _configPort.current();
    final config = cfgRes.valueOrNull ?? const Config();
    final cacheEligible =
        !prompt.containsSensitiveData &&
        config.mode != AppMode.test &&
        params.temperature <= 0.3;

    final cacheKey = cacheEligible
        ? _buildCacheKey(config: config, prompt: prompt, params: params)
        : null;

    if (cacheKey != null) {
      final cachedRes = await _cachePort.read(cacheKey);
      if (cachedRes case Success<String?>(:final value)) {
        if (value != null && value.isNotEmpty) {
          yield Success(
            Token(
              text: value,
              index: 0,
              isFinal: true,
              provenance: provenance == Provenance.cloud
                  ? Provenance.cloud
                  : null,
            ),
          );
          return;
        }
      }
    }

    final buffer = StringBuffer();
    var hadFailure = false;
    var sawFallback = false;
    final iterator = StreamIterator<Result<Token>>(
      _delegate.generate(prompt, params, cancelToken),
    );
    try {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        switch (chunk) {
          case Success<Token>(:final value):
            if (value.provenance == Provenance.fallback && !sawFallback) {
              sawFallback = true;
              buffer.clear();
            }
            buffer.write(value.text);
            yield chunk;
          case Err<Token>():
            hadFailure = true;
            yield chunk;
        }
        if (hadFailure) break;
      }
    } finally {
      unawaited(iterator.cancel());
    }

    final text = buffer.toString();
    if (cacheKey != null &&
        !hadFailure &&
        !sawFallback &&
        !cancelToken.isCancelled &&
        text.trim().isNotEmpty) {
      await _cachePort.write(cacheKey, text);
    }
  }

  String _buildCacheKey({
    required Config config,
    required Prompt prompt,
    required GenerationParams params,
  }) {
    final model = provenance == Provenance.cloud
        ? config.cloudModelName
        : config.localModelName;
    final quant = provenance == Provenance.cloud
        ? config.cloudQuantization
        : config.localQuantization;
    final payload =
        '${provenance.name}|$model|$quant|'
        '${params.maxTokens}|${params.contextSize}|'
        '${params.temperature.toStringAsFixed(2)}|'
        '${params.repeatPenalty.toStringAsFixed(2)}|'
        '${prompt.systemPrompt}\u0000${prompt.userMessage}';
    final bytes = utf8.encode(payload);
    final h1 = _fnv1a32(bytes, 0x811c9dc5);
    final h2 = _fnv1a32(bytes.reversed, 0x050c5d1f);
    return 'llm_${provenance.name}_${bytes.length}_${h1.toRadixString(16)}_'
        '${h2.toRadixString(16)}';
  }

  int _fnv1a32(Iterable<int> bytes, int offsetBasis) {
    var hash = offsetBasis;
    const prime = 0x01000193;
    for (final byte in bytes) {
      hash ^= byte;
      hash = (hash * prime) & 0xffffffff;
    }
    return hash;
  }
}
