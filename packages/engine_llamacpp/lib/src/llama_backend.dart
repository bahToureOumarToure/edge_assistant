/// Native `fllama_cpp` backend abstraction and request mapping utilities.
library;

import 'dart:io';

import 'package:fllama_cpp/fllama_cpp.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Resolves the on-disk GGUF file path used by the local llama.cpp engine.
typedef ModelPathResolver = Future<String> Function();

/// Resolves default generation parameters (including threads) from config.
typedef LlmParamsResolver = Future<GenerationParamsSnapshot> Function();

/// Lightweight engine parameter snapshot decoupled from domain imports here.
@immutable
class GenerationParamsSnapshot {
  /// Creates a [GenerationParamsSnapshot].
  const new({
    required this.threads,
    required this.contextSize,
    required this.numGpuLayers,
    this.temperature = 0.0,
  });

  /// CPU threads count configured by the hardware profile.
  final int threads;

  /// Context window token count.
  final int contextSize;

  /// Number of layers offloaded to GPU (0 on CPU-only target hardware).
  final int numGpuLayers;

  /// Sampling temperature (`0.0` for deterministic benchmark output).
  final double temperature;
}

/// Callback invoked for each streamed response snapshot from llama.cpp.
typedef LlamaRawChunkCallback = void Function(LlamaRawChunk chunk);

/// Normalized chunk returned by [LlamaCppBackend].
@immutable
class LlamaRawChunk {
  /// Creates a [LlamaRawChunk].
  const new({
    required this.response,
    required this.done,
    this.errorType,
    this.errorMessage,
  });

  /// Cumulative generated text so far.
  final String response;

  /// Whether this is the terminal callback for the inference request.
  final bool done;

  /// Optional structured error category reported by the backend.
  final FllamaErrorType? errorType;

  /// Optional human-readable error message reported by the backend.
  final String? errorMessage;

  /// Whether this chunk ends with an error.
  bool get hasError => errorType != null || errorMessage != null;

  /// Whether the failure originates from loading the GGUF model.
  bool get isModelLoadError => errorType == FllamaErrorType.modelLoad;

  /// Whether the failure indicates cooperative cancellation.
  bool get isCancelledError => errorType == FllamaErrorType.cancelled;
}

/// Abstraction over `fllama_cpp` FFI functions for testability & isolation.
abstract interface class LlamaCppBackend {
  /// Returns whether a GGUF file exists and is non-empty at [path].
  Future<bool> modelExists(String path);

  /// Starts streaming inference on the backend helper isolate.
  ///
  /// Returns the native request identifier used for [cancelInference].
  Future<int> startInference({
    required String modelPath,
    required String systemPrompt,
    required String userMessage,
    required int maxTokens,
    required int contextSize,
    required int threads,
    required int numGpuLayers,
    required double temperature,
    required LlamaRawChunkCallback onChunk,
    double repeatPenalty = 1.0,
    void Function(String log)? logger,
  });

  /// Requests native cancellation for an active [requestId].
  Future<void> cancelInference(int requestId);
}

/// Production [LlamaCppBackend] backed by `fllama_cpp: ^1.5.1`.
class FllamaCppBackend implements LlamaCppBackend {
  /// Creates a [FllamaCppBackend].
  const new();

  /// Resolves `<applicationSupportDirectory>/<fileName>` on the device.
  static Future<String> resolveDefaultModelPath({
    String fileName = 'model.gguf',
  }) async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}/$fileName';
  }

  /// Builds a [FllamaInferenceRequest] matching the validated spike rules:
  /// chat template via [OpenAiRequest], `enableThinking: false`, and explicit
  /// thread count copied into [FllamaInferenceRequest.numThreads].
  static FllamaInferenceRequest buildInferenceRequest({
    required String modelPath,
    required String systemPrompt,
    required String userMessage,
    required int maxTokens,
    required int contextSize,
    required int threads,
    required int numGpuLayers,
    required double temperature,
    double repeatPenalty = 1.0,
    void Function(String log)? logger,
  }) {
    final openAiRequest = OpenAiRequest(
      modelPath: modelPath,
      messages: [
        Message(Role.system, systemPrompt),
        Message(Role.user, userMessage),
      ],
      maxTokens: maxTokens,
      contextSize: contextSize,
      numGpuLayers: numGpuLayers,
      temperature: temperature,
      repeatPenalty: repeatPenalty,
      // Mandatory: Qwen3.5 thinking mode is far too slow on Helio G37.
      enableThinking: false,
      logger: logger,
    );

    return FllamaInferenceRequest.fromOpenAiRequest(openAiRequest)
      ..numThreads = threads;
  }

  /// Converts a raw `fllama_cpp` callback payload into a [LlamaRawChunk].
  static LlamaRawChunk mapCallbackToChunk({
    required String response,
    required bool done,
    FllamaError? error,
  }) =>
      LlamaRawChunk(
        response: response,
        done: done,
        errorType: error?.type,
        errorMessage: error?.message,
      );

  @override
  Future<bool> modelExists(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final file = File(trimmed);
    if (!file.existsSync()) return false;
    return file.lengthSync() > 0;
  }

  @override
  Future<int> startInference({
    required String modelPath,
    required String systemPrompt,
    required String userMessage,
    required int maxTokens,
    required int contextSize,
    required int threads,
    required int numGpuLayers,
    required double temperature,
    required LlamaRawChunkCallback onChunk,
    double repeatPenalty = 1.0,
    void Function(String log)? logger,
  }) {
    final request = buildInferenceRequest(
      modelPath: modelPath,
      systemPrompt: systemPrompt,
      userMessage: userMessage,
      maxTokens: maxTokens,
      contextSize: contextSize,
      threads: threads,
      numGpuLayers: numGpuLayers,
      temperature: temperature,
      repeatPenalty: repeatPenalty,
      logger: logger,
    );

    return fllamaInference(request, (response, _, done, error) {
      onChunk(
        mapCallbackToChunk(
          response: response,
          done: done,
          error: error,
        ),
      );
    });
  }

  @override
  Future<void> cancelInference(int requestId) async {
    fllamaCancelInference(requestId);
  }
}
