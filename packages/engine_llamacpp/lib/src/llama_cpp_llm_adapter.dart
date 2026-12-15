/// `LlmPort` implementation backed by `fllama_cpp` (llama.cpp FFI isolate).
library;

import 'dart:async';

import 'package:domain/domain.dart';
import 'package:engine_llamacpp/src/llama_backend.dart';

/// Adapter exposing local GGUF LLM inference through [LlmPort].
///
/// Enforces:
/// - background preloading (`preload`) without blocking the UI isolate ;
/// - sequential execution of native inference calls ;
/// - incremental delta extraction from cumulative `fllama_cpp` callbacks ;
/// - cooperative cancellation propagated down to `fllamaCancelInference` ;
/// - `enableThinking == false` and dynamic thread count from configuration.
class LlamaCppLlmAdapter implements LlmPort {
  /// Creates a [LlamaCppLlmAdapter].
  ///
  /// `preloadParamsResolver` supplies initial thread/context parameters from
  /// `ConfigPort` so the engine never hardcodes hardware constants.
  new({
    required this._preloadParamsResolver,
    ModelPathResolver? modelPathResolver,
    LlamaCppBackend? backend,
    this._logger,
  }) : _modelPathResolver =
           modelPathResolver ?? FllamaCppBackend.resolveDefaultModelPath,
       _backend = backend ?? const FllamaCppBackend();

  final Future<GenerationParamsSnapshot> Function() _preloadParamsResolver;
  final ModelPathResolver _modelPathResolver;
  final LlamaCppBackend _backend;
  final void Function(String log)? _logger;

  bool _isLoaded = false;
  Future<Result<void>>? _inflightPreload;
  Future<void> _serialTail = Future<void>.value();
  String? _resolvedModelPath;

  @override
  bool get isLoaded => _isLoaded;

  @override
  Future<Result<void>> preload() {
    if (_isLoaded) {
      return Future<Result<void>>.syncValue(const Success(null));
    }
    final existing = _inflightPreload;
    if (existing != null) return existing;

    final future = _runSerialized<Result<void>>(_performPreload);
    _inflightPreload = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inflightPreload, future)) {
          _inflightPreload = null;
        }
      }),
    );
    return future;
  }

  Future<Result<void>> _performPreload() async {
    if (_isLoaded) return const Success(null);

    try {
      final path = await _modelPathResolver();
      if (!await _backend.modelExists(path)) {
        return Err(
          ModelNotReadyFailure(
            message: 'Modèle GGUF introuvable : $path',
          ),
        );
      }

      final cfg = await _preloadParamsResolver();
      if (cfg.threads <= 0 || cfg.contextSize <= 0 || cfg.numGpuLayers < 0) {
        return const Err(
          ValidationFailure(
            message: 'Paramètres de préchargement LLM invalides.',
          ),
        );
      }

      final completer = Completer<Result<void>>();
      await _backend.startInference(
        modelPath: path,
        systemPrompt: 'Initialisation.',
        userMessage: 'OK',
        maxTokens: 1,
        contextSize: cfg.contextSize,
        threads: cfg.threads,
        numGpuLayers: cfg.numGpuLayers,
        temperature: cfg.temperature,
        logger: _logger,
        onChunk: (chunk) {
          if (!chunk.done || completer.isCompleted) return;
          if (chunk.hasError) {
            completer.complete(
              Err(
                ModelNotReadyFailure(
                  message:
                      chunk.errorMessage ??
                      'Échec du préchargement du modèle GGUF.',
                ),
              ),
            );
            return;
          }
          _resolvedModelPath = path;
          _isLoaded = true;
          completer.complete(const Success(null));
        },
      );

      return await completer.future;
    } on Object catch (error) {
      return Err(
        ModelNotReadyFailure(
          message: 'Impossible de charger le modèle local.',
          cause: error,
        ),
      );
    }
  }

  @override
  Stream<Result<Token>> generate(
    Prompt prompt,
    GenerationParams params,
    CancelToken cancelToken,
  ) {
    final controller = StreamController<Result<Token>>();

    if (params.enableThinking) {
      controller.add(
        const Err(
          ValidationFailure(
            message: 'Le mode réflexion du LLM est interdit.',
          ),
        ),
      );
      unawaited(controller.close());
      return controller.stream;
    }

    if (params.maxTokens <= 0 ||
        params.contextSize <= 0 ||
        params.threads <= 0 ||
        params.numGpuLayers < 0) {
      controller.add(
        const Err(
          ValidationFailure(
            message: 'Paramètres de génération LLM invalides.',
          ),
        ),
      );
      unawaited(controller.close());
      return controller.stream;
    }

    if (cancelToken.isCancelled) {
      controller.add(const Err(CancelledFailure()));
      unawaited(controller.close());
      return controller.stream;
    }

    if (!_isLoaded) {
      controller.add(
        const Err(
          ModelNotReadyFailure(
            message: "Le modèle LLM local n'est pas encore chargé.",
          ),
        ),
      );
      unawaited(controller.close());
      return controller.stream;
    }

    unawaited(
      _runSerialized<void>(
        () => _executeGeneration(
          controller: controller,
          prompt: prompt,
          params: params,
          cancelToken: cancelToken,
        ),
      ),
    );

    return controller.stream;
  }

  Future<void> _executeGeneration({
    required StreamController<Result<Token>> controller,
    required Prompt prompt,
    required GenerationParams params,
    required CancelToken cancelToken,
  }) async {
    if (cancelToken.isCancelled) {
      if (!controller.isClosed) {
        controller.add(const Err(CancelledFailure()));
        await controller.close();
      }
      return;
    }

    var requestId = -1;
    var cancelRequested = false;
    var finished = false;
    var emittedTokens = 0;
    var emittedFinal = false;
    var accumulated = '';
    final sw = Stopwatch()..start();
    final nativeDone = Completer<void>();

    void closeWithError(Failure failure) {
      if (!controller.isClosed) {
        controller.add(Err(failure));
        unawaited(controller.close());
      }
    }

    final unsubscribeCancel = cancelToken.onCancel(() {
      if (finished || cancelRequested) return;
      cancelRequested = true;
      if (requestId >= 0) {
        unawaited(_backend.cancelInference(requestId));
      }
      closeWithError(const CancelledFailure());
      if (!nativeDone.isCompleted) {
        nativeDone.complete();
      }
    });

    try {
      final path = _resolvedModelPath ?? await _modelPathResolver();
      if (!await _backend.modelExists(path)) {
        closeWithError(
          ModelNotReadyFailure(
            message: 'Modèle GGUF introuvable : $path',
          ),
        );
        return;
      }

      if (cancelToken.isCancelled || cancelRequested) {
        closeWithError(const CancelledFailure());
        return;
      }

      requestId = await _backend.startInference(
        modelPath: path,
        systemPrompt: prompt.systemPrompt,
        userMessage: prompt.userMessage,
        maxTokens: params.maxTokens,
        contextSize: params.contextSize,
        threads: params.threads,
        numGpuLayers: params.numGpuLayers,
        temperature: params.temperature,
        repeatPenalty: params.repeatPenalty,
        logger: _logger,
        onChunk: (chunk) {
          if (finished || cancelRequested || controller.isClosed) {
            if (chunk.done && !nativeDone.isCompleted) {
              nativeDone.complete();
            }
            return;
          }

          if (chunk.hasError) {
            finished = true;
            closeWithError(_mapChunkFailure(chunk));
            if (!nativeDone.isCompleted) {
              nativeDone.complete();
            }
            return;
          }

          final delta = _computeDelta(accumulated, chunk.response);
          if (delta.isNotEmpty) {
            accumulated = chunk.response;
            final isFinalChunk = chunk.done;
            if (isFinalChunk) emittedFinal = true;
            controller.add(
              Success(
                Token(
                  text: delta,
                  index: emittedTokens++,
                  isFinal: isFinalChunk,
                  elapsedMs: sw.elapsedMilliseconds,
                ),
              ),
            );
          } else if (chunk.done && emittedTokens > 0 && !emittedFinal) {
            emittedFinal = true;
            controller.add(
              Success(
                Token(
                  text: '',
                  index: emittedTokens++,
                  isFinal: true,
                  elapsedMs: sw.elapsedMilliseconds,
                ),
              ),
            );
          }

          if (chunk.done) {
            finished = true;
            if (emittedTokens == 0) {
              closeWithError(
                const InferenceFailure(
                  message: 'Aucune réponse générée par llama.cpp.',
                ),
              );
            } else if (!controller.isClosed) {
              unawaited(controller.close());
            }
            if (!nativeDone.isCompleted) {
              nativeDone.complete();
            }
          }
        },
      );

      if (cancelToken.isCancelled && !cancelRequested) {
        cancelRequested = true;
        await _backend.cancelInference(requestId);
        closeWithError(const CancelledFailure());
      } else if (cancelRequested && requestId >= 0) {
        await _backend.cancelInference(requestId);
      }

      await nativeDone.future;
    } on Object catch (error) {
      closeWithError(
        InferenceFailure(
          message: "Erreur pendant l'inférence LLM locale.",
          cause: error,
        ),
      );
    } finally {
      unsubscribeCancel();
      if (!controller.isClosed) {
        await controller.close();
      }
    }
  }

  Failure _mapChunkFailure(LlamaRawChunk chunk) {
    if (chunk.isCancelledError) {
      return const CancelledFailure();
    }
    if (chunk.isModelLoadError) {
      _isLoaded = false;
      return ModelNotReadyFailure(
        message: chunk.errorMessage ?? 'Échec de chargement du modèle GGUF.',
      );
    }
    return InferenceFailure(
      message: chunk.errorMessage ?? 'Erreur native llama.cpp.',
    );
  }

  String _computeDelta(String previous, String incoming) {
    if (incoming.isEmpty) return '';
    if (previous.isEmpty) return incoming;
    if (incoming.startsWith(previous)) {
      return incoming.substring(previous.length);
    }
    final minLen =
        previous.length < incoming.length ? previous.length : incoming.length;
    var prefix = 0;
    while (prefix < minLen &&
        previous.codeUnitAt(prefix) == incoming.codeUnitAt(prefix)) {
      prefix++;
    }
    return incoming.substring(prefix);
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialTail = _serialTail.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}
