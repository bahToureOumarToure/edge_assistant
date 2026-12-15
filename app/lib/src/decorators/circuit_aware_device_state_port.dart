/// Decorator projecting cloud circuit-breaker status onto [DeviceStatePort].
library;

import 'dart:async';

import 'package:domain/domain.dart';

/// Wraps a [DeviceStatePort] so [DeviceState.isCloudCircuitOpen] reflects the
/// live state of `CircuitBreakerLlmPort` and [DeviceState.isCloudConfigured]
/// reflects what the cloud proxy reported (enabling `RequestRouter` Rule 3).
class CircuitAwareDeviceStatePort implements DeviceStatePort {
  /// Creates a [CircuitAwareDeviceStatePort].
  const new({
    required this._delegate,
    required this._isCircuitOpen,
    required this._circuitOpenChanges,
    bool Function()? isCloudConfigured,
    Stream<bool>? cloudConfiguredChanges,
  }) : _isCloudConfigured = isCloudConfigured ?? _alwaysConfigured,
       _cloudConfiguredChanges = cloudConfiguredChanges;

  static bool _alwaysConfigured() => true;

  final DeviceStatePort _delegate;
  final bool Function() _isCircuitOpen;
  final Stream<bool> _circuitOpenChanges;
  final bool Function() _isCloudConfigured;
  final Stream<bool>? _cloudConfiguredChanges;

  @override
  Future<Result<DeviceState>> current() async {
    final res = await _delegate.current();
    return switch (res) {
      Success<DeviceState>(:final value) => Success(_applyCircuitState(value)),
      Err<DeviceState>(:final failure) => Err(failure),
    };
  }

  @override
  Stream<DeviceState> states() {
    late final StreamController<DeviceState> controller;
    StreamSubscription<DeviceState>? stateSub;
    StreamSubscription<bool>? circuitSub;
    StreamSubscription<bool>? configuredSub;
    DeviceState? latestDelegateState;
    DeviceState? lastEmitted;

    void emitMerged() {
      final base = latestDelegateState;
      if (base == null || controller.isClosed) return;
      final merged = _applyCircuitState(base);
      if (merged != lastEmitted) {
        lastEmitted = merged;
        controller.add(merged);
      }
    }

    controller = StreamController<DeviceState>(
      onListen: () {
        stateSub = _delegate.states().listen(
          (state) {
            latestDelegateState = state;
            emitMerged();
          },
          onError: controller.addError,
        );
        void onCloudStatusChanged(Object? _) {
          if (latestDelegateState != null) {
            emitMerged();
          } else {
            unawaited(
              current().then((res) {
                if (res case Success<DeviceState>(:final value)) {
                  latestDelegateState = value;
                  emitMerged();
                }
              }),
            );
          }
        }

        circuitSub = _circuitOpenChanges.listen(onCloudStatusChanged);
        configuredSub = _cloudConfiguredChanges?.listen(onCloudStatusChanged);
      },
      onCancel: () async {
        await stateSub?.cancel();
        await circuitSub?.cancel();
        await configuredSub?.cancel();
      },
    );

    return controller.stream;
  }

  DeviceState _applyCircuitState(DeviceState base) => base.copyWith(
        isCloudCircuitOpen: base.isCloudCircuitOpen || _isCircuitOpen(),
        isCloudConfigured: base.isCloudConfigured && _isCloudConfigured(),
      );
}
