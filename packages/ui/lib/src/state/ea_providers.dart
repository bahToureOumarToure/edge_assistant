/// Riverpod providers wiring domain ports and application use cases into UI.
///
/// Never imports `domain/fakes.dart`, `adapters`, or native engines: concrete
/// implementations are injected via `ProviderScope.overrides` in `app`.
library;

import 'dart:async';

import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ui/src/components/ea_bottom_nav.dart';

/// Callback invoked when the user updates [Config] from settings.
typedef ConfigUpdater = Future<void> Function(Config nextConfig);

/// Optional demo hook updating [DeviceState] in fake-adapter builds.
typedef DemoDeviceStateUpdater = Future<void> Function(DeviceState nextState);

/// Optional callback saving exported CSV content to local device storage.
///
/// Returns the saved file path or display filename inside [Success].
typedef CsvFileExporter = Future<Result<String>> Function(String csvContent);

/// Source from which the user selects an image on the Vision screen.
enum VisionImageSource {
  /// Captures a new photo via the device camera.
  camera,

  /// Picks an existing image from the device gallery.
  gallery,
}

/// Optional platform callback acquiring real image bytes for Vision.
///
/// Returns `Success(null)` when the user cancels capture/selection.
typedef VisionImagePicker = Future<Result<ImageBytes?>> Function(
  VisionImageSource source,
);

/// Lifecycle callbacks invoked around a [BenchmarkRun] series (US-A7 / T3).
class BenchmarkLifecycleHook {
  /// Creates a [BenchmarkLifecycleHook].
  const new({
    required this.onStarted,
    required this.onFinished,
  });

  /// Invoked immediately before a benchmark series begins.
  final Future<void> Function() onStarted;

  /// Invoked after the benchmark series finishes, cancels, or errors.
  final Future<void> Function(BenchmarkRun? run) onFinished;
}

/// Provider for the on-device LLM port.
final Provider<LlmPort> localLlmPortProvider = Provider<LlmPort>(
  (ref) => throw UnimplementedError('localLlmPortProvider must be overridden'),
);

/// Optional provider for the cloud proxy LLM port.
final Provider<LlmPort?> cloudLlmPortProvider = Provider<LlmPort?>(
  (ref) => null,
);

/// Provider for the speech-to-text port.
final Provider<SpeechToTextPort> speechToTextPortProvider =
    Provider<SpeechToTextPort>(
  (ref) => throw UnimplementedError(
    'speechToTextPortProvider must be overridden',
  ),
);

/// Optional provider for hands-free continuous wake-word detection.
final Provider<WakeWordPort?> wakeWordPortProvider = Provider<WakeWordPort?>(
  (ref) => null,
);

/// Provider for the deterministic intent classifier port.
final Provider<IntentClassifierPort> intentClassifierPortProvider =
    Provider<IntentClassifierPort>(
  (ref) => throw UnimplementedError(
    'intentClassifierPortProvider must be overridden',
  ),
);

/// Provider for allowlisted Android phone actions.
final Provider<PhoneActionPort> phoneActionPortProvider =
    Provider<PhoneActionPort>(
  (ref) => throw UnimplementedError(
    'phoneActionPortProvider must be overridden',
  ),
);

/// Provider for sentence-by-sentence text-to-speech playback.
final Provider<TextToSpeechPort> textToSpeechPortProvider =
    Provider<TextToSpeechPort>(
  (ref) => throw UnimplementedError(
    'textToSpeechPortProvider must be overridden',
  ),
);

/// Provider for the local image classification port (`VisionPort`).
final Provider<VisionPort> visionPortProvider = Provider<VisionPort>(
  (ref) => throw UnimplementedError('visionPortProvider must be overridden'),
);

/// Optional provider for the cloud image classification port.
final Provider<VisionPort?> cloudVisionPortProvider = Provider<VisionPort?>(
  (ref) => null,
);

/// Provider for local measurement recording and CSV fallback export.
final Provider<MetricsPort> metricsPortProvider = Provider<MetricsPort>(
  (ref) => throw UnimplementedError('metricsPortProvider must be overridden'),
);

/// Provider for transactional outbox persistence.
final Provider<OutboxPort> outboxPortProvider = Provider<OutboxPort>(
  (ref) => throw UnimplementedError('outboxPortProvider must be overridden'),
);

/// Provider for idempotent remote measurement storage.
final Provider<RemoteMeasurementStorePort> remoteStorePortProvider =
    Provider<RemoteMeasurementStorePort>(
  (ref) => throw UnimplementedError(
    'remoteStorePortProvider must be overridden',
  ),
);

/// Provider for live device network and thermal state.
final Provider<DeviceStatePort> deviceStatePortProvider =
    Provider<DeviceStatePort>(
  (ref) => throw UnimplementedError(
    'deviceStatePortProvider must be overridden',
  ),
);

/// Provider for dynamic runtime configuration.
final Provider<ConfigPort> configPortProvider = Provider<ConfigPort>(
  (ref) => throw UnimplementedError('configPortProvider must be overridden'),
);

/// Optional persistence callback when settings mutate [Config].
final Provider<ConfigUpdater?> configUpdaterProvider =
    Provider<ConfigUpdater?>((ref) => null);

/// Optional callback allowing demo/test simulation of [DeviceState].
final Provider<DemoDeviceStateUpdater?> demoDeviceStateUpdaterProvider =
    Provider<DemoDeviceStateUpdater?>((ref) => null);

/// Optional callback saving exported CSV files onto device storage.
final Provider<CsvFileExporter?> csvFileExporterProvider =
    Provider<CsvFileExporter?>((ref) => null);

/// Optional native image picker callback for camera & gallery capture.
final Provider<VisionImagePicker?> visionImagePickerProvider =
    Provider<VisionImagePicker?>((ref) => null);

/// Whether the Vision screen is currently backed by a demo placeholder port
/// (`FakeVisionPort` waiting for the user-owned `packages/engine_tflite`).
final Provider<bool> isDemoVisionPortProvider = Provider<bool>(
  (ref) => false,
);

/// Whether measurements for interactive LLM answers are recorded directly by
/// the `Metered` port decorator (section 3.5) rather than the UI controller.
final Provider<bool> metricsRecordedByPortDecoratorProvider = Provider<bool>(
  (ref) => false,
);

/// Optional lifecycle hook suspending/resuming background sync during runs.
final Provider<BenchmarkLifecycleHook?> benchmarkLifecycleHookProvider =
    Provider<BenchmarkLifecycleHook?>((ref) => null);

/// Optional reader returning the persisted last sync timestamp from SQLite.
final Provider<Future<DateTime?> Function()?> initialLastSyncAtProvider =
    Provider<Future<DateTime?> Function()?>((ref) => null);

/// Optional writer persisting the latest successful sync timestamp to SQLite.
final Provider<Future<void> Function(DateTime)?> lastSyncRecorderProvider =
    Provider<Future<void> Function(DateTime)?>((ref) => null);

/// Optional publisher sending finished benchmark runs to the remote store.
///
/// Returns how many runs were published. The back-office shows benchmark
/// measurements only once their run is published, so a manual sync calls
/// it right after the measurements.
final Provider<Future<int> Function()?> benchmarkRunPublisherProvider =
    Provider<Future<int> Function()?>((ref) => null);

/// Pure privacy policy rule provider.
final Provider<PrivacyPolicy> privacyPolicyProvider = Provider<PrivacyPolicy>(
  (ref) => const PrivacyPolicy(),
);

/// Request router provider wired to [PrivacyPolicy], [ConfigPort], and state.
final Provider<RequestRouter> requestRouterProvider = Provider<RequestRouter>(
  (ref) => RequestRouter(
    privacyPolicy: ref.watch(privacyPolicyProvider),
    configPort: ref.watch(configPortProvider),
    deviceStatePort: ref.watch(deviceStatePortProvider),
  ),
);

/// [AskQuestion] use case provider.
final Provider<AskQuestion> askQuestionProvider = Provider<AskQuestion>(
  (ref) => AskQuestion(
    localLlm: ref.watch(localLlmPortProvider),
    cloudLlm: ref.watch(cloudLlmPortProvider),
    router: ref.watch(requestRouterProvider),
    configPort: ref.watch(configPortProvider),
  ),
);

/// [ExecuteCommand] use case provider (holds no reference to any LLM).
final Provider<ExecuteCommand> executeCommandProvider =
    Provider<ExecuteCommand>(
  (ref) => ExecuteCommand(
    classifier: ref.watch(intentClassifierPortProvider),
    phoneAction: ref.watch(phoneActionPortProvider),
  ),
);

/// [ClassifyImage] use case provider.
final Provider<ClassifyImage> classifyImageProvider = Provider<ClassifyImage>(
  (ref) => ClassifyImage(
    localVision: ref.watch(visionPortProvider),
    cloudVision: ref.watch(cloudVisionPortProvider),
    deviceStatePort: ref.watch(deviceStatePortProvider),
    configPort: ref.watch(configPortProvider),
    metricsPort: ref.watch(metricsPortProvider),
  ),
);

/// [RunBenchmark] use case provider.
final Provider<RunBenchmark> runBenchmarkProvider = Provider<RunBenchmark>(
  (ref) => RunBenchmark(
    localLlm: ref.watch(localLlmPortProvider),
    cloudLlm: ref.watch(cloudLlmPortProvider),
    privacyPolicy: ref.watch(privacyPolicyProvider),
    configPort: ref.watch(configPortProvider),
    deviceStatePort: ref.watch(deviceStatePortProvider),
    metricsPort: ref.watch(metricsPortProvider),
  ),
);

/// [SyncMeasurements] use case provider.
final Provider<SyncMeasurements> syncMeasurementsProvider =
    Provider<SyncMeasurements>(
  (ref) => SyncMeasurements(
    outboxPort: ref.watch(outboxPortProvider),
    remoteStore: ref.watch(remoteStorePortProvider),
    deviceStatePort: ref.watch(deviceStatePortProvider),
    configPort: ref.watch(configPortProvider),
  ),
);

/// [VoicePipeline] provider combining STT, intents, LLM, and TTS.
final Provider<VoicePipeline> voicePipelineProvider = Provider<VoicePipeline>(
  (ref) => VoicePipeline(
    speechToText: ref.watch(speechToTextPortProvider),
    intentClassifier: ref.watch(intentClassifierPortProvider),
    executeCommand: ref.watch(executeCommandProvider),
    askQuestion: ref.watch(askQuestionProvider),
    textToSpeech: ref.watch(textToSpeechPortProvider),
  ),
);

/// Active navigation tab notifier (`Assistant` or `Vision`).
class ActiveTabNotifier extends Notifier<EaNavTab> {
  @override
  EaNavTab build() => EaNavTab.assistant;

  /// Switches the active tab to [tab].
  void select(EaNavTab tab) {
    if (state != tab) {
      state = tab;
    }
  }
}

/// Provider exposing the active [EaNavTab].
final NotifierProvider<ActiveTabNotifier, EaNavTab> activeTabProvider =
    NotifierProvider<ActiveTabNotifier, EaNavTab>(ActiveTabNotifier.new);

/// Live device state notifier backed by [DeviceStatePort].
class DeviceStateNotifier extends Notifier<DeviceState> {
  StreamSubscription<DeviceState>? _subscription;

  @override
  DeviceState build() {
    final port = ref.watch(deviceStatePortProvider);
    unawaited(_subscription?.cancel());
    _subscription = port.states().listen((next) {
      if (ref.mounted) {
        state = next;
      }
    });
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
    });
    unawaited(_loadInitial(port));
    return const DeviceState(
      network: NetworkType.wifi,
      thermal: ThermalState.normal,
      freeRamMb: 4096,
    );
  }

  Future<void> _loadInitial(DeviceStatePort port) async {
    final res = await port.current();
    if (!ref.mounted) return;
    if (res case Success<DeviceState>(:final value)) {
      state = value;
    }
  }

  /// Refreshes [DeviceState] from [DeviceStatePort.current].
  Future<void> refresh() => _loadInitial(ref.read(deviceStatePortProvider));

  /// Updates [state] directly and notifies any registered demo updater.
  Future<void> applyDemoState(DeviceState next) async {
    state = next;
    final updater = ref.read(demoDeviceStateUpdaterProvider);
    if (updater != null) {
      await updater(next);
    }
  }
}

/// Provider exposing current [DeviceState].
final NotifierProvider<DeviceStateNotifier, DeviceState>
    deviceStateControllerProvider =
    NotifierProvider<DeviceStateNotifier, DeviceState>(DeviceStateNotifier.new);

/// Active configuration notifier backed by [ConfigPort].
class ConfigNotifier extends Notifier<Config> {
  @override
  Config build() {
    final port = ref.watch(configPortProvider);
    unawaited(_loadInitial(port));
    return const Config();
  }

  Future<void> _loadInitial(ConfigPort port) async {
    final res = await port.current();
    if (!ref.mounted) return;
    if (res case Success<Config>(:final value)) {
      state = value;
    }
  }

  /// Applies [next] in state and forwards it to [configUpdaterProvider].
  Future<void> updateConfig(Config next) async {
    state = next;
    final updater = ref.read(configUpdaterProvider);
    if (updater != null) {
      await updater(next);
    }
  }
}

/// Provider exposing active [Config].
final NotifierProvider<ConfigNotifier, Config> configControllerProvider =
    NotifierProvider<ConfigNotifier, Config>(ConfigNotifier.new);

/// Notifier tracking pending outbox measurement count.
class PendingOutboxNotifier extends Notifier<int> {
  @override
  int build() {
    unawaited(refresh());
    return 0;
  }

  /// Reloads pending outbox count from [OutboxPort].
  Future<void> refresh() async {
    final res = await ref.read(outboxPortProvider).pendingCount();
    if (!ref.mounted) return;
    if (res case Success<int>(:final value)) {
      state = value;
    }
  }
}

/// Provider exposing the number of measurements awaiting synchronization.
final NotifierProvider<PendingOutboxNotifier, int> pendingOutboxCountProvider =
    NotifierProvider<PendingOutboxNotifier, int>(PendingOutboxNotifier.new);

/// Notifier tracking the latest successful measurement sync timestamp.
class LastSyncNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    final loader = ref.watch(initialLastSyncAtProvider);
    if (loader != null) {
      unawaited(_loadPersisted(loader));
    }
    return null;
  }

  Future<void> _loadPersisted(Future<DateTime?> Function() loader) async {
    final persisted = await loader();
    if (!ref.mounted || persisted == null || state != null) return;
    state = persisted.toUtc();
  }

  /// Records [timestamp] (UTC) as the latest successful sync instant.
  void recordSync(DateTime timestamp) {
    state = timestamp.toUtc();
  }
}

/// Provider exposing the last successful synchronization timestamp.
final NotifierProvider<LastSyncNotifier, DateTime?> lastSyncAtProvider =
    NotifierProvider<LastSyncNotifier, DateTime?>(LastSyncNotifier.new);
