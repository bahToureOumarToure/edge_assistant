/// Platform channel client and Vosk JSON hypothesis parser.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Resolves the directory containing an unpacked Vosk speech model.
typedef VoskModelPathResolver = Future<String> Function();

/// Raw transcript event emitted over the Vosk platform channel.
@immutable
class VoskRawEvent {
  /// Creates a [VoskRawEvent].
  const new({
    required this.text,
    required this.isFinal,
    this.type = 'partial',
    this.confidence = 1.0,
  });

  /// Event category (`partial`, `result`, `final`, `timeout`).
  final String type;

  /// Extracted hypothesis text.
  final String text;

  /// Whether this hypothesis closes the current utterance.
  final bool isFinal;

  /// Confidence score normalized in `[0.0, 1.0]`.
  final double confidence;
}

/// Extracts recognized hypothesis text from a raw JSON payload produced by
/// `org.vosk.Recognizer` (`{"partial": "..."}` or `{"text": "..."}`).
String parseVoskJsonHypothesis(String rawJson, {required bool isFinal}) {
  final trimmed = rawJson.trim();
  if (trimmed.isEmpty) return '';

  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is Map<Object?, Object?>) {
      final key = isFinal ? 'text' : 'partial';
      final primary = decoded[key];
      if (primary is String) return primary.trim();

      final secondary = decoded[isFinal ? 'partial' : 'text'];
      if (secondary is String) return secondary.trim();
    }
  } on FormatException {
    // Some unit or native edge cases may already pass plain text.
    if (!trimmed.startsWith('{')) return trimmed;
  }
  return '';
}

/// Converts a raw platform [EventChannel] item into a [VoskRawEvent].
VoskRawEvent? parseVoskChannelEvent(Object? event) {
  if (event is String) {
    final text = parseVoskJsonHypothesis(event, isFinal: false);
    return VoskRawEvent(text: text, isFinal: false);
  }
  if (event is! Map<Object?, Object?>) return null;

  final isFinal = event['isFinal'] == true;
  final type = (event['type'] as String?) ?? (isFinal ? 'result' : 'partial');
  final directText = event['text'];
  final rawJson = event['rawJson'] as String?;

  final resolvedText = directText is String
      ? directText.trim()
      : parseVoskJsonHypothesis(rawJson ?? '', isFinal: isFinal);

  final rawConf = event['confidence'];
  final conf = rawConf is num ? rawConf.toDouble().clamp(0.0, 1.0) : 1.0;

  return VoskRawEvent(
    type: type,
    text: resolvedText,
    isFinal: isFinal,
    confidence: conf,
  );
}

/// Abstraction over Android Vosk native channels for testability.
abstract interface class VoskClient {
  /// Stream of raw recognition events emitted while listening for utterances.
  Stream<VoskRawEvent> get transcriptEvents;

  /// Stream of raw continuous recognition events emitted during wake-word mode.
  Stream<VoskRawEvent> get wakeWordEvents;

  /// Unpacks/initializes the native model located at [modelPath].
  Future<void> initModel(String modelPath);

  /// Requests microphone permission if needed and starts audio capture.
  Future<void> startListening({double sampleRate = 16000.0});

  /// Stops active audio capture idempotently.
  Future<void> stopListening();

  /// Starts continuous low-overhead capture for hands-free wake-word detection.
  Future<void> startWakeWord({double sampleRate = 16000.0});

  /// Stops continuous wake-word capture idempotently.
  ///
  /// With [keepAudioForCommand], the native side keeps the microphone open
  /// for a short moment and buffers what it hears, so a command capture
  /// started right after (the user keeps talking after "Hey ENIAD") reuses
  /// the same recorder and loses no word.
  Future<void> stopWakeWord({bool keepAudioForCommand = false});

  /// Releases native recognizer and model allocations.
  Future<void> dispose();
}

/// Production [VoskClient] backed by Android `MethodChannel` + `EventChannel`.
class MethodChannelVoskClient implements VoskClient {
  /// Creates a [MethodChannelVoskClient].
  new({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    EventChannel? wakeWordEventChannel,
  }) : _methodChannel =
           methodChannel ??
           const MethodChannel('com.edgeassistant.engine_vosk/methods'),
       _eventChannel =
           eventChannel ??
           const EventChannel('com.edgeassistant.engine_vosk/transcripts'),
       _wakeWordEventChannel =
           wakeWordEventChannel ??
           const EventChannel('com.edgeassistant.engine_vosk/wake_word');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final EventChannel _wakeWordEventChannel;
  Stream<VoskRawEvent>? _sharedEvents;
  Stream<VoskRawEvent>? _sharedWakeWordEvents;

  /// Resolves `<applicationSupportDirectory>/<dirName>` on disk, falling
  /// back to `vosk-model-small-fr-0.22` when the default directory is absent.
  static Future<String> resolveDefaultModelPath({
    String dirName = 'vosk-model-small-fr',
  }) async {
    final dir = await getApplicationSupportDirectory();
    final primary = '${dir.path}/$dirName';
    if (modelDirectoryExists(primary)) {
      return primary;
    }
    const versionedFallback = 'vosk-model-small-fr-0.22';
    if (dirName != versionedFallback) {
      final candidate = '${dir.path}/$versionedFallback';
      if (modelDirectoryExists(candidate)) {
        return candidate;
      }
    }
    return primary;
  }

  /// Checks synchronously whether [path] points to a populated directory.
  static bool modelDirectoryExists(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final dir = Directory(trimmed);
    if (!dir.existsSync()) return false;
    return dir.listSync(followLinks: false).isNotEmpty;
  }

  @override
  Stream<VoskRawEvent> get transcriptEvents => _sharedEvents ??= _eventChannel
      .receiveBroadcastStream()
      .map(parseVoskChannelEvent)
      .where((event) => event != null)
      .cast<VoskRawEvent>()
      .asBroadcastStream();

  @override
  Stream<VoskRawEvent> get wakeWordEvents =>
      _sharedWakeWordEvents ??= _wakeWordEventChannel
          .receiveBroadcastStream()
          .map(parseVoskChannelEvent)
          .where((event) => event != null)
          .cast<VoskRawEvent>()
          .asBroadcastStream();

  @override
  Future<void> initModel(String modelPath) =>
      _methodChannel.invokeMethod<void>('initModel', {'modelPath': modelPath});

  @override
  Future<void> startListening({double sampleRate = 16000.0}) => _methodChannel
      .invokeMethod<void>('startListening', {'sampleRate': sampleRate});

  @override
  Future<void> stopListening() =>
      _methodChannel.invokeMethod<void>('stopListening');

  @override
  Future<void> startWakeWord({double sampleRate = 16000.0}) => _methodChannel
      .invokeMethod<void>('startWakeWord', {'sampleRate': sampleRate});

  @override
  Future<void> stopWakeWord({bool keepAudioForCommand = false}) =>
      _methodChannel.invokeMethod<void>('stopWakeWord', {
        'keepAudioForCommand': keepAudioForCommand,
      });

  @override
  Future<void> dispose() => _methodChannel.invokeMethod<void>('dispose');
}
