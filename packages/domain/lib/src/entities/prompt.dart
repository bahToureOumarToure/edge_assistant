/// LLM prompt and generation parameter value objects.
library;

import 'package:domain/src/entities/route_decision.dart';
import 'package:meta/meta.dart';

/// Structured prompt passed to a local or cloud `LlmPort`.
@immutable
class Prompt {
  /// Creates a [Prompt].
  const new({
    required this.systemPrompt,
    required this.userMessage,
    this.containsSensitiveData = false,
    this.routingRule,
  });

  /// System instruction framing assistant behavior.
  final String systemPrompt;

  /// End-user question or prompt text.
  final String userMessage;

  /// Whether privacy policy flagged sensitive data in [userMessage].
  final bool containsSensitiveData;

  /// Decisive rule of the router that sent this prompt, when known.
  ///
  /// Measurement decorators record it as is instead of guessing it from
  /// the device state, which used to mislabel test-mode measurements.
  final RoutingRule? routingRule;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Prompt &&
          other.systemPrompt == systemPrompt &&
          other.userMessage == userMessage &&
          other.containsSensitiveData == containsSensitiveData &&
          other.routingRule == routingRule);

  @override
  int get hashCode => Object.hash(
    systemPrompt,
    userMessage,
    containsSensitiveData,
    routingRule,
  );

  @override
  String toString() =>
      'Prompt(containsSensitiveData: $containsSensitiveData, '
      'routingRule: ${routingRule?.name}, '
      'userMessageLength: ${userMessage.length})';
}

/// Inference parameters passed to `LlmPort.generate`.
///
/// Architectural invariant (section 2.3 & 8): [enableThinking] is always
/// `false` because Qwen3.5 thinking mode is too slow on the target device.
@immutable
class GenerationParams {
  /// Creates [GenerationParams].
  const new({
    required this.maxTokens,
    required this.contextSize,
    required this.threads,
    this.numGpuLayers = 0,
    this.temperature = 0.0,
    this.repeatPenalty = 1.0,
  });

  /// Maximum tokens to generate.
  final int maxTokens;

  /// Context window size in tokens.
  final int contextSize;

  /// CPU thread count read from `ConfigPort`.
  final int threads;

  /// GPU layers offloaded (0 on CPU-only target hardware).
  final int numGpuLayers;

  /// Sampling temperature (`0.0` for reproducible outputs).
  final double temperature;

  /// Penalty applied to recently generated tokens (`1.0` disables it).
  ///
  /// Small models decoded greedily tend to loop on the same phrase; a mild
  /// penalty keeps answers deterministic without repetition.
  final double repeatPenalty;

  /// Always `false`: thinking mode is strictly forbidden by architecture.
  bool get enableThinking => false;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GenerationParams &&
          other.maxTokens == maxTokens &&
          other.contextSize == contextSize &&
          other.threads == threads &&
          other.numGpuLayers == numGpuLayers &&
          other.temperature == temperature &&
          other.repeatPenalty == repeatPenalty);

  @override
  int get hashCode => Object.hash(
    maxTokens,
    contextSize,
    threads,
    numGpuLayers,
    temperature,
    repeatPenalty,
  );

  @override
  String toString() =>
      'GenerationParams(maxTokens: $maxTokens, contextSize: $contextSize, '
      'threads: $threads, numGpuLayers: $numGpuLayers, '
      'temperature: $temperature, repeatPenalty: $repeatPenalty, '
      'enableThinking: $enableThinking)';
}
