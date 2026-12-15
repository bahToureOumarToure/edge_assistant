/// `VisionPort` decorator recording telemetry strictly outside SQLite I/O.
library;

import 'package:domain/domain.dart';

/// Wraps a [VisionPort] to measure classification latency without including
/// SQLite/outbox persistence in the timer (section 3.5).
class MeteredVisionPort implements VisionPort {
  /// Creates a [MeteredVisionPort].
  const new({
    required this._delegate,
    required this._metricsPort,
    required this._deviceStatePort,
    required this._configPort,
    this._shouldSkipRecord,
    UuidV7 Function()? idGenerator,
  }) : _idGenerator = idGenerator ?? UuidV7.generate;

  final VisionPort _delegate;
  final MetricsPort _metricsPort;
  final DeviceStatePort _deviceStatePort;
  final ConfigPort _configPort;
  final bool Function()? _shouldSkipRecord;
  final UuidV7 Function() _idGenerator;

  @override
  bool get isLoaded => _delegate.isLoaded;

  @override
  Future<Result<void>> preload() => _delegate.preload();

  @override
  Future<Result<ImageLabel>> classify(ImageBytes image) async {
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

    final sw = Stopwatch()..start();
    final result = await _delegate.classify(image);
    sw.stop();

    if (result case Success<ImageLabel>(:final value)) {
      if (!(_shouldSkipRecord?.call() ?? false)) {
        final effectiveMs = value.latencyMs > 0
            ? value.latencyMs
            : sw.elapsedMilliseconds;
        final isCloud = value.provenance == Provenance.cloud;
        final routingRule = deviceState.isCloudReachable
            ? (isCloud ? RoutingRule.thermal : RoutingRule.defaultLocal)
            : RoutingRule.availability;

        final measurement = Measurement(
          id: _idGenerator(),
          useCase: UseCaseType.classifyImage,
          provenance: value.provenance,
          model: value.modelName,
          quantization: isCloud ? 'float32' : 'int8',
          threads: config.llmThreads,
          firstTokenMs: effectiveMs,
          totalMs: effectiveMs,
          generatedTokens: 1,
          tokensPerSecond: 0,
          serverDurationMs: value.serverDurationMs,
          network: deviceState.network,
          thermal: deviceState.thermal,
          routingRule: routingRule,
          bytesSentToCloud: isCloud ? image.bytes.length : 0,
        );

        await _metricsPort.record(measurement);
      }
    }

    return result;
  }
}
