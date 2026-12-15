/// Runtime device state (network, thermal status, memory, circuit state).
library;

import 'package:meta/meta.dart';

/// Connectivity mode observed on the device.
enum NetworkType {
  /// Connected to a Wi-Fi network.
  wifi,

  /// Connected to a cellular network.
  cellular,

  /// Offline or airplane mode.
  offline,
}

/// Coarse thermal status reported by the device.
enum ThermalState {
  /// Normal operating temperature.
  normal,

  /// Warm device; cloud offloading is preferred when available.
  warm,

  /// Hot device; thermal throttling likely on CPU.
  hot,
}

/// Application operating mode.
enum AppMode {
  /// Standard interactive assistant mode.
  normal,

  /// Benchmark test mode running fixed questions on local and cloud.
  test,
}

/// Snapshot of device conditions used by routing and telemetry.
@immutable
class DeviceState {
  /// Creates a [DeviceState].
  const new({
    required this.network,
    required this.thermal,
    required this.freeRamMb,
    this.isCloudCircuitOpen = false,
    this.isCloudConfigured = true,
  });

  /// Active network connectivity.
  final NetworkType network;

  /// Current thermal state.
  final ThermalState thermal;

  /// Available free RAM in megabytes.
  final int freeRamMb;

  /// Whether the cloud circuit breaker is currently open.
  final bool isCloudCircuitOpen;

  /// Whether a cloud backend is configured server-side.
  ///
  /// `false` once the proxy reported that no cloud LLM is configured: the
  /// router then keeps requests local without any network round trip.
  final bool isCloudConfigured;

  /// Whether any network transport is available.
  bool get hasNetwork => network != NetworkType.offline;

  /// Whether a cloud request can be attempted right now: network present,
  /// circuit closed and a cloud backend configured.
  bool get isCloudReachable =>
      hasNetwork && !isCloudCircuitOpen && isCloudConfigured;

  /// Whether the device is warm or hot.
  bool get isWarmOrHot =>
      thermal == ThermalState.warm || thermal == ThermalState.hot;

  /// Returns a copy with overridden fields.
  DeviceState copyWith({
    NetworkType? network,
    ThermalState? thermal,
    int? freeRamMb,
    bool? isCloudCircuitOpen,
    bool? isCloudConfigured,
  }) =>
      DeviceState(
        network: network ?? this.network,
        thermal: thermal ?? this.thermal,
        freeRamMb: freeRamMb ?? this.freeRamMb,
        isCloudCircuitOpen: isCloudCircuitOpen ?? this.isCloudCircuitOpen,
        isCloudConfigured: isCloudConfigured ?? this.isCloudConfigured,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeviceState &&
          other.network == network &&
          other.thermal == thermal &&
          other.freeRamMb == freeRamMb &&
          other.isCloudCircuitOpen == isCloudCircuitOpen &&
          other.isCloudConfigured == isCloudConfigured);

  @override
  int get hashCode =>
      Object.hash(
        network,
        thermal,
        freeRamMb,
        isCloudCircuitOpen,
        isCloudConfigured,
      );

  @override
  String toString() =>
      'DeviceState(network: $network, thermal: $thermal, '
      'freeRamMb: $freeRamMb, isCloudCircuitOpen: $isCloudCircuitOpen, '
      'isCloudConfigured: $isCloudConfigured)';
}
