import 'dart:io';
import 'dart:math';

import 'package:adapters/adapters.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:edge_assistant/src/sync/background_sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmanager/workmanager.dart' as wm;

class _RecordingWorkmanagerGateway implements WorkmanagerGateway {
  final List<String> log = [];
  Function? registeredDispatcher;
  wm.Constraints? periodicConstraints;
  wm.Constraints? oneOffConstraints;

  @override
  Future<void> initialize(Function callbackDispatcher) async {
    registeredDispatcher = callbackDispatcher;
    log.add('init');
  }

  @override
  Future<void> registerPeriodicSync({
    required String uniqueName,
    required String taskName,
    required Duration frequency,
    required wm.Constraints constraints,
    required wm.ExistingPeriodicWorkPolicy existingWorkPolicy,
  }) async {
    periodicConstraints = constraints;
    log.add('periodic:$uniqueName');
  }

  @override
  Future<void> registerOneOffSync({
    required String uniqueName,
    required String taskName,
    required wm.Constraints constraints,
    required wm.ExistingWorkPolicy existingWorkPolicy,
  }) async {
    oneOffConstraints = constraints;
    log.add('oneOff:$uniqueName');
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    log.add('cancel:$uniqueName');
  }
}

class _RecordingTableGateway implements SupabaseTableGateway {
  new({this.fail = false});

  final bool fail;
  final List<String> tables = [];

  @override
  Future<void> upsertIgnoreDuplicates({
    required String table,
    required List<Map<String, Object?>> rows,
    required String onConflict,
  }) async {
    if (fail) throw const SocketException('hors ligne');
    tables.add(table);
  }

  @override
  Future<void> close() async {}
}

void main() {
  test(
    'BackgroundSyncScheduler enforces Wi-Fi + idle & suspends on benchmark',
    () async {
      final db = EdgeAssistantDatabase.forTesting();
      final runStore = DriftBenchmarkRunStore(db);
      final gateway = _RecordingWorkmanagerGateway();
      final scheduler = BackgroundSyncScheduler(
        runStore: runStore,
        gateway: gateway,
      );

      try {
        await scheduler.initialize();
        expect(
          gateway.registeredDispatcher,
          equals(edgeAssistantWorkmanagerDispatcher),
        );
        expect(
          gateway.periodicConstraints?.networkType,
          equals(wm.NetworkType.unmetered),
        );
        expect(gateway.periodicConstraints?.requiresDeviceIdle, isTrue);

        await scheduler.pauseForBenchmark();
        expect(await runStore.isBenchmarkRunning(), isTrue);
        expect(
          gateway.log,
          contains('cancel:${BackgroundSyncScheduler.periodicUniqueName}'),
        );

        await scheduler.resumeAfterBenchmark();
        expect(await runStore.isBenchmarkRunning(), isFalse);
        expect(
          gateway.oneOffConstraints?.networkType,
          equals(wm.NetworkType.unmetered),
        );
        expect(
          gateway.log.last,
          equals('oneOff:${BackgroundSyncScheduler.oneOffUniqueName}'),
        );
      } finally {
        await db.close();
      }
    },
  );

  test(
    'runBackgroundSyncTask skips while benchmark active and uploads on resume',
    () async {
      final db = EdgeAssistantDatabase.forTesting();
      final metrics = DriftMetricsAdapter(db);
      final outbox = DriftOutboxAdapter(db);
      final runStore = DriftBenchmarkRunStore(db);
      final remote = FakeRemoteMeasurementStorePort();

      try {
        final t0 = DateTime.utc(2026, 12, 12, 14);
        final runId = UuidV7.generate(now: () => t0, random: Random(1));
        final mId = UuidV7.generate(
          now: () => t0.add(const Duration(seconds: 2)),
          random: Random(2),
        );

        await metrics.record(
          Measurement(
            id: mId,
            useCase: UseCaseType.benchmark,
            provenance: Provenance.local,
            model: 'Qwen3.5-0.8B',
            quantization: 'Q4_K_M',
            threads: 4,
            firstTokenMs: 120,
            totalMs: 900,
            generatedTokens: 16,
            tokensPerSecond: 17.7,
            network: NetworkType.wifi,
            thermal: ThermalState.normal,
            routingRule: RoutingRule.testMode,
            benchmarkRunId: runId,
          ),
        );

        // Benchmark running => sync worker must leave outbox untouched.
        await runStore.setBenchmarkRunning(running: true);
        expect(
          await runBackgroundSyncTask(
            databaseOverride: db,
            remoteStoreOverride: remote,
          ),
          isTrue,
        );
        expect(remote.storedById, isEmpty);
        expect((await outbox.pendingCount()).valueOrNull, equals(1));

        // Benchmark finished => worker uploads & records lastSyncAt.
        await runStore.setBenchmarkRunning(running: false);
        final syncedAt = t0.add(const Duration(minutes: 1));
        expect(
          await runBackgroundSyncTask(
            databaseOverride: db,
            remoteStoreOverride: remote,
            now: () => syncedAt,
          ),
          isTrue,
        );
        expect(remote.storedById, hasLength(1));
        expect((await outbox.pendingCount()).valueOrNull, equals(0));
        expect(await runStore.readLastSyncAt(), equals(syncedAt));
      } finally {
        await db.close();
      }
    },
  );

  test('publishTerminalBenchmarkRuns publishes finished runs once', () async {
    final db = EdgeAssistantDatabase.forTesting();
    final runStore = DriftBenchmarkRunStore(db);
    final gateway = _RecordingTableGateway();
    final adapter = SupabaseMeasurementStoreAdapter(gateway: gateway);

    try {
      final t0 = DateTime.utc(2026, 12, 15, 9);
      await runStore.saveRun(
        BenchmarkRun(
          id: UuidV7.generate(now: () => t0, random: Random(3)),
          startedAt: t0,
          completedAt: t0.add(const Duration(minutes: 2)),
          status: BenchmarkRunStatus.completed,
          totalQuestions: 3,
          completedQuestions: 3,
        ),
      );

      // Never publish while a series is still running.
      await runStore.setBenchmarkRunning(running: true);
      final whileRunning = await publishTerminalBenchmarkRuns(
        runStore: runStore,
        adapter: adapter,
      );
      expect(whileRunning.published, equals(0));
      expect(gateway.tables, isEmpty);

      await runStore.setBenchmarkRunning(running: false);
      final first = await publishTerminalBenchmarkRuns(
        runStore: runStore,
        adapter: adapter,
      );
      expect(first.published, equals(1));
      expect(first.hadFailure, isFalse);
      expect(gateway.tables, equals(['benchmark_runs']));

      final second = await publishTerminalBenchmarkRuns(
        runStore: runStore,
        adapter: adapter,
      );
      expect(second.published, equals(0));
    } finally {
      await db.close();
    }
  });

  test('publishTerminalBenchmarkRuns reports a failed upload', () async {
    final db = EdgeAssistantDatabase.forTesting();
    final runStore = DriftBenchmarkRunStore(db);

    try {
      final t0 = DateTime.utc(2026, 12, 15, 10);
      await runStore.saveRun(
        BenchmarkRun(
          id: UuidV7.generate(now: () => t0, random: Random(4)),
          startedAt: t0,
          status: BenchmarkRunStatus.cancelled,
          totalQuestions: 3,
        ),
      );

      final result = await publishTerminalBenchmarkRuns(
        runStore: runStore,
        adapter: SupabaseMeasurementStoreAdapter(
          gateway: _RecordingTableGateway(fail: true),
        ),
      );

      expect(result.published, equals(0));
      expect(result.hadFailure, isTrue);
      expect((await runStore.unsyncedTerminalRuns()).valueOrNull, hasLength(1));
    } finally {
      await db.close();
    }
  });
}
