/// Image payload and classification label value objects for `VisionPort`.
library;

import 'dart:typed_data';

import 'package:domain/src/entities/provenance.dart';
import 'package:meta/meta.dart';

/// Raw image bytes passed into `VisionPort.classify`.
@immutable
class ImageBytes {
  /// Creates an [ImageBytes] wrapper.
  const new({
    required this.bytes,
    this.mimeType = 'image/jpeg',
    this.width,
    this.height,
  });

  /// Encoded image payload bytes.
  final Uint8List bytes;

  /// MIME type of the encoded image (e.g. `image/jpeg`).
  final String mimeType;

  /// Optional image width in pixels.
  final int? width;

  /// Optional image height in pixels.
  final int? height;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ImageBytes &&
          other.mimeType == mimeType &&
          other.width == width &&
          other.height == height &&
          _bytesEqual(other.bytes, bytes));

  @override
  int get hashCode =>
      Object.hash(mimeType, width, height, Object.hashAll(bytes));

  @override
  String toString() =>
      'ImageBytes(length: ${bytes.length}, mimeType: $mimeType)';
}

/// Runner-up label proposed by the classifier next to the top result.
@immutable
class ImageLabelCandidate {
  /// Creates an [ImageLabelCandidate].
  const new({required this.label, required this.confidence});

  /// Human-readable class name.
  final String label;

  /// Probability in `[0, 1]`.
  final double confidence;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ImageLabelCandidate &&
          other.label == label &&
          other.confidence == confidence);

  @override
  int get hashCode => Object.hash(label, confidence);

  @override
  String toString() =>
      'ImageLabelCandidate(label: "$label", confidence: $confidence)';
}

/// Top classification result returned by `VisionPort.classify`.
@immutable
class ImageLabel {
  /// Creates an [ImageLabel].
  const new({
    required this.label,
    required this.confidence,
    required this.provenance,
    required this.latencyMs,
    required this.modelName,
    this.serverDurationMs,
    this.alternatives = const [],
  });

  /// Confidence under which the top label is presented as a guess.
  ///
  /// EfficientNet-Lite0 still returns one of its 1000 ImageNet classes for
  /// an object it was never trained on, usually below this probability.
  static const double uncertainConfidenceThreshold = 0.4;

  /// Predicted class label.
  final String label;

  /// Confidence score in `[0.0, 1.0]`.
  final double confidence;

  /// Whether classification ran locally, in the cloud, or fell back.
  final Provenance provenance;

  /// Inference latency in milliseconds.
  final int latencyMs;

  /// Model identifier used for classification.
  final String modelName;

  /// Optional server compute time reported by the cloud vision endpoint.
  final int? serverDurationMs;

  /// Runner-up labels in decreasing confidence, possibly empty.
  final List<ImageLabelCandidate> alternatives;

  /// Whether [confidence] is too low to present [label] as a fact.
  bool get isUncertain => confidence < uncertainConfidenceThreshold;

  /// Returns a copy with overridden fields.
  ImageLabel copyWith({
    String? label,
    double? confidence,
    Provenance? provenance,
    int? latencyMs,
    String? modelName,
    int? serverDurationMs,
    List<ImageLabelCandidate>? alternatives,
  }) =>
      ImageLabel(
        label: label ?? this.label,
        confidence: confidence ?? this.confidence,
        provenance: provenance ?? this.provenance,
        latencyMs: latencyMs ?? this.latencyMs,
        modelName: modelName ?? this.modelName,
        serverDurationMs: serverDurationMs ?? this.serverDurationMs,
        alternatives: alternatives ?? this.alternatives,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ImageLabel &&
          other.label == label &&
          other.confidence == confidence &&
          other.provenance == provenance &&
          other.latencyMs == latencyMs &&
          other.modelName == modelName &&
          other.serverDurationMs == serverDurationMs &&
          _listEquals(other.alternatives, alternatives));

  @override
  int get hashCode => Object.hash(
        label,
        confidence,
        provenance,
        latencyMs,
        modelName,
        serverDurationMs,
        Object.hashAll(alternatives),
      );

  @override
  String toString() =>
      'ImageLabel(label: "$label", confidence: $confidence, '
      'provenance: $provenance, latencyMs: $latencyMs)';
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _listEquals(List<ImageLabelCandidate> a, List<ImageLabelCandidate> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
