/// Fail-fast cloud circuit breaker decorator (Increment I5, section 3.5).
library;

import 'dart:async';

import 'package:domain/domain.dart';

/// Current state of [CircuitBreakerLlmPort].
enum CircuitState {
  /// Normal operation forwarding calls to the cloud delegate.
  closed,

  /// Fast-failing calls for `cooldownDuration` after consecutive failures.
  open,

  /// Cooldown elapsed; allowing one probe call to test cloud recovery.
  halfOpen,
}

/// Wraps a cloud [LlmPort] with a closed/open/half-open circuit breaker.
///
/// Opens after [failureThreshold] consecutive infrastructure/network failures
/// (`NetworkFailure`, `InferenceFailure`, `ModelNotReadyFailure`,
/// `UnexpectedFailure`). Ignores cooperative cancellations and validation or
/// privacy errors so user actions never trip the cloud circuit breaker.
class CircuitBreakerLlmPort implements LlmPort {
  /// Creates a [CircuitBreakerLlmPort].
  new({
    required this._delegate,
    this.failureThreshold = 3,
    this.cooldownDuration = const Duration(seconds: 60),
    DateTime Function()? now,
  }) : assert(failureThreshold > 0, 'failureThreshold must be positive'),
       _now = now ?? _defaultNow;

  final LlmPort _delegate;

  /// Consecutive cloud failures required before opening the circuit.
  final int failureThreshold;

  /// Duration the circuit stays open before allowing a single half-open probe.
  final Duration cooldownDuration;

  final DateTime Function() _now;
  final StreamController<bool> _openChangesController =
      StreamController<bool>.broadcast();

  CircuitState _state = CircuitState.closed;
  int _consecutiveFailures = 0;
  DateTime? _openedAt;
  bool _lastNotifiedOpen = false;

  static DateTime _defaultNow() => DateTime.now().toUtc();

  /// Effective circuit state accounting for elapsed [cooldownDuration].
  CircuitState get state {
    if (_state == CircuitState.open && _openedAt != null) {
      final elapsed = _now().toUtc().difference(_openedAt!);
      if (elapsed >= cooldownDuration) {
        return CircuitState.halfOpen;
      }
    }
    return _state;
  }

  /// Whether calls are currently blocked by an open circuit breaker.
  bool get isOpen => state == CircuitState.open;

  /// Consecutive failures observed since the last successful cloud response.
  int get consecutiveFailures => _consecutiveFailures;

  /// Broadcast stream emitting whenever [isOpen] transitions.
  Stream<bool> get openChanges => _openChangesController.stream;

  @override
  bool get isLoaded => _delegate.isLoaded;

  @override
  Future<Result<void>> preload() => _delegate.preload();

  /// Manually closes the circuit and resets the failure counter.
  void reset() {
    _consecutiveFailures = 0;
    _openedAt = null;
    _state = CircuitState.closed;
    _emitOpenIfChanged(open: false);
  }

  /// Closes internal state-change stream resources.
  Future<void> dispose() => _openChangesController.close();

  @override
  Stream<Result<Token>> generate(
    Prompt prompt,
    GenerationParams params,
    CancelToken cancelToken,
  ) async* {
    if (prompt.containsSensitiveData) {
      yield const Err(
        PrivacyViolationFailure(
          message: 'Données personnelles : envoi au cloud refusé.',
        ),
      );
      return;
    }

    final currentState = state;
    if (currentState == CircuitState.open) {
      yield const Err(CircuitOpenFailure());
      return;
    }
    if (currentState == CircuitState.halfOpen) {
      _state = CircuitState.halfOpen;
    }

    Failure? recordedFailure;
    var receivedSuccessToken = false;

    final iterator = StreamIterator<Result<Token>>(
      _delegate.generate(prompt, params, cancelToken),
    );
    try {
      while (await iterator.moveNext()) {
        final chunk = iterator.current;
        switch (chunk) {
          case Success<Token>():
            receivedSuccessToken = true;
            yield chunk;
          case Err<Token>(:final failure):
            recordedFailure = failure;
            if (_countsTowardCircuit(failure)) {
              _onFailure();
            }
            yield chunk;
        }
        if (recordedFailure != null) break;
      }
    } finally {
      unawaited(iterator.cancel());
      if (recordedFailure == null &&
          receivedSuccessToken &&
          !cancelToken.isCancelled) {
        _onSuccess();
      }
    }
  }

  bool _countsTowardCircuit(Failure failure) => switch (failure) {
        CancelledFailure() => false,
        ValidationFailure() => false,
        PrivacyViolationFailure() => false,
        UnsupportedCommandFailure() => false,
        PermissionFailure() => false,
        StorageFailure() => false,
        CircuitOpenFailure() => true,
        NetworkFailure() => true,
        InferenceFailure() => true,
        ModelNotReadyFailure() => true,
        UnexpectedFailure() => true,
      };

  void _onSuccess() {
    _consecutiveFailures = 0;
    _openedAt = null;
    _state = CircuitState.closed;
    _emitOpenIfChanged(open: false);
  }

  void _onFailure() {
    _consecutiveFailures++;
    if (_state == CircuitState.halfOpen ||
        _consecutiveFailures >= failureThreshold) {
      _state = CircuitState.open;
      _openedAt = _now().toUtc();
      _emitOpenIfChanged(open: true);
    }
  }

  void _emitOpenIfChanged({required bool open}) {
    if (_lastNotifiedOpen == open) return;
    _lastNotifiedOpen = open;
    if (!_openChangesController.isClosed) {
      _openChangesController.add(open);
    }
  }
}
