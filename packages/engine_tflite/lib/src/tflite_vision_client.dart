/// Platform-channel client and file-path resolvers for TFLite vision.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Resolves an on-disk model or label file path asynchronously.
typedef TfliteVisionPathResolver = Future<String> Function();

/// Runner-up label decoded from the native plugin.
typedef TfliteVisionCandidate = ({String label, double confidence});

/// Raw classification result decoded from the native Android TFLite plugin.
@immutable
class TfliteVisionClassification {
  /// Creates a [TfliteVisionClassification].
  const new({
    required this.label,
    required this.confidence,
    required this.latencyMs,
    required this.modelName,
    this.alternatives = const [],
  });

  /// Predicted human-readable class label.
  final String label;

  /// Top-1 probability score in `[0.0, 1.0]`.
  final double confidence;

  /// Pure inference latency measured on native side in milliseconds.
  final int latencyMs;

  /// Model identifier returned by the runtime.
  final String modelName;

  /// Runner-up labels in decreasing confidence, possibly empty.
  final List<TfliteVisionCandidate> alternatives;
}

/// Parses a `classify` MethodChannel map into [TfliteVisionClassification].
TfliteVisionClassification? parseTfliteVisionResponse(Object? raw) {
  if (raw is! Map<Object?, Object?>) return null;

  final rawLabel = raw['label'];
  if (rawLabel is! String || rawLabel.trim().isEmpty) return null;

  final rawConf = raw['confidence'];
  final confidence = rawConf is num
      ? rawConf.toDouble().clamp(0.0, 1.0)
      : 0.0;

  final rawLatency = raw['latencyMs'];
  final latencyMs = rawLatency is num
      ? rawLatency.round().clamp(0, 1 << 30)
      : 0;

  final rawModel = raw['modelName'];
  final modelName = rawModel is String && rawModel.trim().isNotEmpty
      ? rawModel.trim()
      : 'EfficientNet-Lite0-int8';

  return TfliteVisionClassification(
    label: rawLabel.trim(),
    confidence: confidence,
    latencyMs: latencyMs,
    modelName: modelName,
    alternatives: _parseAlternatives(raw['alternatives']),
  );
}

List<TfliteVisionCandidate> _parseAlternatives(Object? raw) {
  if (raw is! List<Object?>) return const [];
  final candidates = <TfliteVisionCandidate>[];
  for (final entry in raw) {
    if (entry is! Map<Object?, Object?>) continue;
    final label = entry['label'];
    final confidence = entry['confidence'];
    if (label is! String || label.trim().isEmpty) continue;
    candidates.add((
      label: label.trim(),
      confidence: confidence is num
          ? confidence.toDouble().clamp(0.0, 1.0)
          : 0.0,
    ));
  }
  return candidates;
}

/// Abstraction over native Android TFLite channels for deterministic testing.
abstract interface class TfliteVisionClient {
  /// Loads the TFLite interpreter from [modelPath] and optional [labelsPath].
  Future<void> initModel({
    required String modelPath,
    String? labelsPath,
    int numThreads = 2,
  });

  /// Runs image classification over encoded [bytes] and returns top-1 result.
  Future<TfliteVisionClassification?> classify({
    required Uint8List bytes,
    required String modelName,
  });

  /// Releases native TFLite interpreter allocations.
  Future<void> dispose();
}

/// Production [TfliteVisionClient] backed by Android `MethodChannel`.
class MethodChannelTfliteVisionClient implements TfliteVisionClient {
  /// Creates a [MethodChannelTfliteVisionClient].
  new({MethodChannel? methodChannel})
    : _channel =
          methodChannel ??
          const MethodChannel('com.edgeassistant.engine_tflite/methods');

  final MethodChannel _channel;

  /// Resolves `<applicationSupportDirectory>/efficientnet_lite0_int8.tflite`.
  static Future<String> resolveDefaultModelPath({
    String fileName = 'efficientnet_lite0_int8.tflite',
  }) async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}/$fileName';
  }

  /// Optional French label file, one entry per line in ImageNet order.
  static const String localizedLabelsFileName = 'imagenet_labels_fr.txt';

  /// Resolves the label file under `<applicationSupportDirectory>`.
  ///
  /// [localizedLabelsFileName] is preferred when it was copied next to the
  /// model; the English ImageNet list named [fileName] is used otherwise.
  static Future<String> resolveDefaultLabelsPath({
    String fileName = 'imagenet_labels.txt',
  }) async {
    final dir = await getApplicationSupportDirectory();
    final localized = '${dir.path}/$localizedLabelsFileName';
    if (fileExists(localized)) return localized;
    return '${dir.path}/$fileName';
  }

  /// Checks synchronously whether [path] points to a non-empty file on disk.
  static bool fileExists(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final file = File(trimmed);
    if (!file.existsSync()) return false;
    return file.lengthSync() > 0;
  }

  @override
  Future<void> initModel({
    required String modelPath,
    String? labelsPath,
    int numThreads = 2,
  }) => _channel.invokeMethod<void>('initModel', <String, Object?>{
    'modelPath': modelPath,
    'labelsPath': labelsPath,
    'numThreads': numThreads,
  });

  @override
  Future<TfliteVisionClassification?> classify({
    required Uint8List bytes,
    required String modelName,
  }) async {
    final raw = await _channel.invokeMapMethod<String, Object?>(
      'classify',
      <String, Object?>{'bytes': bytes, 'modelName': modelName},
    );
    return parseTfliteVisionResponse(raw);
  }

  @override
  Future<void> dispose() => _channel.invokeMethod<void>('dispose');
}
