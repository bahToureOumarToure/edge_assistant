/// WorkManager background outbox synchronization (section 3.6.5 & 3.6.6).
library;

import 'dart:async';

import 'package:adapters/adapters.dart';
import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:workmanager/workmanager.dart' as wm;

/// Background isolate [DeviceStatePort] reflecting WorkManager's unmetered
/// constraint when `MainActivity` channels are not attached.
class _WorkmanagerDeviceStatePort implements DeviceStatePort {
  const new();

  static const DeviceState _assumedWifiState = DeviceState(
    network: NetworkType.wifi,
    thermal: ThermalState.normal,
    freeRamMb: 2048,
  );

  @override
  Future<Result<DeviceState>> current() =>
      Future<Result<DeviceState>>.syncValue(const Success(_assumedWifiState));

  @override
  Stream<DeviceState> states() => const Stream<DeviceState>.empty();
}

/// Outcome of [publishTerminalBenchmarkRuns].
typedef BenchmarkRunPublication = ({int published, bool hadFailure});

/// Publishes every finished benchmark run not yet sent to Supabase.
///
/// The back-office view `completed_measurements_v` hides benchmark
/// measurements until their run row exists with status `completed`, so
/// this must follow every measurement upload, manual or in background.
/// Only terminal runs are sent: the anon key may insert but never update,
/// so a run published while `running` would stay hidden for good.
Future<BenchmarkRunPublication> publishTerminalBenchmarkRuns({
  required DriftBenchmarkRunStore runStore,
  required SupabaseMeasurementStoreAdapter adapter,
}) async {
  if (await runStore.isBenchmarkRunning()) {
    return (published: 0, hadFailure: false);
  }
  final runsRes = await runStore.unsyncedTerminalRuns();
  if (runsRes case Err<List<BenchmarkRun>>()) {
    return (published: 0, hadFailure: true);
  }
  final runs = (runsRes as Success<List<BenchmarkRun>>).value;
  var published = 0;
  var hadFailure = false;
  for (final run in runs) {
    final uploadRes = await adapter.upsertBenchmarkRun(run);
    if (uploadRes.isSuccess) {
      await runStore.markRunSynced(run.id);
      published++;
    } else {
      hadFailure = true;
    }
  }
  return (published: published, hadFailure: hadFailure);
}

/// Top-level WorkManager entrypoint executing headless SQLite WAL sync.
@pragma('vm:entry-point')
void edgeAssistantWorkmanagerDispatcher() {
  wm.Workmanager().executeTask(
    (taskName, inputData) => runBackgroundSyncTask(),
  );
}

/// Executes one background synchronization cycle against SQLite WAL & Supabase.
///
/// Honors `benchmark_running` stored in `sync_metadata` so sync never runs in
/// parallel with a benchmark series (section 3.6.6).
Future<bool> runBackgroundSyncTask({
  EdgeAssistantDatabase? databaseOverride,
  RemoteMeasurementStorePort? remoteStoreOverride,
  SupabaseMeasurementStoreAdapter? runStoreAdapterOverride,
  DeviceStatePort? deviceStateOverride,
  ConfigPort? configOverride,
  DateTime Function()? now,
}) async {
  final clock = now ?? () => DateTime.now().toUtc();
  final ownsDb = databaseOverride == null;
  final db =
      databaseOverride ??
      await EdgeAssistantDatabase.openDefault(inBackground: false);

  FlutterSupabaseTableGateway? ownedGateway;
  try {
    final runStore = DriftBenchmarkRunStore(db);
    if (await runStore.isBenchmarkRunning()) {
      return true;
    }

    late final RemoteMeasurementStorePort remoteStore;
    var supabaseAdapter = runStoreAdapterOverride;

    if (remoteStoreOverride != null) {
      remoteStore = remoteStoreOverride;
    } else if (supabaseAdapter != null) {
      remoteStore = supabaseAdapter;
    } else {
      final runtimeCfg = SupabaseRuntimeConfig.fromEnvironment();
      if (!runtimeCfg.isConfigured) {
        return true;
      }
      ownedGateway = FlutterSupabaseTableGateway.forConfig(runtimeCfg);
      supabaseAdapter = SupabaseMeasurementStoreAdapter(gateway: ownedGateway);
      remoteStore = supabaseAdapter;
    }

    final outbox = DriftOutboxAdapter(db);
    final syncUseCase = SyncMeasurements(
      outboxPort: outbox,
      remoteStore: remoteStore,
      deviceStatePort:
          deviceStateOverride ?? const _WorkmanagerDeviceStatePort(),
      configPort: configOverride ?? LocalConfigAdapter(),
      now: clock,
    );

    var syncedAny = false;
    var hadTransientFailure = false;
    for (var pass = 0; pass < 10; pass++) {
      if (await runStore.isBenchmarkRunning()) {
        break;
      }
      final res = await syncUseCase.execute();
      switch (res) {
        case Err<SyncResult>():
          hadTransientFailure = true;
          pass = 10;
        case Success<SyncResult>(:final value):
          if (value.syncedCount > 0) {
            syncedAny = true;
          }
          if (value.failedCount > 0) {
            hadTransientFailure = true;
            pass = 10;
          } else if (value.syncedCount == 0 || value.skippedReason != null) {
            pass = 10;
          }
      }
    }

    if (supabaseAdapter != null) {
      final publication = await publishTerminalBenchmarkRuns(
        runStore: runStore,
        adapter: supabaseAdapter,
      );
      if (publication.published > 0) syncedAny = true;
      if (publication.hadFailure) hadTransientFailure = true;
    }

    if (syncedAny) {
      await runStore.writeLastSyncAt(clock().toUtc());
    }
    return !hadTransientFailure;
  } finally {
    await ownedGateway?.close();
    if (ownsDb) {
      await db.close();
    }
  }
}

/// Thin wrapper over `package:workmanager` for testability.
abstract interface class WorkmanagerGateway {
  /// Initializes WorkManager with the top-level background dispatcher.
  Future<void> initialize(Function callbackDispatcher);

  /// Schedules periodic sync constrained to unmetered Wi-Fi & idle device.
  Future<void> registerPeriodicSync({
    required String uniqueName,
    required String taskName,
    required Duration frequency,
    required wm.Constraints constraints,
    required wm.ExistingPeriodicWorkPolicy existingWorkPolicy,
  });

  /// Schedules one immediate unmetered sync request (e.g. post-benchmark).
  Future<void> registerOneOffSync({
    required String uniqueName,
    required String taskName,
    required wm.Constraints constraints,
    required wm.ExistingWorkPolicy existingWorkPolicy,
  });

  /// Cancels any pending task with [uniqueName].
  Future<void> cancelByUniqueName(String uniqueName);
}

/// Production [WorkmanagerGateway] delegating to `wm.Workmanager`.
class FlutterWorkmanagerGateway implements WorkmanagerGateway {
  /// Creates a [FlutterWorkmanagerGateway].
  const new();

  @override
  Future<void> initialize(Function callbackDispatcher) =>
      wm.Workmanager().initialize(callbackDispatcher);

  @override
  Future<void> registerPeriodicSync({
    required String uniqueName,
    required String taskName,
    required Duration frequency,
    required wm.Constraints constraints,
    required wm.ExistingPeriodicWorkPolicy existingWorkPolicy,
  }) => wm.Workmanager().registerPeriodicTask(
    uniqueName,
    taskName,
    frequency: frequency,
    constraints: constraints,
    existingWorkPolicy: existingWorkPolicy,
  );

  @override
  Future<void> registerOneOffSync({
    required String uniqueName,
    required String taskName,
    required wm.Constraints constraints,
    required wm.ExistingWorkPolicy existingWorkPolicy,
  }) => wm.Workmanager().registerOneOffTask(
    uniqueName,
    taskName,
    constraints: constraints,
    existingWorkPolicy: existingWorkPolicy,
  );

  @override
  Future<void> cancelByUniqueName(String uniqueName) =>
      wm.Workmanager().cancelByUniqueName(uniqueName);
}

/// Coordinates WorkManager scheduling & pause/resume around benchmarks.
class BackgroundSyncScheduler {
  /// Creates a [BackgroundSyncScheduler].
  const new({
    required this._runStore,
    WorkmanagerGateway? gateway,
  }) : _gateway = gateway ?? const FlutterWorkmanagerGateway();

  /// Unique periodic WorkManager identifier.
  static const String periodicUniqueName = 'edge_assistant_outbox_periodic';

  /// Unique one-off post-benchmark WorkManager identifier.
  static const String oneOffUniqueName = 'edge_assistant_outbox_once';

  /// Task name forwarded to `Workmanager.executeTask`.
  static const String taskName = 'sync_outbox_measurements';

  final DriftBenchmarkRunStore _runStore;
  final WorkmanagerGateway _gateway;

  /// Initializes WorkManager and registers periodic Wi-Fi + idle sync.
  Future<void> initialize() async {
    await _gateway.initialize(edgeAssistantWorkmanagerDispatcher);
    await schedulePeriodicSync();
  }

  /// Registers the 15-minute Wi-Fi + device-idle periodic outbox upload.
  Future<void> schedulePeriodicSync() => _gateway.registerPeriodicSync(
    uniqueName: periodicUniqueName,
    taskName: taskName,
    frequency: const Duration(minutes: 15),
    constraints: wm.Constraints(
      networkType: wm.NetworkType.unmetered,
      requiresDeviceIdle: true,
    ),
    existingWorkPolicy: wm.ExistingPeriodicWorkPolicy.update,
  );

  /// Suspends background synchronization for the duration of a benchmark run.
  Future<void> pauseForBenchmark() async {
    await _runStore.setBenchmarkRunning(running: true);
    await _gateway.cancelByUniqueName(periodicUniqueName);
    await _gateway.cancelByUniqueName(oneOffUniqueName);
  }

  /// Resumes periodic synchronization after a benchmark series finishes and
  /// enqueues an unmetered catch-up run.
  Future<void> resumeAfterBenchmark() async {
    await _runStore.setBenchmarkRunning(running: false);
    await schedulePeriodicSync();
    await _gateway.registerOneOffSync(
      uniqueName: oneOffUniqueName,
      taskName: taskName,
      constraints: wm.Constraints(networkType: wm.NetworkType.unmetered),
      existingWorkPolicy: wm.ExistingWorkPolicy.replace,
    );
  }
}
