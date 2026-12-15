/// Use case for asking a general question with routing, streaming & privacy.
library;

import 'dart:async';
import 'dart:convert';

import 'package:application/src/routing/request_router.dart';
import 'package:application/src/routing/routing_strategy.dart';
import 'package:application/src/use_cases/generation_defaults.dart';
import 'package:domain/domain.dart';

/// Events emitted while [AskQuestion.execute] routes and streams an answer.
sealed class AskQuestionEvent {
  /// Creates an [AskQuestionEvent].
  const new();
}

/// Emitted once routing has determined where the request will execute.
final class AskQuestionRouted extends AskQuestionEvent {
  /// Creates an [AskQuestionRouted].
  const new(this.decision);

  /// Traceable routing decision.
  final RouteDecision decision;
}

/// Emitted for each streamed token chunk produced by the active LLM.
final class AskQuestionToken extends AskQuestionEvent {
  /// Creates an [AskQuestionToken].
  const new({
    required this.provenance,
    required this.token,
  });

  /// Backend producing this token chunk.
  final Provenance provenance;

  /// Streamed token chunk.
  final Token token;
}

/// Emitted when an execution target finishes generating a complete [Answer].
final class AskQuestionCompleted extends AskQuestionEvent {
  /// Creates an [AskQuestionCompleted].
  const new(this.answer);

  /// Final generated answer with metrics and routing metadata.
  final Answer answer;
}

/// Emitted when validation, routing, cancellation, or inference fails.
final class AskQuestionFailed extends AskQuestionEvent {
  /// Creates an [AskQuestionFailed].
  const new({
    required this.failure,
    this.provenance,
  });

  /// Typed domain failure.
  final Failure failure;

  /// Target backend that failed, if inference had started.
  final Provenance? provenance;
}

/// Primary use case answering general questions via local and/or cloud LLM.
class AskQuestion {
  /// Creates an [AskQuestion] use case.
  const new({
    required this._localLlm,
    required this._router,
    required this._configPort,
    this._cloudLlm,
    this._systemPrompt = defaultAssistantSystemPrompt,
    UuidV7 Function()? idGenerator,
  }) : _idGenerator = idGenerator ?? UuidV7.generate;

  final LlmPort _localLlm;
  final LlmPort? _cloudLlm;
  final RequestRouter _router;
  final ConfigPort _configPort;
  final String _systemPrompt;
  final UuidV7 Function() _idGenerator;

  /// Routes [utterance] and streams inference events.
  ///
  /// When [RouteDecision.isPrivacyProtected] is `true`, cloud inference is
  /// strictly suppressed and zero bytes leave the device (US-A3).
  Stream<AskQuestionEvent> execute(
    Utterance utterance, {
    CancelToken? cancelToken,
    RoutingStrategy? strategyOverride,
  }) async* {
    final effectiveToken = cancelToken ?? CancelToken();
    final trimmed = utterance.text.trim();
    if (trimmed.isEmpty) {
      yield const AskQuestionFailed(
        failure: ValidationFailure(message: 'La question est vide.'),
      );
      return;
    }

    if (effectiveToken.isCancelled) {
      yield const AskQuestionFailed(failure: CancelledFailure());
      return;
    }

    final configResult = await _configPort.current();
    if (configResult case Err<Config>(:final failure)) {
      yield AskQuestionFailed(failure: failure);
      return;
    }
    final config = (configResult as Success<Config>).value;

    final routeResult = await _router.route(
      utterance,
      strategyOverride: strategyOverride,
    );
    if (routeResult case Err<RouteDecision>(:final failure)) {
      yield AskQuestionFailed(failure: failure);
      return;
    }
    final decision = (routeResult as Success<RouteDecision>).value;
    yield AskQuestionRouted(decision);

    final params = generationParamsFromConfig(config);

    final targets = _resolveTargets(decision);
    final prompt = Prompt(
      systemPrompt: _systemPrompt,
      userMessage: trimmed,
      containsSensitiveData: decision.isPrivacyProtected,
      routingRule: decision.decisiveRule,
    );

    for (final target in targets) {
      if (effectiveToken.isCancelled) {
        yield AskQuestionFailed(
          failure: const CancelledFailure(),
          provenance: target,
        );
        return;
      }

      final port = target == Provenance.cloud ? _cloudLlm! : _localLlm;
      final bytesSent = target == Provenance.cloud
          ? utf8.encode(_systemPrompt).length + utf8.encode(trimmed).length
          : 0;

      final buffer = StringBuffer();
      final sw = Stopwatch()..start();
      var effectiveProvenance = target;
      int? firstTokenMs;
      var generatedTokens = 0;
      int? serverDurationMs;
      Failure? streamFailure;

      final chunkIterator = StreamIterator<Result<Token>>(
        port.generate(prompt, params, effectiveToken),
      );
      try {
        while (await chunkIterator.moveNext()) {
          final chunk = chunkIterator.current;
          switch (chunk) {
            case Success<Token>(:final value):
              if (value.provenance != null &&
                  value.provenance != effectiveProvenance) {
                if (value.provenance == Provenance.fallback) {
                  buffer.clear();
                  generatedTokens = 0;
                  serverDurationMs = null;
                  firstTokenMs = null;
                }
                effectiveProvenance = value.provenance!;
              }
              if (value.text.isNotEmpty && firstTokenMs == null) {
                firstTokenMs = sw.elapsedMilliseconds;
              }
              if (value.serverDurationMs != null &&
                  effectiveProvenance != Provenance.fallback) {
                serverDurationMs = value.serverDurationMs;
              }
              generatedTokens++;
              buffer.write(value.text);
              yield AskQuestionToken(
                provenance: effectiveProvenance,
                token: value,
              );
            case Err<Token>(:final failure):
              streamFailure = failure;
          }
          if (streamFailure != null) break;
        }
      } finally {
        unawaited(chunkIterator.cancel());
      }
      sw.stop();

      if (streamFailure != null) {
        yield AskQuestionFailed(
          failure: streamFailure,
          provenance: effectiveProvenance,
        );
        if (streamFailure is CancelledFailure) return;
        continue;
      }

      final totalMs = sw.elapsedMilliseconds;
      final firstMs = firstTokenMs ?? totalMs;
      final genMs = totalMs - firstMs;
      final tps = _computeTps(
        generatedTokens: generatedTokens,
        genMs: genMs,
        totalMs: totalMs,
      );

      yield AskQuestionCompleted(
        Answer(
          id: _idGenerator(),
          text: buffer.toString(),
          provenance: effectiveProvenance,
          routeDecision: decision,
          firstTokenMs: firstMs,
          totalMs: totalMs,
          generatedTokens: generatedTokens,
          tokensPerSecond: tps,
          serverDurationMs:
              effectiveProvenance == Provenance.fallback
                  ? null
                  : serverDurationMs,
          bytesSentToCloud: bytesSent,
        ),
      );
    }
  }

  List<Provenance> _resolveTargets(RouteDecision decision) {
    if (decision.isPrivacyProtected) {
      return const [Provenance.local];
    }
    return switch (decision.target) {
      RouteTarget.local => const [Provenance.local],
      RouteTarget.cloud =>
        _cloudLlm != null ? const [Provenance.cloud] : const [Provenance.local],
      RouteTarget.both => [
        Provenance.local,
        if (_cloudLlm != null) Provenance.cloud,
      ],
    };
  }

  double _computeTps({
    required int generatedTokens,
    required int genMs,
    required int totalMs,
  }) {
    if (generatedTokens <= 0) return 0;
    if (genMs > 0) return generatedTokens * 1000 / genMs;
    if (totalMs > 0) return generatedTokens * 1000 / totalMs;
    return 0;
  }
}
