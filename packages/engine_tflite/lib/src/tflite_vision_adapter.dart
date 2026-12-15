/// Local TFLite image classification adapter implementing [VisionPort].
library;

import 'dart:async';

import 'package:domain/domain.dart';
import 'package:engine_tflite/src/tflite_vision_client.dart';
import 'package:flutter/services.dart';

/// On-device [VisionPort] powered by EfficientNet-Lite0 (`int8`) via TFLite.
class TfliteVisionAdapter implements VisionPort {
  /// Creates a [TfliteVisionAdapter].
  new({
    TfliteVisionPathResolver? modelPathResolver,
    TfliteVisionPathResolver? labelsPathResolver,
    TfliteVisionClient? client,
    bool Function(String path)? fileExistsChecker,
    this.modelName = 'EfficientNet-Lite0-int8',
    this.numThreads = 2,
  }) : _modelPathResolver =
           modelPathResolver ??
           MethodChannelTfliteVisionClient.resolveDefaultModelPath,
       _labelsPathResolver =
           labelsPathResolver ??
           MethodChannelTfliteVisionClient.resolveDefaultLabelsPath,
       _client = client ?? MethodChannelTfliteVisionClient(),
       _fileExists =
           fileExistsChecker ?? MethodChannelTfliteVisionClient.fileExists;

  final TfliteVisionPathResolver _modelPathResolver;
  final TfliteVisionPathResolver _labelsPathResolver;
  final TfliteVisionClient _client;
  final bool Function(String path) _fileExists;

  /// Telemetry model identifier reported on returned [ImageLabel]s.
  final String modelName;

  /// Number of CPU threads allocated to the native TFLite interpreter.
  final int numThreads;

  bool _isLoaded = false;
  Future<Result<void>>? _inflightPreload;

  @override
  bool get isLoaded => _isLoaded;

  @override
  Future<Result<void>> preload() {
    if (_isLoaded) {
      return Future<Result<void>>.syncValue(const Success(null));
    }
    final existing = _inflightPreload;
    if (existing != null) return existing;

    final future = _performPreload();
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
    try {
      final modelPath = await _modelPathResolver();
      if (!_fileExists(modelPath)) {
        return Err(
          ModelNotReadyFailure(
            message: 'Modèle TFLite introuvable : $modelPath',
          ),
        );
      }

      String? labelsPath;
      try {
        final candidate = await _labelsPathResolver();
        if (_fileExists(candidate)) {
          labelsPath = candidate;
        }
      } on Object {
        // Embedded labels inside the TFLite metadata act as fallback.
      }

      await _client.initModel(
        modelPath: modelPath,
        labelsPath: labelsPath,
        numThreads: numThreads,
      );
      _isLoaded = true;
      return const Success(null);
    } on MissingPluginException catch (error) {
      return Err(
        ModelNotReadyFailure(
          message: 'Plugin natif TFLite indisponible sur cette plateforme.',
          cause: error,
        ),
      );
    } on PlatformException catch (error) {
      return Err(_mapPlatformException(error));
    } on Object catch (error) {
      return Err(
        ModelNotReadyFailure(
          message: 'Impossible de charger le modèle de vision TFLite.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<ImageLabel>> classify(ImageBytes image) async {
    if (image.bytes.isEmpty) {
      return const Err(
        ValidationFailure(message: "L'image est vide."),
      );
    }
    if (!_isLoaded) {
      return const Err(
        ModelNotReadyFailure(
          message: 'Modèle de vision TFLite non chargé.',
        ),
      );
    }

    try {
      final output = await _client.classify(
        bytes: image.bytes,
        modelName: modelName,
      );
      if (output == null || output.label.trim().isEmpty) {
        return const Err(
          InferenceFailure(
            message: 'Réponse vide du moteur de classification TFLite.',
          ),
        );
      }

      return Success(
        ImageLabel(
          label: output.label.trim(),
          confidence: output.confidence.clamp(0.0, 1.0),
          provenance: Provenance.local,
          latencyMs: output.latencyMs,
          modelName: output.modelName.trim().isEmpty
              ? modelName
              : output.modelName.trim(),
          alternatives: [
            for (final candidate in output.alternatives)
              ImageLabelCandidate(
                label: candidate.label,
                confidence: candidate.confidence,
              ),
          ],
        ),
      );
    } on MissingPluginException catch (error) {
      return Err(
        ModelNotReadyFailure(
          message: 'Plugin natif TFLite indisponible.',
          cause: error,
        ),
      );
    } on PlatformException catch (error) {
      return Err(_mapPlatformException(error));
    } on Object catch (error) {
      return Err(
        InferenceFailure(
          message: "Erreur lors de la classification d'image TFLite.",
          cause: error,
        ),
      );
    }
  }

  /// Releases native TFLite interpreter memory.
  Future<void> dispose() async {
    _isLoaded = false;
    try {
      await _client.dispose();
    } on Object {
      // Best-effort native cleanup.
    }
  }

  Failure _mapPlatformException(PlatformException error) {
    final msg = error.message ?? error.code;
    return switch (error.code) {
      'MODEL_NOT_FOUND' ||
      'MODEL_LOAD_FAILED' => ModelNotReadyFailure(message: msg, cause: error),
      'INVALID_ARGS' ||
      'INVALID_IMAGE' => ValidationFailure(message: msg, cause: error),
      _ => InferenceFailure(message: msg, cause: error),
    };
  }
}
