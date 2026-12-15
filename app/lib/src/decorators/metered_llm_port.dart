/// `LlmPort` decorator recording telemetry without timing SQLite/network I/O.
library;

import 'dart:async';
import 'dart:convert';

import 'package:domain/domain.dart';

/// Wraps an [LlmPort] to capture timing and thermal metrics after inference.
///
/// The [Stopwatch] wraps solely the inference stream (`_delegate.generate`) and
/// explicitly stops **before** [MetricsPort.record] runs (section 3.5).
class MeteredLlmPort implements LlmPort {
  /// Creates a [MeteredLlmPort].
  const new({
    required this._delegate,
    required this._metricsPort,
    required this._deviceStatePort,
    required this._configPort,
    this.provenance = Provenance.local,
    this._shouldSkipRecord,
    UuidV7 Function()? idGenerator,
  }) : _idGenerator = idGenerator ?? UuidV7.generate;

  final LlmPort _delegate;
  final MetricsPort _metricsPort;
  final DeviceStatePort _deviceStatePort;
  final ConfigPort _configPort;

  /// Execution provenance attributed to measurements from [_delegate].
  final Provenance provenance;

  final bool Function()? _shouldSkipRecord;
  final UuidV7 Function() _idGenerator;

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
    // Read state & config BEFORE starting inference stopwatch.
    final stateRes = await _deviceStatePort.current();
    final deviceState =
        stateRes.valueOrNull ??
        const DeviceState(
          network: NetworkType.wifi,
          thermal: ThermalState.normal,
          freeRamMb: 4096,
        );
    final cfgRes = await _configPort.current();
    final config = cfgRes.valueOrNull ?? const Config();

    final attemptedCloud =
        provenance == Provenance.cloud &&
        !prompt.containsSensitiveData &&
        deviceState.isCloudReachable;
    final bytesSentToCloud = attemptedCloud
        ? utf8.encode(prompt.systemPrompt).length +
              utf8.encode(prompt.userMessage).length
        : 0;
    final routingRule =
        prompt.routingRule ??
        _inferRoutingRule(
          prompt: prompt,
          deviceState: deviceState,
          isCloud: provenance == Provenance.cloud,
        );

    final sw = Stopwatch()..start();
    var effectiveProvenance = provenance;
    int? firstTokenMs;
    var generatedTokens = 0;
    int? serverDurationMs;
    var hadFailure = false;

    final iterator = StreamIterator<Result<Token>>(
      _delegate.generate(prompt, params, cancelToken),
    );
    try {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        switch (chunk) {
          case Success<Token>(:final value):
            if (value.provenance == Provenance.fallback &&
                effectiveProvenance != Provenance.fallback) {
              effectiveProvenance = Provenance.fallback;
              generatedTokens = 0;
              firstTokenMs = null;
              serverDurationMs = null;
            }
            if (value.text.isNotEmpty && firstTokenMs == null) {
              firstTokenMs = sw.elapsedMilliseconds;
            }
            if (value.serverDurationMs != null &&
                effectiveProvenance != Provenance.fallback) {
              serverDurationMs = value.serverDurationMs;
            }
            generatedTokens++;
            yield chunk;
          case Err<Token>():
            hadFailure = true;
            yield chunk;
        }
        if (hadFailure) break;
      }
    } finally {
      sw.stop();
      unawaited(iterator.cancel());
    }

    if (hadFailure || (_shouldSkipRecord?.call() ?? false)) {
      return;
    }

    final totalMs = sw.elapsedMilliseconds;
    final firstMs = firstTokenMs ?? totalMs;
    final genMs = totalMs - firstMs;
    final tps = generatedTokens <= 0
        ? 0.0
        : (genMs > 0
              ? generatedTokens * 1000 / genMs
              : (totalMs > 0 ? generatedTokens * 1000 / totalMs : 0.0));

    final isFallback = effectiveProvenance == Provenance.fallback;
    final isCloudEffective = effectiveProvenance == Provenance.cloud;

    final measurement = Measurement(
      id: _idGenerator(),
      useCase: UseCaseType.askQuestion,
      provenance: effectiveProvenance,
      model: isCloudEffective ? config.cloudModelName : config.localModelName,
      quantization: isCloudEffective
          ? config.cloudQuantization
          : config.localQuantization,
      threads: params.threads,
      firstTokenMs: firstMs,
      totalMs: totalMs,
      generatedTokens: generatedTokens,
      tokensPerSecond: tps,
      serverDurationMs: isFallback ? null : serverDurationMs,
      network: deviceState.network,
      thermal: deviceState.thermal,
      routingRule: isFallback ? RoutingRule.availability : routingRule,
      bytesSentToCloud: bytesSentToCloud,
    );

    // SQLite / outbox I/O executes strictly after sw.stop().
    await _metricsPort.record(measurement);
  }

  RoutingRule _inferRoutingRule({
    required Prompt prompt,
    required DeviceState deviceState,
    required bool isCloud,
  }) {
    if (prompt.containsSensitiveData) return RoutingRule.privacy;
    if (!deviceState.isCloudReachable) {
      return RoutingRule.availability;
    }
    if (isCloud && deviceState.isWarmOrHot) return RoutingRule.thermal;
    if (isCloud) return RoutingRule.complexity;
    return RoutingRule.defaultLocal;
  }
}
