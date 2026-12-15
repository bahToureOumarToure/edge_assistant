/// Use case for on-device or cloud image classification (US-V1, US-V2).
library;

import 'package:domain/domain.dart';

/// Classifies an image via local or cloud [VisionPort] with fallback.
class ClassifyImage {
  /// Creates a [ClassifyImage] use case.
  const new({
    required this._localVision,
    required this._deviceStatePort,
    required this._configPort,
    this._cloudVision,
    this._metricsPort,
    UuidV7 Function()? idGenerator,
  }) : _idGenerator = idGenerator ?? UuidV7.generate;

  final VisionPort _localVision;
  final VisionPort? _cloudVision;
  final DeviceStatePort _deviceStatePort;
  final ConfigPort _configPort;
  final MetricsPort? _metricsPort;
  final UuidV7 Function() _idGenerator;

  /// Classifies [image], preferring local offline and falling back on cloud
  /// failure.
  Future<Result<ImageLabel>> execute(
    ImageBytes image, {
    bool preferCloud = false,
  }) async {
    if (image.bytes.isEmpty) {
      return const Err(
        ValidationFailure(message: "L'image est vide."),
      );
    }

    final configResult = await _configPort.current();
    if (configResult case Err<Config>(:final failure)) {
      return Err(failure);
    }
    final config = (configResult as Success<Config>).value;

    final stateResult = await _deviceStatePort.current();
    if (stateResult case Err<DeviceState>(:final failure)) {
      return Err(failure);
    }
    final deviceState = (stateResult as Success<DeviceState>).value;

    final canUseCloud =
        _cloudVision != null &&
        deviceState.hasNetwork &&
        !deviceState.isCloudCircuitOpen &&
        (preferCloud || deviceState.isWarmOrHot);

    final sw = Stopwatch()..start();
    late Result<ImageLabel> result;
    late RoutingRule routingRule;
    var bytesSentToCloud = 0;

    if (canUseCloud) {
      routingRule = deviceState.isWarmOrHot
          ? RoutingRule.thermal
          : RoutingRule.complexity;
      bytesSentToCloud = image.bytes.length;
      final cloudResult = await _cloudVision.classify(image);
      switch (cloudResult) {
        case Success<ImageLabel>(:final value):
          sw.stop();
          result = Success(
            value.copyWith(
              provenance: Provenance.cloud,
              latencyMs: value.latencyMs > 0
                  ? value.latencyMs
                  : sw.elapsedMilliseconds,
            ),
          );
        case Err<ImageLabel>(:final failure):
          if (failure is NetworkFailure || failure is CircuitOpenFailure) {
            bytesSentToCloud = 0;
            routingRule = RoutingRule.availability;
            final localFallback = await _localVision.classify(image);
            sw.stop();
            result = switch (localFallback) {
              Success<ImageLabel>(:final value) => Success(
                value.copyWith(
                  provenance: Provenance.fallback,
                  latencyMs: value.latencyMs > 0
                      ? value.latencyMs
                      : sw.elapsedMilliseconds,
                ),
              ),
              Err<ImageLabel>(:final failure) => Err(failure),
            };
          } else {
            sw.stop();
            result = Err(failure);
          }
      }
    } else {
      routingRule = deviceState.hasNetwork && !deviceState.isCloudCircuitOpen
          ? RoutingRule.defaultLocal
          : RoutingRule.availability;
      result = await _localVision.classify(image);
      sw.stop();
    }

    if (result case Success<ImageLabel>(:final value)) {
      final metricsPort = _metricsPort;
      if (metricsPort != null) {
        final measurement = Measurement(
          id: _idGenerator(),
          useCase: UseCaseType.classifyImage,
          provenance: value.provenance,
          model: value.modelName,
          quantization:
              value.provenance == Provenance.cloud ? 'float32' : 'int8',
          threads: config.llmThreads,
          firstTokenMs: value.latencyMs,
          totalMs: value.latencyMs,
          generatedTokens: 1,
          tokensPerSecond: 0,
          serverDurationMs: value.serverDurationMs,
          network: deviceState.network,
          thermal: deviceState.thermal,
          routingRule: routingRule,
          bytesSentToCloud: bytesSentToCloud,
        );
        await metricsPort.record(measurement);
      }
    }

    return result;
  }
}
