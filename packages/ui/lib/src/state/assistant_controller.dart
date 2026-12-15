/// Riverpod controller driving the Assistant screen & voice/text flows.
library;

import 'dart:async';

import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ui/src/components/ea_bottom_nav.dart';
import 'package:ui/src/components/ea_voice_orb.dart';
import 'package:ui/src/state/ea_feedback.dart';
import 'package:ui/src/state/ea_providers.dart';

/// Category of an entry displayed in the assistant conversation feed.
enum AssistantEntryKind {
  /// User prompt or spoken transcript.
  userUtterance,

  /// Streaming or completed LLM answer with provenance and metrics.
  assistantAnswer,

  /// Direct allowlisted phone command execution confirmation.
  commandResult,

  /// Non-blocking error notice.
  errorNotice,
}

/// Immutable conversation item rendered inside `AssistantScreen`.
class ConversationEntry {
  /// Creates a [ConversationEntry].
  const new({
    required this.id,
    required this.kind,
    required this.text,
    this.provenance,
    this.answer,
    this.routeDecision,
    this.actionResult,
    this.failure,
    this.isStreaming = false,
  });

  /// Stable unique identifier used as widget key for targeted rebuilds.
  final String id;

  /// Entry category.
  final AssistantEntryKind kind;

  /// Primary text shown in the bubble/card.
  final String text;

  /// Execution provenance when applicable.
  final Provenance? provenance;

  /// Completed answer with full latency & token telemetry.
  final Answer? answer;

  /// Traceable routing decision for « Pourquoi local ? ».
  final RouteDecision? routeDecision;

  /// Direct phone command execution result.
  final ActionResult? actionResult;

  /// Typed failure if the interaction failed.
  final Failure? failure;

  /// Whether tokens are still arriving for this bubble.
  final bool isStreaming;

  /// Returns a copy with overridden fields.
  ConversationEntry copyWith({
    String? text,
    Provenance? provenance,
    Answer? answer,
    RouteDecision? routeDecision,
    ActionResult? actionResult,
    Failure? failure,
    bool? isStreaming,
  }) =>
      ConversationEntry(
        id: id,
        kind: kind,
        text: text ?? this.text,
        provenance: provenance ?? this.provenance,
        answer: answer ?? this.answer,
        routeDecision: routeDecision ?? this.routeDecision,
        actionResult: actionResult ?? this.actionResult,
        failure: failure ?? this.failure,
        isStreaming: isStreaming ?? this.isStreaming,
      );
}

/// Immutable state for [AssistantController].
class AssistantState {
  /// Creates an [AssistantState].
  const new({
    this.entries = const [],
    this.phase = EaOrbPhase.idle,
    this.liveTranscript = '',
    this.isModelLoaded = false,
    this.isPreloadingModel = false,
    this.isBenchmarkRunning = false,
    this.isWakeWordActive = false,
    this.activeProvenance = Provenance.local,
    this.statusBanner,
    this.modelLoadError,
  });

  /// Chronological conversation entries.
  final List<ConversationEntry> entries;

  /// Current `EaVoiceOrb` phase.
  final EaOrbPhase phase;

  /// Live partial transcript while listening.
  final String liveTranscript;

  /// Whether the local LLM model finished preloading.
  final bool isModelLoaded;

  /// Whether background model preloading is currently running.
  final bool isPreloadingModel;

  /// Whether a benchmark series is currently executing.
  final bool isBenchmarkRunning;

  /// Whether hands-free `"Hey ENIAD"` wake-word monitoring is active.
  final bool isWakeWordActive;

  /// Latest active provenance coloring the orb.
  final Provenance activeProvenance;

  /// Optional transient status notice (e.g. benchmark finished).
  final EaFeedback? statusBanner;

  /// Error message when local LLM preloading failed (e.g. missing GGUF file).
  final String? modelLoadError;

  /// Returns a copy with overridden fields.
  AssistantState copyWith({
    List<ConversationEntry>? entries,
    EaOrbPhase? phase,
    String? liveTranscript,
    bool? isModelLoaded,
    bool? isPreloadingModel,
    bool? isBenchmarkRunning,
    bool? isWakeWordActive,
    Provenance? activeProvenance,
    EaFeedback? statusBanner,
    bool clearBanner = false,
    String? modelLoadError,
    bool clearModelLoadError = false,
  }) =>
      AssistantState(
        entries: entries ?? this.entries,
        phase: phase ?? this.phase,
        liveTranscript: liveTranscript ?? this.liveTranscript,
        isModelLoaded: isModelLoaded ?? this.isModelLoaded,
        isPreloadingModel: isPreloadingModel ?? this.isPreloadingModel,
        isBenchmarkRunning: isBenchmarkRunning ?? this.isBenchmarkRunning,
        isWakeWordActive: isWakeWordActive ?? this.isWakeWordActive,
        activeProvenance: activeProvenance ?? this.activeProvenance,
        statusBanner: clearBanner ? null : (statusBanner ?? this.statusBanner),
        modelLoadError: clearModelLoadError
            ? null
            : (modelLoadError ?? this.modelLoadError),
      );
}

/// Manages assistant interactions, streaming updates, cancellation & benchmark.
class AssistantController extends Notifier<AssistantState> {
  CancelToken? _activeToken;
  int _entryCounter = 0;
  StreamSubscription<Result<WakeEvent>>? _wakeWordSub;
  Timer? _wakeWordRestartTimer;
  bool _isForeground = true;
  bool _wakeWordStarting = false;
  bool _wakeWordDisabledByError = false;

  @override
  AssistantState build() {
    final localLlm = ref.watch(localLlmPortProvider);
    final wakeWord = ref.watch(wakeWordPortProvider);
    final initialMode = ref.read(configControllerProvider).mode;
    ref
      ..listen<AppMode>(
        configControllerProvider.select((c) => c.mode),
        (_, nextMode) {
          if (state.phase == EaOrbPhase.idle ||
              state.phase == EaOrbPhase.testMode) {
            state = state.copyWith(
              phase: nextMode == AppMode.test
                  ? EaOrbPhase.testMode
                  : EaOrbPhase.idle,
            );
          }
          _syncWakeWordState();
        },
      )
      ..listen<bool>(
        configControllerProvider.select((c) => c.wakeWordEnabled),
        (_, enabled) {
          _wakeWordDisabledByError = false;
          _syncWakeWordState();
        },
      )
      ..listen<EaNavTab>(
        activeTabProvider,
        (_, _) => _syncWakeWordState(),
      )
      ..onDispose(() {
        _activeToken?.cancel();
        _wakeWordRestartTimer?.cancel();
        _wakeWordRestartTimer = null;
        unawaited(_wakeWordSub?.cancel());
        _wakeWordSub = null;
        if (wakeWord != null) {
          unawaited(wakeWord.stop());
        }
      });

    final loaded = localLlm.isLoaded;
    if (!loaded) {
      unawaited(Future<void>.microtask(preloadModel));
    }
    if (wakeWord != null) {
      unawaited(Future<void>.microtask(_syncWakeWordState));
    }
    return AssistantState(
      isModelLoaded: loaded,
      phase:
          initialMode == AppMode.test ? EaOrbPhase.testMode : EaOrbPhase.idle,
    );
  }

  /// Notifies the controller when the Assistant UI enters/leaves foreground
  /// so hands-free microphone capture pauses automatically for other apps.
  void setForegroundActive({required bool isForeground}) {
    if (_isForeground == isForeground) return;
    _isForeground = isForeground;
    if (isForeground) {
      _wakeWordDisabledByError = false;
      _syncWakeWordState();
    } else {
      _cancelWakeWordRestartTimer();
      unawaited(_stopWakeWord());
    }
  }

  bool _shouldRunWakeWord() {
    final wakeWord = ref.read(wakeWordPortProvider);
    final config = ref.read(configControllerProvider);
    final activeTab = ref.read(activeTabProvider);
    return wakeWord != null &&
        config.wakeWordEnabled &&
        !_wakeWordDisabledByError &&
        _isForeground &&
        activeTab == EaNavTab.assistant &&
        (state.phase == EaOrbPhase.idle || state.phase == EaOrbPhase.error) &&
        !state.isBenchmarkRunning;
  }

  void _syncWakeWordState() {
    if (!ref.mounted) return;
    if (_shouldRunWakeWord()) {
      unawaited(_startWakeWord());
    } else {
      unawaited(_stopWakeWord());
    }
  }

  void _cancelWakeWordRestartTimer() {
    _wakeWordRestartTimer?.cancel();
    _wakeWordRestartTimer = null;
  }

  void _scheduleWakeWordResume() {
    _cancelWakeWordRestartTimer();
    if (!_shouldRunWakeWord()) return;
    _wakeWordRestartTimer = Timer(
      const Duration(milliseconds: 650),
      () {
        _wakeWordRestartTimer = null;
        if (ref.mounted) {
          _syncWakeWordState();
        }
      },
    );
  }

  Future<void> _startWakeWord() async {
    if (_wakeWordStarting || state.isWakeWordActive || !_shouldRunWakeWord()) {
      return;
    }
    final wakeWord = ref.read(wakeWordPortProvider);
    if (wakeWord == null) return;

    _wakeWordStarting = true;
    try {
      final prevSub = _wakeWordSub;
      _wakeWordSub = null;
      if (prevSub != null) {
        unawaited(prevSub.cancel());
      }
      _wakeWordSub = wakeWord.events().listen(_onWakeWordEvent);

      final res = await wakeWord.start();
      if (!ref.mounted) return;

      switch (res) {
        case Success<void>():
          if (_shouldRunWakeWord()) {
            state = state.copyWith(isWakeWordActive: true);
          } else {
            await wakeWord.stop();
            final staleSub = _wakeWordSub;
            _wakeWordSub = null;
            if (staleSub != null) {
              unawaited(staleSub.cancel());
            }
          }
        case Err<void>():
          _wakeWordDisabledByError = true;
          final errSub = _wakeWordSub;
          _wakeWordSub = null;
          if (errSub != null) {
            unawaited(errSub.cancel());
          }
          state = state.copyWith(isWakeWordActive: false);
      }
    } finally {
      _wakeWordStarting = false;
    }
  }

  Future<void> _stopWakeWord() async {
    final sub = _wakeWordSub;
    _wakeWordSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final wakeWord = ref.read(wakeWordPortProvider);
    if (state.isWakeWordActive) {
      if (ref.mounted) {
        state = state.copyWith(isWakeWordActive: false);
      }
      if (wakeWord != null) {
        await wakeWord.stop();
      }
    }
  }

  void _onWakeWordEvent(Result<WakeEvent> event) {
    if (!ref.mounted) return;
    switch (event) {
      case Success<WakeEvent>():
        if (!_shouldRunWakeWord()) return;
        unawaited(Future<void>.microtask(_triggerVoiceFromWakeWord));
      case Err<WakeEvent>():
        _wakeWordDisabledByError = true;
        unawaited(_stopWakeWord());
    }
  }

  Future<void> _triggerVoiceFromWakeWord() async {
    _cancelWakeWordRestartTimer();
    await _stopWakeWord();
    if (!ref.mounted) return;
    unawaited(
      HapticFeedback.mediumImpact().catchError((Object _) {}),
    );
    await toggleVoice();
  }

  String _nextId() => 'entry_${++_entryCounter}';

  EaOrbPhase _idlePhaseForConfig() {
    final mode = ref.read(configControllerProvider).mode;
    return mode == AppMode.test ? EaOrbPhase.testMode : EaOrbPhase.idle;
  }

  /// Preloads the local LLM model without blocking the UI thread (US-T2).
  Future<void> preloadModel() async {
    final localLlm = ref.read(localLlmPortProvider);
    if (localLlm.isLoaded) {
      state = state.copyWith(
        isModelLoaded: true,
        isPreloadingModel: false,
        clearModelLoadError: true,
      );
      return;
    }
    state = state.copyWith(
      isPreloadingModel: true,
      clearModelLoadError: true,
    );
    final result = await localLlm.preload();
    if (!ref.mounted) return;
    state = switch (result) {
      Success<void>() => state.copyWith(
          isModelLoaded: true,
          isPreloadingModel: false,
          clearModelLoadError: true,
        ),
      Err<void>(:final failure) => state.copyWith(
          isModelLoaded: false,
          isPreloadingModel: false,
          modelLoadError: failure.message,
        ),
    };
  }

  /// Clears conversation entries and cancels any active generation or speech.
  void clearConversation() {
    _activeToken?.cancel();
    _activeToken = null;
    _cancelWakeWordRestartTimer();
    unawaited(ref.read(textToSpeechPortProvider).stop());
    state = state.copyWith(
      entries: const [],
      liveTranscript: '',
      phase: _idlePhaseForConfig(),
      clearBanner: true,
    );
    _syncWakeWordState();
  }

  /// Submits typed text: executes an allowlisted command or asks the LLM.
  Future<void> submitText(String rawText) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return;
    if (state.phase == EaOrbPhase.generating ||
        state.phase == EaOrbPhase.listening) {
      return;
    }

    _cancelWakeWordRestartTimer();
    await _stopWakeWord();
    if (!ref.mounted) return;

    final userEntry = ConversationEntry(
      id: _nextId(),
      kind: AssistantEntryKind.userUtterance,
      text: trimmed,
    );
    state = state.copyWith(
      entries: [...state.entries, userEntry],
      clearBanner: true,
    );

    final classifier = ref.read(intentClassifierPortProvider);
    final intentResult = await classifier.classify(trimmed);
    if (!ref.mounted) return;

    if (intentResult case Err<Intent?>(:final failure)) {
      _appendError(failure);
      _scheduleWakeWordResume();
      return;
    }

    final intent = (intentResult as Success<Intent?>).value;
    if (intent != null &&
        intent.kind == IntentKind.command &&
        intent.command != null) {
      await _executeDirectCommand(trimmed, intent);
      _scheduleWakeWordResume();
      return;
    }

    final utterance = Utterance(
      id: UuidV7.generate(),
      text: trimmed,
      timestamp: DateTime.now().toUtc(),
      isVoice: false,
    );
    await _runAskQuestion(utterance);
    _scheduleWakeWordResume();
  }

  /// Starts push-to-talk voice pipeline, or cancels if already active.
  Future<void> toggleVoice() async {
    if (state.phase == EaOrbPhase.listening ||
        state.phase == EaOrbPhase.generating) {
      await cancelActive();
      return;
    }

    _wakeWordDisabledByError = false;
    _cancelWakeWordRestartTimer();
    await _stopWakeWord();
    if (!ref.mounted) return;

    final token = CancelToken();
    _activeToken = token;
    state = state.copyWith(
      phase: EaOrbPhase.listening,
      liveTranscript: '',
      clearBanner: true,
    );

    String? userEntryId;
    final streamingIds = <Provenance, String>{};
    var hasFinishedWithError = false;

    final pipeline = ref.read(voicePipelineProvider);
    await for (final event in pipeline.run(cancelToken: token)) {
      if (!ref.mounted) return;
      switch (event) {
        case VoiceTranscriptUpdated(:final transcript):
          state = state.copyWith(liveTranscript: transcript.text);
          if (transcript.isFinal && transcript.text.trim().isNotEmpty) {
            userEntryId = _nextId();
            state = state.copyWith(
              entries: [
                ...state.entries,
                ConversationEntry(
                  id: userEntryId,
                  kind: AssistantEntryKind.userUtterance,
                  text: transcript.text.trim(),
                ),
              ],
              liveTranscript: '',
            );
          }
        case VoiceCommandExecuted(:final result):
          state = state.copyWith(
            entries: [
              ...state.entries,
              ConversationEntry(
                id: _nextId(),
                kind: AssistantEntryKind.commandResult,
                text: result.userMessage,
                provenance: Provenance.local,
                actionResult: result,
              ),
            ],
            phase: _idlePhaseForConfig(),
            liveTranscript: '',
          );
        case VoiceQuestionStarted(:final decision):
          final prov = decision.target == RouteTarget.cloud
              ? Provenance.cloud
              : Provenance.local;
          state = state.copyWith(
            phase: state.phase == EaOrbPhase.testMode
                ? EaOrbPhase.testMode
                : EaOrbPhase.generating,
            activeProvenance: prov,
          );
          _ensureStreamingEntry(
            streamingIds: streamingIds,
            provenance: prov,
            routeDecision: decision,
          );
        case VoiceAnswerToken(:final provenance, :final token):
          final entryId = _ensureStreamingEntry(
            streamingIds: streamingIds,
            provenance: provenance,
          );
          _appendTokenToEntry(
            entryId: entryId,
            provenance: provenance,
            chunk: token.text,
          );
        case VoiceSentenceSpoken():
          break;
        case VoiceQuestionFinished(:final answer):
          final entryId = _ensureStreamingEntry(
            streamingIds: streamingIds,
            provenance: answer.provenance,
            routeDecision: answer.routeDecision,
          );
          _finalizeEntry(entryId: entryId, answer: answer);
          await _recordAnswerMeasurement(answer);
        case VoicePipelineCancelled():
          _closeStreamingEntries();
          state = state.copyWith(
            phase: _idlePhaseForConfig(),
            liveTranscript: '',
          );
        case VoicePipelineFailed(:final failure):
          hasFinishedWithError = true;
          _closeStreamingEntries();
          _appendError(failure);
          state = state.copyWith(
            phase: EaOrbPhase.error,
            liveTranscript: '',
          );
      }
    }

    if (!ref.mounted) return;
    if (!hasFinishedWithError && state.phase != EaOrbPhase.error) {
      state = state.copyWith(phase: _idlePhaseForConfig(), liveTranscript: '');
    }
    _activeToken = null;
    _scheduleWakeWordResume();
  }

  /// Cancels any active voice capture, LLM generation, and TTS playback.
  Future<void> cancelActive() async {
    _cancelWakeWordRestartTimer();
    final token = _activeToken;
    if (token != null && !token.isCancelled) {
      await ref.read(voicePipelineProvider).cancel(token);
    }
    if (!ref.mounted) return;
    _closeStreamingEntries();
    state = state.copyWith(
      phase: _idlePhaseForConfig(),
      liveTranscript: '',
    );
    _scheduleWakeWordResume();
  }

  /// Executes a fixed benchmark suite in test mode (US-A7).
  Future<EaFeedback?> runBenchmarkSeries() async {
    if (state.isBenchmarkRunning) return null;
    _cancelWakeWordRestartTimer();
    await _stopWakeWord();
    if (!ref.mounted) return null;

    final token = CancelToken();
    _activeToken = token;
    state = state.copyWith(
      isBenchmarkRunning: true,
      phase: EaOrbPhase.testMode,
      clearBanner: true,
    );

    final hook = ref.read(benchmarkLifecycleHookProvider);
    BenchmarkRun? completedRun;
    if (hook != null) {
      await hook.onStarted();
    }

    try {
      final result = await ref.read(runBenchmarkProvider).execute(
            cancelToken: token,
          );
      if (!ref.mounted) return null;

      _activeToken = null;
      switch (result) {
        case Success<BenchmarkReport>(:final value):
          completedRun = value.run;
          await ref.read(pendingOutboxCountProvider.notifier).refresh();
          if (!ref.mounted) return null;
          final msg = BenchmarkDoneFeedback(value.measurements.length);
          state = state.copyWith(
            isBenchmarkRunning: false,
            phase: _idlePhaseForConfig(),
            statusBanner: msg,
          );
          return msg;
        case Err<BenchmarkReport>(:final failure):
          _appendError(failure);
          state = state.copyWith(
            isBenchmarkRunning: false,
            phase: _idlePhaseForConfig(),
          );
          return null;
      }
    } finally {
      _activeToken = null;
      if (hook != null) {
        await hook.onFinished(completedRun);
      }
      if (ref.mounted) {
        _scheduleWakeWordResume();
      }
    }
  }

  Future<void> _executeDirectCommand(String text, Intent intent) async {
    final res = await ref
        .read(executeCommandProvider)
        .executeIntent(intent, text: text);
    if (!ref.mounted) return;

    switch (res) {
      case Success<ActionResult>(:final value):
        state = state.copyWith(
          entries: [
            ...state.entries,
            ConversationEntry(
              id: _nextId(),
              kind: AssistantEntryKind.commandResult,
              text: value.userMessage,
              provenance: Provenance.local,
              actionResult: value,
            ),
          ],
          phase: _idlePhaseForConfig(),
        );
      case Err<ActionResult>(:final failure):
        _appendError(failure);
    }
  }

  Future<void> _runAskQuestion(Utterance utterance) async {
    final token = CancelToken();
    _activeToken = token;
    final config = ref.read(configControllerProvider);
    state = state.copyWith(
      phase: config.mode == AppMode.test
          ? EaOrbPhase.testMode
          : EaOrbPhase.generating,
    );

    final streamingIds = <Provenance, String>{};
    RouteDecision? latestDecision;
    var hadNonCancelError = false;

    await for (final event in ref.read(askQuestionProvider).execute(
          utterance,
          cancelToken: token,
        )) {
      if (!ref.mounted) return;
      switch (event) {
        case AskQuestionRouted(:final decision):
          latestDecision = decision;
          final firstProv = decision.target == RouteTarget.cloud
              ? Provenance.cloud
              : Provenance.local;
          state = state.copyWith(activeProvenance: firstProv);
        case AskQuestionToken(:final provenance, :final token):
          final entryId = _ensureStreamingEntry(
            streamingIds: streamingIds,
            provenance: provenance,
            routeDecision: latestDecision,
          );
          _appendTokenToEntry(
            entryId: entryId,
            provenance: provenance,
            chunk: token.text,
          );
        case AskQuestionCompleted(:final answer):
          final entryId = _ensureStreamingEntry(
            streamingIds: streamingIds,
            provenance: answer.provenance,
            routeDecision: answer.routeDecision,
          );
          _finalizeEntry(entryId: entryId, answer: answer);
          await _recordAnswerMeasurement(answer);
        case AskQuestionFailed(:final failure):
          _closeStreamingEntries();
          if (failure is! CancelledFailure) {
            hadNonCancelError = true;
            _appendError(failure);
          }
      }
    }

    if (!ref.mounted) return;
    _activeToken = null;
    state = state.copyWith(
      phase: hadNonCancelError ? EaOrbPhase.error : _idlePhaseForConfig(),
    );
  }

  String _ensureStreamingEntry({
    required Map<Provenance, String> streamingIds,
    required Provenance provenance,
    RouteDecision? routeDecision,
  }) {
    final existing = streamingIds[provenance];
    if (existing != null) return existing;

    if (provenance == Provenance.fallback &&
        streamingIds.containsKey(Provenance.cloud)) {
      final cloudEntryId = streamingIds.remove(Provenance.cloud)!;
      streamingIds[Provenance.fallback] = cloudEntryId;
      final updated = [
        for (final entry in state.entries)
          if (entry.id == cloudEntryId)
            entry.copyWith(
              text: '',
              provenance: Provenance.fallback,
              routeDecision: routeDecision ?? entry.routeDecision,
              isStreaming: true,
            )
          else
            entry,
      ];
      state = state.copyWith(
        entries: updated,
        activeProvenance: Provenance.fallback,
      );
      return cloudEntryId;
    }

    final id = _nextId();
    streamingIds[provenance] = id;
    state = state.copyWith(
      entries: [
        ...state.entries,
        ConversationEntry(
          id: id,
          kind: AssistantEntryKind.assistantAnswer,
          text: '',
          provenance: provenance,
          routeDecision: routeDecision,
          isStreaming: true,
        ),
      ],
    );
    return id;
  }

  void _appendTokenToEntry({
    required String entryId,
    required Provenance provenance,
    required String chunk,
  }) {
    final updated = [
      for (final entry in state.entries)
        if (entry.id == entryId)
          entry.copyWith(
            text: '${entry.text}$chunk',
            provenance: provenance,
            isStreaming: true,
          )
        else
          entry,
    ];
    state = state.copyWith(entries: updated);
  }

  void _finalizeEntry({
    required String entryId,
    required Answer answer,
  }) {
    final updated = [
      for (final entry in state.entries)
        if (entry.id == entryId)
          entry.copyWith(
            text: answer.text,
            provenance: answer.provenance,
            answer: answer,
            routeDecision: answer.routeDecision,
            isStreaming: false,
          )
        else
          entry,
    ];
    state = state.copyWith(entries: updated);
  }

  void _closeStreamingEntries() {
    final updated = [
      for (final entry in state.entries)
        if (entry.isStreaming) entry.copyWith(isStreaming: false) else entry,
    ];
    state = state.copyWith(entries: updated);
  }

  void _appendError(Failure failure) {
    state = state.copyWith(
      entries: [
        ...state.entries,
        ConversationEntry(
          id: _nextId(),
          kind: AssistantEntryKind.errorNotice,
          text: failure.message,
          failure: failure,
        ),
      ],
    );
  }

  Future<void> _recordAnswerMeasurement(Answer answer) async {
    if (!ref.read(metricsRecordedByPortDecoratorProvider)) {
      final config = ref.read(configControllerProvider);
      final deviceState = ref.read(deviceStateControllerProvider);
      final isCloud = answer.provenance == Provenance.cloud;

      final measurement = Measurement(
        id: answer.id,
        useCase: UseCaseType.askQuestion,
        provenance: answer.provenance,
        model: isCloud ? config.cloudModelName : config.localModelName,
        quantization:
            isCloud ? config.cloudQuantization : config.localQuantization,
        threads: config.llmThreads,
        firstTokenMs: answer.firstTokenMs,
        totalMs: answer.totalMs,
        generatedTokens: answer.generatedTokens,
        tokensPerSecond: answer.tokensPerSecond,
        serverDurationMs: answer.serverDurationMs,
        network: deviceState.network,
        thermal: deviceState.thermal,
        routingRule: answer.routeDecision.decisiveRule,
        bytesSentToCloud: answer.bytesSentToCloud,
      );
      await ref.read(metricsPortProvider).record(measurement);
    }
    await ref.read(pendingOutboxCountProvider.notifier).refresh();
  }
}

/// Provider exposing [AssistantController] state.
final NotifierProvider<AssistantController, AssistantState>
    assistantControllerProvider =
    NotifierProvider<AssistantController, AssistantState>(
  AssistantController.new,
);
