/// Riverpod controller handling settings updates, sync, and CSV export.
library;

import 'dart:async';

import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ui/src/state/assistant_controller.dart';
import 'package:ui/src/state/ea_feedback.dart';
import 'package:ui/src/state/ea_providers.dart';

/// Immutable UI feedback state for [SettingsController].
class SettingsState {
  /// Creates a [SettingsState].
  const new({
    this.isSyncing = false,
    this.feedback,
    this.exportedCsv,
    this.exportedFilePath,
  });

  /// Whether an outbox synchronization is currently running.
  final bool isSyncing;

  /// Latest status notice shown inside the settings sheet.
  final EaFeedback? feedback;

  /// Latest CSV export string generated as fallback.
  final String? exportedCsv;

  /// Optional file path where the latest CSV export was written on disk.
  final String? exportedFilePath;

  /// Returns a copy with overridden fields.
  SettingsState copyWith({
    bool? isSyncing,
    EaFeedback? feedback,
    String? exportedCsv,
    String? exportedFilePath,
    bool clearFeedback = false,
  }) =>
      SettingsState(
        isSyncing: isSyncing ?? this.isSyncing,
        feedback: clearFeedback ? null : (feedback ?? this.feedback),
        exportedCsv: exportedCsv ?? this.exportedCsv,
        exportedFilePath: exportedFilePath ?? this.exportedFilePath,
      );
}

/// Manages configuration mutations, outbox synchronization, and CSV export.
class SettingsController extends Notifier<SettingsState> {
  @override
  SettingsState build() => const SettingsState();

  /// Switches between normal interactive mode and test benchmark mode.
  Future<void> setTestMode({required bool enabled}) async {
    final current = ref.read(configControllerProvider);
    await ref.read(configControllerProvider.notifier).updateConfig(
          current.copyWith(mode: enabled ? AppMode.test : AppMode.normal),
        );
  }

  /// Updates the dynamic CPU thread count (`llmThreads`).
  Future<void> setThreads(int threads) async {
    final current = ref.read(configControllerProvider);
    await ref.read(configControllerProvider.notifier).updateConfig(
          current.copyWith(llmThreads: threads),
        );
  }

  /// Updates the user preference to disable motion animations.
  Future<void> setReduceMotion({required bool enabled}) async {
    final current = ref.read(configControllerProvider);
    await ref.read(configControllerProvider.notifier).updateConfig(
          current.copyWith(reduceMotion: enabled),
        );
  }

  /// Enables or disables hands-free continuous wake-word detection.
  Future<void> setWakeWordEnabled({required bool enabled}) async {
    final current = ref.read(configControllerProvider);
    await ref.read(configControllerProvider.notifier).updateConfig(
          current.copyWith(wakeWordEnabled: enabled),
        );
  }

  /// Simulates network connectivity when running with fake adapters.
  Future<void> setDemoNetwork(NetworkType network) async {
    final current = ref.read(deviceStateControllerProvider);
    await ref
        .read(deviceStateControllerProvider.notifier)
        .applyDemoState(current.copyWith(network: network));
  }

  /// Simulates device thermal status when running with fake adapters.
  Future<void> setDemoThermal(ThermalState thermal) async {
    final current = ref.read(deviceStateControllerProvider);
    await ref
        .read(deviceStateControllerProvider.notifier)
        .applyDemoState(current.copyWith(thermal: thermal));
  }

  /// Triggers an outbox sync batch honoring benchmark pause and Wi-Fi rules.
  Future<void> syncNow() async {
    if (state.isSyncing) return;
    state = state.copyWith(isSyncing: true, clearFeedback: true);

    final isRunningBenchmark =
        ref.read(assistantControllerProvider).isBenchmarkRunning;
    final res = await ref.read(syncMeasurementsProvider).execute(
          isBenchmarkRunning: isRunningBenchmark,
          ignoreBackoff: true,
        );
    if (!ref.mounted) return;

    switch (res) {
      case Success<SyncResult>(:final value):
        await ref.read(pendingOutboxCountProvider.notifier).refresh();
        if (!ref.mounted) return;
        final publishRuns = ref.read(benchmarkRunPublisherProvider);
        if (publishRuns != null &&
            value.skippedReason == null &&
            !isRunningBenchmark) {
          // A failure here is retried by the background sync later.
          await publishRuns();
          if (!ref.mounted) return;
        }
        if (value.syncedCount > 0) {
          final now = DateTime.now().toUtc();
          ref.read(lastSyncAtProvider.notifier).recordSync(now);
          final recorder = ref.read(lastSyncRecorderProvider);
          if (recorder != null) {
            await recorder(now);
          }
          if (!ref.mounted) return;
        }
        final EaFeedback feedback;
        if (value.skippedReason != null) {
          feedback = const SyncSkippedFeedback();
        } else if (value.failedCount > 0) {
          feedback = SyncFailedFeedback(value.failedCount);
        } else {
          feedback = SyncDoneFeedback(value.syncedCount);
        }
        state = state.copyWith(isSyncing: false, feedback: feedback);
      case Err<SyncResult>(:final failure):
        state = state.copyWith(
          isSyncing: false,
          feedback: FailureFeedback(failure),
        );
    }
  }

  /// Exports recorded measurements as CSV, copying to clipboard and saving
  /// to local storage when [csvFileExporterProvider] is configured.
  Future<void> exportCsv() async {
    final res = await ref.read(metricsPortProvider).exportCsv();
    if (!ref.mounted) return;

    switch (res) {
      case Success<String>(:final value):
        final lines =
            value.split('\n').where((l) => l.trim().isNotEmpty).length;
        unawaited(_copyToClipboardQuietly(value));

        String? savedPath;
        final exporter = ref.read(csvFileExporterProvider);
        if (exporter != null) {
          final fileRes = await exporter(value);
          if (!ref.mounted) return;
          if (fileRes case Success<String>(value: final path)) {
            savedPath = path;
          }
        }

        state = state.copyWith(
          exportedCsv: value,
          exportedFilePath: savedPath,
          feedback: CsvExportedFeedback(lines: lines, savedPath: savedPath),
        );
      case Err<String>(:final failure):
        state = state.copyWith(feedback: FailureFeedback(failure));
    }
  }

  Future<void> _copyToClipboardQuietly(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on Object {
      // Headless test environments may omit clipboard platform channels.
    }
  }
}

/// Provider exposing [SettingsController] state.
final NotifierProvider<SettingsController, SettingsState>
    settingsControllerProvider =
    NotifierProvider<SettingsController, SettingsState>(SettingsController.new);
