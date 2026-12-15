/// Use case running a fixed local-vs-cloud benchmark series (US-A7).
library;

import 'dart:convert';

import 'package:application/src/use_cases/generation_defaults.dart';
import 'package:domain/domain.dart';

/// Summary returned after completing or cancelling a benchmark series.
final class BenchmarkReport {
  /// Creates a [BenchmarkReport].
  const new({
    required this.run,
    required this.measurements,
    required this.failures,
  });

  /// Metadata and terminal status of the benchmark run.
  final BenchmarkRun run;

  /// Recorded measurements ordered chronologically.
  final List<Measurement> measurements;

  /// Any non-fatal inference failures encountered during the series.
  final List<Failure> failures;
}

/// Runs a fixed question set sequentially on local and cloud LLMs (US-A7).
///
/// Stopwatch timing strictly wraps inference only, never [MetricsPort.record].
class RunBenchmark {
  /// Creates a [RunBenchmark] use case.
  const new({
    required this._localLlm,
    required this._privacyPolicy,
    required this._configPort,
    required this._deviceStatePort,
    required this._metricsPort,
    this._cloudLlm,
    this._systemPrompt = defaultAssistantSystemPrompt,
    UuidV7 Function()? idGenerator,
    DateTime Function()? now,
  }) : _idGenerator = idGenerator ?? UuidV7.generate,
       _now = now ?? _defaultNow;

  /// Default non-sensitive questions used when no custom list is supplied.
  static const List<String> defaultQuestions = [
    "C'est quoi l'edge computing en deux phrases ?",
    'Quelle est la différence entre TCP et UDP ?',
    'Explique la photosynthèse simplement.',
  ];

  final LlmPort _localLlm;
  final LlmPort? _cloudLlm;
  final PrivacyPolicy _privacyPolicy;
  final ConfigPort _configPort;
  final DeviceStatePort _deviceStatePort;
  final MetricsPort _metricsPort;
  final String _systemPrompt;
  final UuidV7 Function() _idGenerator;
  final DateTime Function() _now;

  static DateTime _defaultNow() => DateTime.now().toUtc();

  /// Executes the benchmark series, enforcing [PrivacyPolicy] on every item.
  Future<Result<BenchmarkReport>> execute({
    List<String>? questions,
    CancelToken? cancelToken,
  }) async {
    final effectiveToken = cancelToken ?? CancelToken();
    final suite = questions ?? defaultQuestions;
    if (suite.isEmpty) {
      return const Err(
        ValidationFailure(
          message: 'Le jeu de questions de la série test est vide.',
        ),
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
    var deviceState = (stateResult as Success<DeviceState>).value;

    final runId = _idGenerator();
    var run = BenchmarkRun(
      id: runId,
      startedAt: _now().toUtc(),
      status: BenchmarkRunStatus.running,
      totalQuestions: suite.length,
    );

    final measurements = <Measurement>[];
    final failures = <Failure>[];
    final params = generationParamsFromConfig(config);

    var completedCount = 0;
    var cancelled = false;

    for (final question in suite) {
      if (effectiveToken.isCancelled) {
        cancelled = true;
        break;
      }

      // Refresh per question: thermal state, network and cloud availability
      // drift during a series and every measurement must carry its own.
      if (await _deviceStatePort.current() case Success<DeviceState>(
        :final value,
      )) {
        deviceState = value;
      }

      final privacy = _privacyPolicy.evaluate(question);
      final prompt = Prompt(
        systemPrompt: _systemPrompt,
        userMessage: question,
        containsSensitiveData: privacy.isSensitive,
      );

      final localOutcome = await _runSingle(
        port: _localLlm,
        prompt: prompt,
        params: params,
        cancelToken: effectiveToken,
        provenance: Provenance.local,
        model: config.localModelName,
        quantization: config.localQuantization,
        threads: config.llmThreads,
        deviceState: deviceState,
        routingRule:
            privacy.isSensitive ? RoutingRule.privacy : RoutingRule.testMode,
        benchmarkRunId: runId,
        bytesSentToCloud: 0,
      );

      if (localOutcome case Success<Measurement>(:final value)) {
        measurements.add(value);
        final recordResult = await _metricsPort.record(value);
        if (recordResult case Err<void>(:final failure)) {
          failures.add(failure);
        }
      } else if (localOutcome case Err<Measurement>(:final failure)) {
        failures.add(failure);
        if (failure is CancelledFailure) {
          cancelled = true;
          break;
        }
      }

      final cloudPort = _cloudLlm;
      final canRunCloud =
          !privacy.isSensitive &&
          cloudPort != null &&
          deviceState.isCloudReachable &&
          !effectiveToken.isCancelled;

      if (canRunCloud) {
        final cloudBytes =
            utf8.encode(_systemPrompt).length + utf8.encode(question).length;
        final cloudOutcome = await _runSingle(
          port: cloudPort,
          prompt: prompt,
          params: params,
          cancelToken: effectiveToken,
          provenance: Provenance.cloud,
          model: config.cloudModelName,
          quantization: config.cloudQuantization,
          fallbackModel: config.localModelName,
          fallbackQuantization: config.localQuantization,
          threads: config.llmThreads,
          deviceState: deviceState,
          routingRule: RoutingRule.testMode,
          benchmarkRunId: runId,
          bytesSentToCloud: cloudBytes,
        );

        if (cloudOutcome case Success<Measurement>(:final value)) {
          measurements.add(value);
          final recordResult = await _metricsPort.record(value);
          if (recordResult case Err<void>(:final failure)) {
            failures.add(failure);
          }
        } else if (cloudOutcome case Err<Measurement>(:final failure)) {
          failures.add(failure);
          if (failure is CancelledFailure) {
            cancelled = true;
            break;
          }
        }
      }

      completedCount++;
    }

    run = run.copyWith(
      status: cancelled
          ? BenchmarkRunStatus.cancelled
          : BenchmarkRunStatus.completed,
      completedQuestions: completedCount,
      completedAt: _now().toUtc(),
    );

    return Success(
      BenchmarkReport(
        run: run,
        measurements: List<Measurement>.unmodifiable(measurements),
        failures: List<Failure>.unmodifiable(failures),
      ),
    );
  }

  Future<Result<Measurement>> _runSingle({
    required LlmPort port,
    required Prompt prompt,
    required GenerationParams params,
    required CancelToken cancelToken,
    required Provenance provenance,
    required String model,
    required String quantization,
    required int threads,
    required DeviceState deviceState,
    required RoutingRule routingRule,
    required UuidV7 benchmarkRunId,
    required int bytesSentToCloud,
    String? fallbackModel,
    String? fallbackQuantization,
  }) async {
    final sw = Stopwatch()..start();
    var effectiveProvenance = provenance;
    int? firstTokenMs;
    var generatedTokens = 0;
    int? serverDurationMs;
    Failure? streamFailure;

    await for (final chunk in port.generate(prompt, params, cancelToken)) {
      switch (chunk) {
        case Success<Token>(:final value):
          if (value.provenance == Provenance.fallback &&
              effectiveProvenance != Provenance.fallback) {
            effectiveProvenance = Provenance.fallback;
            generatedTokens = 0;
            serverDurationMs = null;
            firstTokenMs = null;
          }
          if (value.text.isNotEmpty && firstTokenMs == null) {
            firstTokenMs = sw.elapsedMilliseconds;
          }
          if (value.serverDurationMs != null &&
              effectiveProvenance != Provenance.fallback) {
            serverDurationMs = value.serverDurationMs;
          }
          generatedTokens++;
        case Err<Token>(:final failure):
          streamFailure = failure;
      }
      if (streamFailure != null) break;
    }
    sw.stop();

    if (streamFailure != null) {
      return Err(streamFailure);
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
    return Success(
      Measurement(
        id: _idGenerator(),
        useCase: UseCaseType.benchmark,
        provenance: effectiveProvenance,
        model: isFallback ? (fallbackModel ?? model) : model,
        quantization:
            isFallback ? (fallbackQuantization ?? quantization) : quantization,
        threads: threads,
        firstTokenMs: firstMs,
        totalMs: totalMs,
        generatedTokens: generatedTokens,
        tokensPerSecond: tps,
        serverDurationMs: isFallback ? null : serverDurationMs,
        network: deviceState.network,
        thermal: deviceState.thermal,
        routingRule: routingRule,
        benchmarkRunId: benchmarkRunId,
        bytesSentToCloud: bytesSentToCloud,
      ),
    );
  }
}
