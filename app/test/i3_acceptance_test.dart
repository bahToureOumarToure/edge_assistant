import 'dart:async';

import 'package:adapters/adapters.dart';
import 'package:edge_assistant/main.dart';
import 'package:edge_assistant/src/scheduling/fifo_model_queue.dart';
import 'package:engine_llamacpp/engine_llamacpp.dart';
import 'package:engine_vosk/engine_vosk.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ui/ui.dart';

class _ScriptedLlamaBackend implements LlamaCppBackend {
  new({
    this.chunks = const [
      "L'edge AI ",
      'traite vos données ',
      'localement. ',
      'Sans cloud.',
    ],
    this.chunkDelay = const Duration(milliseconds: 5),
    this.preloadDelay = Duration.zero,
  });

  final List<String> chunks;
  final Duration chunkDelay;
  final Duration preloadDelay;

  int generateCalls = 0;
  int? lastThreads;
  final List<int> cancelledRequestIds = [];
  int _nextId = 1;
  final Set<int> _cancelled = {};

  @override
  Future<bool> modelExists(String path) async => true;

  @override
  Future<int> startInference({
    required String modelPath,
    required String systemPrompt,
    required String userMessage,
    required int maxTokens,
    required int contextSize,
    required int threads,
    required int numGpuLayers,
    required double temperature,
    required LlamaRawChunkCallback onChunk,
    double repeatPenalty = 1.0,
    void Function(String log)? logger,
  }) async {
    final isWarmup = maxTokens == 1 && systemPrompt == 'Initialisation.';
    if (!isWarmup) {
      generateCalls++;
      lastThreads = threads;
    }

    final id = _nextId++;
    unawaited(
      _emitChunks(
        id: id,
        isWarmup: isWarmup,
        onChunk: onChunk,
      ),
    );
    return id;
  }

  Future<void> _emitChunks({
    required int id,
    required bool isWarmup,
    required LlamaRawChunkCallback onChunk,
  }) async {
    if (isWarmup) {
      if (preloadDelay > Duration.zero) {
        await Future<void>.delayed(preloadDelay);
      } else {
        await Future<void>.delayed(Duration.zero);
      }
      onChunk(const LlamaRawChunk(response: 'OK', done: true));
      return;
    }

    final buf = StringBuffer();
    for (var i = 0; i < chunks.length; i++) {
      await Future<void>.delayed(chunkDelay);
      if (_cancelled.contains(id)) {
        onChunk(LlamaRawChunk(response: buf.toString(), done: true));
        return;
      }
      buf.write(chunks[i]);
      onChunk(
        LlamaRawChunk(
          response: buf.toString(),
          done: i == chunks.length - 1,
        ),
      );
    }
  }

  @override
  Future<void> cancelInference(int requestId) async {
    cancelledRequestIds.add(requestId);
    _cancelled.add(requestId);
  }
}

class _ScriptedVoskClient implements VoskClient {
  new({this.utterance = "C'est quoi l'edge AI ?"});

  String utterance;
  final StreamController<VoskRawEvent> _controller =
      StreamController<VoskRawEvent>.broadcast();
  final StreamController<VoskRawEvent> _wakeWordController =
      StreamController<VoskRawEvent>.broadcast();

  int stopCount = 0;

  @override
  Stream<VoskRawEvent> get transcriptEvents => _controller.stream;

  @override
  Stream<VoskRawEvent> get wakeWordEvents => _wakeWordController.stream;

  @override
  Future<void> initModel(String modelPath) async {}

  @override
  Future<void> startListening({double sampleRate = 16000.0}) async {
    final words = utterance.split(' ');
    final partial = words.length > 1 ? words.take(1).join(' ') : utterance;
    unawaited(_emitTranscripts(partial));
  }

  Future<void> _emitTranscripts(String partial) async {
    await Future<void>.delayed(Duration.zero);
    if (!_controller.isClosed) {
      _controller.add(VoskRawEvent(text: partial, isFinal: false));
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (!_controller.isClosed) {
      _controller.add(
        VoskRawEvent(type: 'result', text: utterance, isFinal: true),
      );
    }
  }

  @override
  Future<void> stopListening() async {
    stopCount++;
  }

  @override
  Future<void> startWakeWord({double sampleRate = 16000.0}) async {}

  @override
  Future<void> stopWakeWord({bool keepAudioForCommand = false}) async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
    await _wakeWordController.close();
  }
}

class _RecordingTtsEngine implements TtsEngine {
  final List<String> spokenSentences = [];
  int stopCount = 0;

  @override
  Future<void> awaitSpeakCompletion(bool awaitCompletion) async {}

  @override
  Future<void> setLanguage(String language) async {}

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setSpeechRate(double rate) async {}

  @override
  Future<void> speak(String text) async {
    spokenSentences.add(text);
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }
}

class _RecordingIntentLauncher implements AndroidIntentLauncher {
  final List<(String action, String? package, Map<String, dynamic>? args)>
  calls = [];

  @override
  Future<void> launch({
    required String action,
    String? package,
    String? category,
    Map<String, dynamic>? arguments,
    List<int>? flags,
  }) async {
    calls.add((action, package, arguments));
  }
}

class _StaticDeviceStateChannel implements DeviceStateChannel {
  new({
    this.network = 'wifi',
    this.thermal = 'normal',
  });

  final StreamController<Map<Object?, Object?>> _controller =
      StreamController<Map<Object?, Object?>>.broadcast();

  String network;
  String thermal;

  @override
  Future<Map<Object?, Object?>> getDeviceState() async => {
    'network': network,
    'thermal': thermal,
    'freeRamMb': 4500,
  };

  @override
  Stream<Map<Object?, Object?>> watchDeviceState() => _controller.stream;

  Future<void> close() => _controller.close();
}

Future<ProviderScope> _buildI3Harness({
  required _ScriptedLlamaBackend llamaBackend,
  required _ScriptedVoskClient voskClient,
  required _RecordingTtsEngine ttsEngine,
  required _RecordingIntentLauncher intentLauncher,
  required _StaticDeviceStateChannel deviceChannel,
}) {
  final localLlm = LlamaCppLlmAdapter(
    modelPathResolver: () async => '/data/app/model.gguf',
    preloadParamsResolver: () async => const GenerationParamsSnapshot(
      threads: 4,
      contextSize: 2048,
      numGpuLayers: 0,
    ),
    backend: llamaBackend,
  );
  final stt = VoskSpeechToTextAdapter(
    modelPathResolver: () async => '/data/app/vosk-model-small-fr',
    modelDirectoryChecker: (_) => true,
    client: voskClient,
  );
  final tts = FlutterTtsAdapter(engine: ttsEngine);
  final phoneAction = AndroidPhoneActionAdapter(launcher: intentLauncher);
  final deviceState = AndroidDeviceStateAdapter(channel: deviceChannel);

  return buildLocalEnginesEdgeAssistantScope(
    localLlmOverride: localLlm,
    speechToTextOverride: stt,
    ttsOverride: tts,
    phoneActionOverride: phoneAction,
    deviceStateOverride: deviceState,
    modelQueue: FifoModelQueue(),
  );
}

void main() {
  testWidgets('US-T2 & US-A1: preloads non-blocking, streams LLM & speaks TTS',
      (tester) async {
    final llama = _ScriptedLlamaBackend(
      preloadDelay: const Duration(milliseconds: 25),
    );
    final vosk = _ScriptedVoskClient();
    final tts = _RecordingTtsEngine();
    final launcher = _RecordingIntentLauncher();
    final deviceChannel = _StaticDeviceStateChannel();
    addTearDown(() async {
      await vosk.dispose();
      await deviceChannel.close();
    });

    final scope = await _buildI3Harness(
      llamaBackend: llama,
      voskClient: vosk,
      ttsEngine: tts,
      intentLauncher: launcher,
      deviceChannel: deviceChannel,
    );

    await tester.pumpWidget(scope);
    await tester.pump();

    // UI remains interactive immediately while background preload runs (US-T2).
    expect(find.text('Bonjour'), findsOneWidget);
    expect(
      find.text("Modèle en chargement… L'interface reste utilisable."),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(
      find.text("Modèle en chargement… L'interface reste utilisable."),
      findsNothing,
    );

    // Push-to-talk (US-A1): tap voice orb -> STT -> LLM streaming -> TTS.
    await tester.tap(find.byType(EaVoiceOrb));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();

    expect(find.text("C'est quoi l'edge AI ?"), findsOneWidget);
    expect(
      find.text("L'edge AI traite vos données localement. Sans cloud."),
      findsOneWidget,
    );
    expect(find.textContaining('Local'), findsWidgets);
    expect(tts.spokenSentences, hasLength(2));
    expect(
      tts.spokenSentences.first,
      equals("L'edge AI traite vos données localement."),
    );
    expect(tts.spokenSentences.last, equals('Sans cloud.'));
    expect(llama.lastThreads, greaterThan(0));
  });

  testWidgets('US-A2: allowlisted voice & text commands bypass LLM under 200ms',
      (tester) async {
    final llama = _ScriptedLlamaBackend();
    final vosk = _ScriptedVoskClient(utterance: 'Ouvre WhatsApp');
    final tts = _RecordingTtsEngine();
    final launcher = _RecordingIntentLauncher();
    final deviceChannel = _StaticDeviceStateChannel();
    addTearDown(() async {
      await vosk.dispose();
      await deviceChannel.close();
    });

    final scope = await _buildI3Harness(
      llamaBackend: llama,
      voskClient: vosk,
      ttsEngine: tts,
      intentLauncher: launcher,
      deviceChannel: deviceChannel,
    );

    await tester.pumpWidget(scope);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();

    // 1. Voice command: openApp (WhatsApp)
    await tester.tap(find.byType(EaVoiceOrb));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump();

    expect(llama.generateCalls, equals(0));
    expect(launcher.calls, hasLength(1));
    expect(launcher.calls.first.$1, equals('android.intent.action.MAIN'));
    expect(launcher.calls.first.$2, equals('com.whatsapp'));
    expect(find.textContaining('Ouverture de whatsapp.'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(EdgeAssistantApp)),
    );
    final cmdEntry = container
        .read(assistantControllerProvider)
        .entries
        .lastWhere((e) => e.kind == AssistantEntryKind.commandResult);
    expect(cmdEntry.actionResult?.durationMs, lessThan(200));

    // 2. Non-allowlisted app returns clear failure notice without calling LLM.
    await tester.enterText(find.byType(TextField), 'Ouvre AppInconnue');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(llama.generateCalls, equals(0));
    expect(find.textContaining('hors liste blanche'), findsOneWidget);
  });

  testWidgets('US-A3 & US-A4: privacy & airplane mode force zero-byte local',
      (tester) async {
    final llama = _ScriptedLlamaBackend(
      chunks: const ['Réponse strictement locale.'],
    );
    final vosk = _ScriptedVoskClient();
    final tts = _RecordingTtsEngine();
    final launcher = _RecordingIntentLauncher();
    final deviceChannel = _StaticDeviceStateChannel(
      network: 'offline',
      thermal: 'warm',
    );
    addTearDown(() async {
      await vosk.dispose();
      await deviceChannel.close();
    });

    final scope = await _buildI3Harness(
      llamaBackend: llama,
      voskClient: vosk,
      ttsEngine: tts,
      intentLauncher: launcher,
      deviceChannel: deviceChannel,
    );

    await tester.pumpWidget(scope);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();

    // US-A4: non-alarming offline notice visible.
    expect(
      find.text('Mode hors ligne actif : les requêtes restent en local.'),
      findsOneWidget,
    );

    // US-A3: personal info prompt forces Gardé en local & 0 cloud bytes.
    await tester.enterText(
      find.byType(TextField),
      'Mon e-mail est alice@example.com',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump();

    expect(find.text('Gardé en local'), findsOneWidget);
    expect(find.text('Réponse strictement locale.'), findsOneWidget);

    await tester.tap(find.text('Pourquoi local ?').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('0\u202Fo'), findsOneWidget);
  });

  testWidgets('US-A6: Annuler aborts slow LLM, TTS and STT within 500 ms',
      (tester) async {
    final llama = _ScriptedLlamaBackend(
      chunks: const ['Mot1 ', 'Mot2 ', 'Mot3 ', 'Mot4 ', 'Mot5'],
      chunkDelay: const Duration(milliseconds: 120),
    );
    final vosk = _ScriptedVoskClient(utterance: 'Explique la physique');
    final tts = _RecordingTtsEngine();
    final launcher = _RecordingIntentLauncher();
    final deviceChannel = _StaticDeviceStateChannel();
    addTearDown(() async {
      await vosk.dispose();
      await deviceChannel.close();
    });

    final scope = await _buildI3Harness(
      llamaBackend: llama,
      voskClient: vosk,
      ttsEngine: tts,
      intentLauncher: launcher,
      deviceChannel: deviceChannel,
    );

    await tester.pumpWidget(scope);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump();

    await tester.tap(find.byType(EaVoiceOrb));
    await tester.pump();
    // Allow STT to complete and LLM first token to stream in.
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Annuler'), findsOneWidget);

    final sw = Stopwatch()..start();
    await tester.tap(find.text('Annuler'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    sw.stop();

    expect(sw.elapsedMilliseconds, lessThan(500));
    expect(llama.cancelledRequestIds, isNotEmpty);
    expect(tts.stopCount, greaterThan(0));
    expect(vosk.stopCount, greaterThan(0));
    expect(find.text('Appuyez pour parler'), findsOneWidget);

    // Flush any delayed timer cleanly before test teardown.
    await tester.pump(const Duration(milliseconds: 200));
  });
}
