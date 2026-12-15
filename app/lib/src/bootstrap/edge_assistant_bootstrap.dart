/// Composition root helpers wiring fake or real engines into
/// [EdgeAssistantApp].
library;

import 'dart:async';
import 'dart:io';

import 'package:adapters/adapters.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:edge_assistant/src/decorators/cached_llm_port.dart';
import 'package:edge_assistant/src/decorators/circuit_aware_device_state_port.dart';
import 'package:edge_assistant/src/decorators/circuit_breaker_llm_port.dart';
import 'package:edge_assistant/src/decorators/fallback_llm_port.dart';
import 'package:edge_assistant/src/decorators/metered_llm_port.dart';
import 'package:edge_assistant/src/decorators/metered_vision_port.dart';
import 'package:edge_assistant/src/export/local_csv_file_exporter.dart';
import 'package:edge_assistant/src/intents/native_android_intent_launcher.dart';
import 'package:edge_assistant/src/scheduling/fifo_model_queue.dart';
import 'package:edge_assistant/src/sync/background_sync_scheduler.dart';
import 'package:edge_assistant/src/vision/android_vision_image_picker.dart';
import 'package:edge_assistant/src/voice/android_speech_to_text_adapter.dart';
import 'package:edge_assistant/src/voice/fallback_speech_to_text_port.dart';
import 'package:engine_llamacpp/engine_llamacpp.dart';
import 'package:engine_tflite/engine_tflite.dart';
import 'package:engine_vosk/engine_vosk.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ui/ui.dart';

/// Launches the Edge Assistant root widget inside a configured [ProviderScope].
class EdgeAssistantApp extends StatelessWidget {
  /// Creates an [EdgeAssistantApp].
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Edge Assistant',
      debugShowCheckedModeBanner: false,
      theme: eaTheme(),
      locale: const Locale('fr'),
      supportedLocales: EaLocalizations.supportedLocales,
      localizationsDelegates: EaLocalizations.localizationsDelegates,
      home: const EdgeAssistantShell(),
    );
  }
}

/// Builds a [ProviderScope] wired exclusively to in-memory fake adapters.
///
/// Retained for pure widget tests and offline UI demos without native models.
ProviderScope buildFakeEdgeAssistantScope() {
  final localLlm = FakeLlmPort(
    loaded: false,
    tokenDelay: const Duration(milliseconds: 25),
  );
  final cloudLlm = FakeLlmPort(
    tokens: const [
      'Réponse ',
      'cloud ',
      'F16 ',
      'pour ',
      'comparaison.',
    ],
    tokenDelay: const Duration(milliseconds: 20),
    serverDurationMs: 42,
  );
  final localVision = FakeVisionPort(loaded: false);
  final cloudVision = FakeVisionPort(
    defaultLabel: const ImageLabel(
      label: 'ordinateur portable',
      confidence: 0.96,
      provenance: Provenance.cloud,
      latencyMs: 135,
      modelName: 'EfficientNet-Lite0-f32',
      serverDurationMs: 38,
    ),
  );
  final outbox = FakeOutboxPort();
  final metrics = FakeMetricsPort(outbox: outbox);
  final remoteStore = FakeRemoteMeasurementStorePort();
  final deviceState = FakeDeviceStatePort();
  final config = FakeConfigPort();

  unawaited(localLlm.preload());
  unawaited(localVision.preload());

  return ProviderScope(
    overrides: [
      localLlmPortProvider.overrideWithValue(localLlm),
      cloudLlmPortProvider.overrideWithValue(cloudLlm),
      speechToTextPortProvider.overrideWithValue(FakeSpeechToTextPort()),
      intentClassifierPortProvider.overrideWithValue(
        FakeIntentClassifierPort(),
      ),
      phoneActionPortProvider.overrideWithValue(FakePhoneActionPort()),
      textToSpeechPortProvider.overrideWithValue(FakeTextToSpeechPort()),
      // Point de branchement utilisateur pour engine_tflite (I3).
      visionPortProvider.overrideWithValue(localVision),
      cloudVisionPortProvider.overrideWithValue(cloudVision),
      metricsPortProvider.overrideWithValue(metrics),
      outboxPortProvider.overrideWithValue(outbox),
      remoteStorePortProvider.overrideWithValue(remoteStore),
      deviceStatePortProvider.overrideWithValue(deviceState),
      configPortProvider.overrideWithValue(config),
      configUpdaterProvider.overrideWithValue((next) async {
        config.config = next;
      }),
      demoDeviceStateUpdaterProvider.overrideWithValue((next) async {
        deviceState.emit(next);
      }),
    ],
    child: const EdgeAssistantApp(),
  );
}

/// Builds the production [ProviderScope] wired to local engines, Drift WAL,
/// `Metered -> Cached -> Fallback -> CircuitBreaker -> Cloud` decorators,
/// WorkManager sync, Supabase measurement ingestion, and `llm-proxy`.
Future<ProviderScope> buildLocalEnginesEdgeAssistantScope({
  LlmPort? localLlmOverride,
  LlmPort? cloudLlmOverride,
  CloudLlmConfig? cloudConfigOverride,
  CloudHttpTransport? cloudTransportOverride,
  CircuitBreakerLlmPort? circuitBreakerOverride,
  SpeechToTextPort? speechToTextOverride,
  WakeWordPort? wakeWordOverride,
  IntentClassifierPort? intentClassifierOverride,
  PhoneActionPort? phoneActionOverride,
  TextToSpeechPort? ttsOverride,
  VisionPort? visionPortOverride,
  VisionPort? cloudVisionOverride,
  DeviceStatePort? deviceStateOverride,
  ConfigPort? configOverride,
  ConfigUpdater? configUpdaterOverride,
  EdgeAssistantDatabase? databaseOverride,
  CachePort? cacheOverride,
  MetricsPort? metricsOverride,
  OutboxPort? outboxOverride,
  RemoteMeasurementStorePort? remoteStoreOverride,
  BackgroundSyncScheduler? syncSchedulerOverride,
  CsvFileExporter? csvFileExporterOverride,
  VisionImagePicker? visionImagePickerOverride,
  FifoModelQueue? modelQueue,
  bool enableBackgroundSync = false,
  bool enableNativeDeviceBridges = false,
  bool preloadInBackground = true,
}) async {
  final queue = modelQueue ?? FifoModelQueue();
  final baseDeviceState = deviceStateOverride ?? AndroidDeviceStateAdapter();

  final db = databaseOverride ?? EdgeAssistantDatabase.forTesting();
  final cache = cacheOverride ?? DriftCacheAdapter(db);
  final metrics = metricsOverride ?? DriftMetricsAdapter(db);
  final outbox = outboxOverride ?? DriftOutboxAdapter(db);
  final runStore = DriftBenchmarkRunStore(db);

  final stateRes = await baseDeviceState.current();
  final freeRamMb = stateRes.valueOrNull?.freeRamMb ?? 4096;
  final hardwareConfig = HardwareProfileSelector.select(
    freeRamMb: freeRamMb,
    processorCount: Platform.numberOfProcessors,
  ).copyWith(wakeWordEnabled: enableNativeDeviceBridges);
  final initialConfig = await runStore.readUserConfig(hardwareConfig);

  final localConfigAdapter = LocalConfigAdapter(initialConfig: initialConfig);
  final effectiveConfig = configOverride ?? localConfigAdapter;

  final supabaseCfg = SupabaseRuntimeConfig.fromEnvironment();
  final remoteStore =
      remoteStoreOverride ??
      (supabaseCfg.isConfigured
          ? SupabaseMeasurementStoreAdapter(
              gateway: FlutterSupabaseTableGateway.forConfig(supabaseCfg),
            )
          : const UnconfiguredRemoteMeasurementStore());

  final syncScheduler =
      syncSchedulerOverride ??
      (enableBackgroundSync
          ? BackgroundSyncScheduler(runStore: runStore)
          : null);
  if (enableBackgroundSync && syncScheduler != null) {
    try {
      await syncScheduler.initialize();
    } on Object {
      // Background sync registration must never block foreground launch.
    }
  }

  var benchmarkActive = false;

  final rawLlm =
      localLlmOverride ??
      LlamaCppLlmAdapter(
        preloadParamsResolver: () async {
          final currentRes = await effectiveConfig.current();
          final cfg = currentRes.valueOrNull ?? initialConfig;
          return GenerationParamsSnapshot(
            threads: cfg.llmThreads,
            contextSize: cfg.llmContextSize,
            numGpuLayers: cfg.llmNumGpuLayers,
          );
        },
      );
  final queuedLlm = QueuedLlmPort(delegate: rawLlm, queue: queue);

  final effectiveCloudConfig =
      cloudConfigOverride ??
      (supabaseCfg.isConfigured
          ? CloudLlmConfig.fromSupabase(
              supabaseUrl: supabaseCfg.url,
              anonKey: supabaseCfg.anonKey,
              functionSlug: supabaseCfg.llmProxyFunction,
            )
          : null);

  final rawCloud =
      cloudLlmOverride ??
      (effectiveCloudConfig != null && effectiveCloudConfig.isValid
          ? CloudLlmAdapter(
              config: effectiveCloudConfig,
              transport: cloudTransportOverride,
              probeOnPreload: true,
            )
          : null);

  final circuitBreaker =
      circuitBreakerOverride ??
      (rawCloud == null ? null : CircuitBreakerLlmPort(delegate: rawCloud));

  final effectiveDeviceState = circuitBreaker == null
      ? baseDeviceState
      : CircuitAwareDeviceStatePort(
          delegate: baseDeviceState,
          isCircuitOpen: () => circuitBreaker.isOpen,
          circuitOpenChanges: circuitBreaker.openChanges,
          isCloudConfigured: rawCloud is CloudLlmAdapter
              ? () => rawCloud.isConfigured
              : null,
          cloudConfiguredChanges: rawCloud is CloudLlmAdapter
              ? rawCloud.configuredChanges
              : null,
        );

  final cachedLlm = CachedLlmPort(
    delegate: queuedLlm,
    cachePort: cache,
    configPort: effectiveConfig,
  );
  final meteredLlm = MeteredLlmPort(
    delegate: cachedLlm,
    metricsPort: metrics,
    deviceStatePort: effectiveDeviceState,
    configPort: effectiveConfig,
    shouldSkipRecord: () => benchmarkActive,
  );

  final LlmPort? meteredCloud = circuitBreaker == null
      ? null
      : MeteredLlmPort(
          delegate: CachedLlmPort(
            delegate: FallbackLlmPort(
              primary: circuitBreaker,
              fallback: queuedLlm,
            ),
            cachePort: cache,
            configPort: effectiveConfig,
            provenance: Provenance.cloud,
          ),
          metricsPort: metrics,
          deviceStatePort: effectiveDeviceState,
          configPort: effectiveConfig,
          provenance: Provenance.cloud,
          shouldSkipRecord: () => benchmarkActive,
        );

  final sharedVoskClient =
      (speechToTextOverride == null ||
              (wakeWordOverride == null && enableNativeDeviceBridges))
          ? MethodChannelVoskClient()
          : null;
  final voskStt = speechToTextOverride == null
      ? VoskSpeechToTextAdapter(client: sharedVoskClient)
      : null;
  final stt =
      speechToTextOverride ??
      (enableNativeDeviceBridges
          ? FallbackSpeechToTextPort(
              primary: voskStt!,
              fallback: AndroidSpeechToTextAdapter(),
            )
          : voskStt!);
  final effectiveWakeWord =
      wakeWordOverride ??
      (enableNativeDeviceBridges
          ? VoskWakeWordAdapter(client: sharedVoskClient)
          : null);
  final intentClassifier =
      intentClassifierOverride ?? const RuleBasedIntentClassifierAdapter();
  final phoneAction =
      phoneActionOverride ??
      AndroidPhoneActionAdapter(
        launcher: enableNativeDeviceBridges
            ? const NativeAndroidIntentLauncher()
            : null,
      );
  final tts = ttsOverride ?? FlutterTtsAdapter();

  // Branchement réel `engine_tflite` lorsque les ponts natifs Android sont
  // activés, tout en conservant `FakeVisionPort` pour les tests unitaires.
  final useRealVision = visionPortOverride == null && enableNativeDeviceBridges;
  final rawVision = visionPortOverride ??
      (useRealVision
          ? TfliteVisionAdapter()
          : FakeVisionPort(loaded: false));
  final queuedVision = QueuedVisionPort(delegate: rawVision, queue: queue);
  // ClassifyImage already records ImageLabel provenance (cloud/fallback) and
  // routingRule; skip duplicate recording cleanly.
  final meteredVision = MeteredVisionPort(
    delegate: queuedVision,
    metricsPort: metrics,
    deviceStatePort: effectiveDeviceState,
    configPort: effectiveConfig,
    shouldSkipRecord: () => true,
  );

  if (preloadInBackground) {
    unawaited(meteredLlm.preload());
    if (meteredCloud != null) {
      unawaited(meteredCloud.preload());
    }
    unawaited(meteredVision.preload());
    if (voskStt != null) {
      unawaited(voskStt.preload());
    }
  }

  return ProviderScope(
    overrides: [
      localLlmPortProvider.overrideWithValue(meteredLlm),
      cloudLlmPortProvider.overrideWithValue(meteredCloud),
      speechToTextPortProvider.overrideWithValue(stt),
      wakeWordPortProvider.overrideWithValue(effectiveWakeWord),
      intentClassifierPortProvider.overrideWithValue(intentClassifier),
      phoneActionPortProvider.overrideWithValue(phoneAction),
      textToSpeechPortProvider.overrideWithValue(tts),
      visionPortProvider.overrideWithValue(meteredVision),
      isDemoVisionPortProvider.overrideWithValue(
        visionPortOverride == null && !enableNativeDeviceBridges,
      ),
      cloudVisionPortProvider.overrideWithValue(cloudVisionOverride),
      metricsPortProvider.overrideWithValue(metrics),
      outboxPortProvider.overrideWithValue(outbox),
      remoteStorePortProvider.overrideWithValue(remoteStore),
      deviceStatePortProvider.overrideWithValue(effectiveDeviceState),
      configPortProvider.overrideWithValue(effectiveConfig),
      metricsRecordedByPortDecoratorProvider.overrideWithValue(true),
      initialLastSyncAtProvider.overrideWithValue(runStore.readLastSyncAt),
      lastSyncRecorderProvider.overrideWithValue(runStore.writeLastSyncAt),
      benchmarkRunPublisherProvider.overrideWithValue(
        remoteStore is SupabaseMeasurementStoreAdapter
            ? () async {
                final publication = await publishTerminalBenchmarkRuns(
                  runStore: runStore,
                  adapter: remoteStore,
                );
                return publication.published;
              }
            : null,
      ),
      benchmarkLifecycleHookProvider.overrideWithValue(
        BenchmarkLifecycleHook(
          onStarted: () async {
            benchmarkActive = true;
            if (syncScheduler != null) {
              await syncScheduler.pauseForBenchmark();
            } else {
              await runStore.setBenchmarkRunning(running: true);
            }
          },
          onFinished: (run) async {
            benchmarkActive = false;
            if (run != null) {
              await runStore.saveRun(run);
            }
            if (syncScheduler != null) {
              await syncScheduler.resumeAfterBenchmark();
            } else {
              await runStore.setBenchmarkRunning(running: false);
            }
          },
        ),
      ),
      csvFileExporterProvider.overrideWithValue(
        csvFileExporterOverride ??
            (enableNativeDeviceBridges
                ? const LocalCsvFileExporter().save
                : null),
      ),
      visionImagePickerProvider.overrideWithValue(
        visionImagePickerOverride ??
            (enableNativeDeviceBridges
                ? const AndroidVisionImagePicker().pick
                : null),
      ),
      configUpdaterProvider.overrideWithValue(
        configUpdaterOverride ??
            (configOverride == null
                ? (next) async {
                    final res = await localConfigAdapter.update(next);
                    if (res.isSuccess) {
                      await runStore.writeUserConfig(next);
                    }
                  }
                : null),
      ),
    ],
    child: const EdgeAssistantApp(),
  );
}
