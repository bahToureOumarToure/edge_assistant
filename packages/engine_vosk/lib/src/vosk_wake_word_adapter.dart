/// `WakeWordPort` implementation backed by continuous offline Vosk capture.
library;

import 'dart:async';

import 'package:domain/domain.dart';
import 'package:engine_vosk/src/vosk_channel_client.dart';
import 'package:engine_vosk/src/wake_word_matcher.dart';
import 'package:flutter/services.dart';

/// Hands-free wake-word detector sharing the loaded Vosk model (`Hey ENIAD`).
class VoskWakeWordAdapter implements WakeWordPort {
  /// Creates a [VoskWakeWordAdapter].
  new({
    VoskModelPathResolver? modelPathResolver,
    VoskClient? client,
    this.sampleRate = 16000.0,
    bool Function(String path)? modelDirectoryChecker,
    WakeWordMatcher? matcher,
    this.cooldown = const Duration(milliseconds: 1500),
    this.handOffWindow = const Duration(seconds: 3),
    DateTime Function()? now,
  }) : _modelPathResolver =
           modelPathResolver ?? MethodChannelVoskClient.resolveDefaultModelPath,
       _client = client ?? MethodChannelVoskClient(),
       _modelDirectoryChecker =
           modelDirectoryChecker ??
           MethodChannelVoskClient.modelDirectoryExists,
       _matcher = matcher ?? const WakeWordMatcher(),
       _now = now ?? _defaultNow;

  final VoskModelPathResolver _modelPathResolver;
  final VoskClient _client;
  final bool Function(String path) _modelDirectoryChecker;
  final WakeWordMatcher _matcher;
  final DateTime Function() _now;

  /// Audio capture sample rate in Hz (default 16 kHz for Vosk small-fr).
  final double sampleRate;

  /// Minimum interval between emitted wake events for consecutive partials.
  final Duration cooldown;

  /// When [stop] follows a wake event within this window, the microphone is
  /// handed over to the command capture instead of being released, so the
  /// words said right after the wake phrase are not lost.
  final Duration handOffWindow;

  final StreamController<Result<WakeEvent>> _controller =
      StreamController<Result<WakeEvent>>.broadcast();

  StreamSubscription<VoskRawEvent>? _subscription;
  Future<Result<void>>? _inflightStart;
  bool _isModelInitialized = false;
  bool _isActive = false;
  DateTime? _lastTriggeredAt;
  DateTime? _handOffEligibleSince;

  static DateTime _defaultNow() => DateTime.now().toUtc();

  /// Whether continuous wake-word capture is currently active.
  bool get isActive => _isActive;

  @override
  Stream<Result<WakeEvent>> events() => _controller.stream;

  @override
  Future<Result<void>> start() {
    if (_isActive) {
      return Future<Result<void>>.syncValue(const Success(null));
    }
    final existing = _inflightStart;
    if (existing != null) return existing;

    final future = _startInternal();
    _inflightStart = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inflightStart, future)) {
          _inflightStart = null;
        }
      }),
    );
    return future;
  }

  Future<Result<void>> _startInternal() async {
    final initRes = await _ensureModelInitialized();
    if (initRes case Err<void>(:final failure)) {
      return Err(failure);
    }

    final prevSub = _subscription;
    _subscription = null;
    if (prevSub != null) {
      unawaited(prevSub.cancel());
    }
    _subscription = _client.wakeWordEvents.listen(
      (rawEvent) {
        final text = rawEvent.text.trim();
        if (text.isEmpty) return;

        final matchedKeyword = _matcher.match(text);
        if (matchedKeyword == null) return;

        final currentTime = _now().toUtc();
        final last = _lastTriggeredAt;
        if (last != null && currentTime.difference(last) < cooldown) {
          return;
        }
        _lastTriggeredAt = currentTime;
        _handOffEligibleSince = currentTime;
        if (!_controller.isClosed) {
          _controller.add(
            Success(
              WakeEvent(
                timestamp: currentTime,
                keyword: matchedKeyword,
                confidence: rawEvent.confidence,
              ),
            ),
          );
        }
      },
      onError: (Object error, StackTrace _) {
        final failure = error is PlatformException
            ? _mapPlatformException(error)
            : InferenceFailure(
                message: 'Erreur de détection du mot d’éveil.',
                cause: error,
              );
        _isActive = false;
        if (!_controller.isClosed) {
          _controller.add(Err(failure));
        }
      },
    );

    try {
      await _client.startWakeWord(sampleRate: sampleRate);
      _isActive = true;
      return const Success(null);
    } on PlatformException catch (error) {
      await _subscription?.cancel();
      _subscription = null;
      _isActive = false;
      return Err(_mapPlatformException(error));
    } on Object catch (error) {
      await _subscription?.cancel();
      _subscription = null;
      _isActive = false;
      return Err(
        InferenceFailure(
          message: "Impossible de démarrer l'écoute mains libres.",
          cause: error,
        ),
      );
    }
  }

  Future<Result<void>> _ensureModelInitialized() async {
    if (_isModelInitialized) {
      return const Success(null);
    }
    try {
      final modelPath = await _modelPathResolver();
      if (!_modelDirectoryChecker(modelPath)) {
        return Err(
          ModelNotReadyFailure(
            message: 'Modèle vocal Vosk introuvable : $modelPath',
          ),
        );
      }
      await _client.initModel(modelPath);
      _isModelInitialized = true;
      return const Success(null);
    } on PlatformException catch (error) {
      return Err(_mapPlatformException(error));
    } on Object catch (error) {
      return Err(
        ModelNotReadyFailure(
          message: 'Impossible de charger le modèle vocal Vosk.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> stop() async {
    final eligibleSince = _handOffEligibleSince;
    _handOffEligibleSince = null;
    final keepAudio =
        _isActive &&
        eligibleSince != null &&
        _now().toUtc().difference(eligibleSince) <= handOffWindow;
    _isActive = false;
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    try {
      await _client.stopWakeWord(keepAudioForCommand: keepAudio);
      return const Success(null);
    } on PlatformException catch (error) {
      return Err(_mapPlatformException(error));
    } on Object catch (error) {
      return Err(
        InferenceFailure(
          message: "Impossible d'arrêter l'écoute mains libres.",
          cause: error,
        ),
      );
    }
  }

  /// Stops wake-word capture and closes the broadcast stream.
  Future<void> dispose() async {
    await stop();
    await _controller.close();
  }

  Failure _mapPlatformException(PlatformException error) {
    final msg = error.message ?? error.code;
    return switch (error.code) {
      'PERMISSION_DENIED' => PermissionFailure(message: msg, cause: error),
      'MODEL_NOT_FOUND' ||
      'MODEL_LOAD_FAILED' => ModelNotReadyFailure(message: msg, cause: error),
      _ => InferenceFailure(message: msg, cause: error),
    };
  }
}
