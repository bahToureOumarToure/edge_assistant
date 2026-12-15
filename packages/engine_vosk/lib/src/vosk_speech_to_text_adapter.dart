/// `SpeechToTextPort` implementation backed by Android Vosk streaming STT.
library;

import 'dart:async';
import 'dart:collection';

import 'package:domain/domain.dart';
import 'package:engine_vosk/src/vosk_channel_client.dart';
import 'package:engine_vosk/src/wake_word_matcher.dart';
import 'package:flutter/services.dart';

class _VoskListenSession {
  final Queue<Result<Transcript>> _pending = Queue<Result<Transcript>>();
  Completer<void>? _wake;
  bool _closed = false;

  bool get isClosed => _closed;
  bool get hasPending => _pending.isNotEmpty;

  Result<Transcript> takeNext() => _pending.removeFirst();

  void push(Result<Transcript> item) {
    if (_closed) return;
    _pending.addLast(item);
    _signal();
  }

  void finish() {
    if (_closed) return;
    _closed = true;
    _signal();
  }

  Future<void> waitForEvent() {
    if (_closed || _pending.isNotEmpty) {
      return Future<void>.syncValue(null);
    }
    final completer = _wake ??= Completer<void>();
    return completer.future;
  }

  void _signal() {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) {
      _wake = null;
      wake.complete();
    }
  }
}

/// Adapter exposing offline French Vosk speech recognition via
/// [SpeechToTextPort].
class VoskSpeechToTextAdapter implements SpeechToTextPort {
  /// Creates a [VoskSpeechToTextAdapter].
  ///
  /// [wakeWordMatcher] removes a leading wake phrase from transcripts: after
  /// a hands-free trigger the microphone is handed over without a gap, so
  /// the first words heard may still be "Hey ENIAD".
  new({
    VoskModelPathResolver? modelPathResolver,
    VoskClient? client,
    this.sampleRate = 16000.0,
    bool Function(String path)? modelDirectoryChecker,
    WakeWordMatcher wakeWordMatcher = const WakeWordMatcher(),
  }) : _wakeWordMatcher = wakeWordMatcher,
       _modelPathResolver =
           modelPathResolver ?? MethodChannelVoskClient.resolveDefaultModelPath,
       _client = client ?? MethodChannelVoskClient(),
       _modelDirectoryChecker =
           modelDirectoryChecker ??
           MethodChannelVoskClient.modelDirectoryExists;

  final WakeWordMatcher _wakeWordMatcher;
  final VoskModelPathResolver _modelPathResolver;
  final VoskClient _client;
  final bool Function(String path) _modelDirectoryChecker;

  /// Audio capture sample rate in Hz (default 16 kHz for Vosk small-fr).
  final double sampleRate;

  bool _isInitialized = false;
  Future<Result<void>>? _inflightInit;
  _VoskListenSession? _activeSession;
  StreamSubscription<VoskRawEvent>? _activeSub;

  /// Whether the Vosk model directory has been loaded natively.
  bool get isLoaded => _isInitialized;

  /// Preloads the Vosk model into native memory without blocking the UI.
  Future<Result<void>> preload() {
    if (_isInitialized) {
      return Future<Result<void>>.syncValue(const Success(null));
    }
    final existing = _inflightInit;
    if (existing != null) return existing;

    final future = _performInit();
    _inflightInit = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inflightInit, future)) {
          _inflightInit = null;
        }
      }),
    );
    return future;
  }

  Future<Result<void>> _performInit() async {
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
      _isInitialized = true;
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
  Stream<Result<Transcript>> listen() async* {
    if (_activeSession != null || _activeSub != null) {
      await _closeActiveSession(stopNative: true);
    }

    final session = _VoskListenSession();
    _activeSession = session;

    final initRes = await preload();
    if (session.isClosed || !identical(_activeSession, session)) {
      return;
    }
    if (initRes case Err<void>(:final failure)) {
      _activeSession = null;
      session.finish();
      yield Err(failure);
      return;
    }

    final sub = _client.transcriptEvents.listen(
      (rawEvent) {
        if (session.isClosed || !identical(_activeSession, session)) {
          return;
        }
        final rawText = rawEvent.text.trim();
        final isClosingEvent =
            rawEvent.isFinal &&
            (rawEvent.type == 'final' ||
                rawEvent.type == 'timeout' ||
                rawText.isNotEmpty);
        final trimmed = _wakeWordMatcher.stripLeadingWakePhrase(rawText);
        if (trimmed.isEmpty && !isClosingEvent) {
          return;
        }
        session.push(
          Success(
            Transcript(
              text: trimmed,
              isFinal: isClosingEvent,
              confidence: rawEvent.confidence,
            ),
          ),
        );
        if (isClosingEvent) {
          session.finish();
        }
      },
      onError: (Object error, StackTrace _) {
        if (session.isClosed || !identical(_activeSession, session)) {
          return;
        }
        final failure = error is PlatformException
            ? _mapPlatformException(error)
            : InferenceFailure(
                message: 'Erreur de capture vocale Vosk.',
                cause: error,
              );
        session
          ..push(Err(failure))
          ..finish();
      },
      onDone: session.finish,
    );
    _activeSub = sub;

    try {
      try {
        await _client.startListening(sampleRate: sampleRate);
      } on PlatformException catch (error) {
        session
          ..push(Err(_mapPlatformException(error)))
          ..finish();
      } on Object catch (error) {
        session
          ..push(
            Err(
              InferenceFailure(
                message: "Impossible de démarrer l'écoute vocale.",
                cause: error,
              ),
            ),
          )
          ..finish();
      }

      while (true) {
        while (session.hasPending) {
          yield session.takeNext();
        }
        if (session.isClosed) {
          break;
        }
        await session.waitForEvent();
      }
    } finally {
      if (identical(_activeSession, session)) {
        _activeSession = null;
      }
      session.finish();
      if (identical(_activeSub, sub)) {
        _activeSub = null;
      }
      unawaited(sub.cancel());
    }
  }

  @override
  Future<Result<void>> stop() async {
    try {
      await _closeActiveSession(stopNative: true);
      return const Success(null);
    } on PlatformException catch (error) {
      return Err(_mapPlatformException(error));
    } on Object catch (error) {
      return Err(
        InferenceFailure(
          message: "Impossible d'arrêter l'écoute Vosk.",
          cause: error,
        ),
      );
    }
  }

  /// Releases native Vosk model and recognizer allocations.
  Future<void> dispose() async {
    await _activeSub?.cancel();
    _activeSub = null;
    await _closeActiveSession(stopNative: true);
    _isInitialized = false;
    try {
      await _client.dispose();
    } on Object {
      // Best-effort native cleanup.
    }
  }

  Future<void> _closeActiveSession({required bool stopNative}) async {
    final session = _activeSession;
    _activeSession = null;
    session?.finish();

    final sub = _activeSub;
    _activeSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }

    if (stopNative) {
      await _client.stopListening();
    }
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
