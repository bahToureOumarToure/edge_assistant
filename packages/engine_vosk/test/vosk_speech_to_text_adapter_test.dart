import 'dart:async';
import 'dart:io';

import 'package:domain/contract_tests.dart';
import 'package:domain/domain.dart';
import 'package:engine_vosk/engine_vosk.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryVoskClient implements VoskClient {
  new({
    this.events = const [
      VoskRawEvent(text: 'ouvre', isFinal: false),
      VoskRawEvent(type: 'result', text: 'Ouvre WhatsApp', isFinal: true),
    ],
    this.streamingMode = false,
  });

  final List<VoskRawEvent> events;
  final bool streamingMode;
  final StreamController<VoskRawEvent> _controller =
      StreamController<VoskRawEvent>.broadcast();
  final StreamController<VoskRawEvent> _wakeWordController =
      StreamController<VoskRawEvent>.broadcast();

  PlatformException? initError;
  PlatformException? startError;
  PlatformException? stopError;
  PlatformException? wakeWordStartError;

  int initCount = 0;
  int startCount = 0;
  int stopCount = 0;
  int wakeWordStartCount = 0;
  int wakeWordStopCount = 0;
  final List<bool> stopKeepAudioFlags = [];
  int disposeCount = 0;

  @override
  Stream<VoskRawEvent> get transcriptEvents => _controller.stream;

  @override
  Stream<VoskRawEvent> get wakeWordEvents => _wakeWordController.stream;

  void emitWakeWordRaw(VoskRawEvent event) {
    if (!_wakeWordController.isClosed) {
      _wakeWordController.add(event);
    }
  }

  @override
  Future<void> initModel(String modelPath) async {
    initCount++;
    final err = initError;
    if (err != null) throw err;
  }

  @override
  Future<void> startListening({double sampleRate = 16000.0}) async {
    startCount++;
    final err = startError;
    if (err != null) throw err;

    if (streamingMode) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 2), () {
          if (!_controller.isClosed) {
            _controller.add(
              const VoskRawEvent(
                text: 'question en cours',
                isFinal: false,
              ),
            );
          }
        }),
      );
      return;
    }

    for (final item in events) {
      await Future<void>.delayed(Duration.zero);
      if (!_controller.isClosed) {
        _controller.add(item);
      }
    }
  }

  @override
  Future<void> stopListening() async {
    stopCount++;
    final err = stopError;
    if (err != null) throw err;
  }

  @override
  Future<void> startWakeWord({double sampleRate = 16000.0}) async {
    wakeWordStartCount++;
    final err = wakeWordStartError;
    if (err != null) throw err;
  }

  @override
  Future<void> stopWakeWord({bool keepAudioForCommand = false}) async {
    wakeWordStopCount++;
    stopKeepAudioFlags.add(keepAudioForCommand);
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    await _controller.close();
    await _wakeWordController.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  runSpeechToTextPortContractTests(
    group: group,
    test: test,
    createPort: () async => VoskSpeechToTextAdapter(
      modelPathResolver: () async => '/data/app/vosk-model-small-fr',
      modelDirectoryChecker: (_) => true,
      client: _InMemoryVoskClient(),
    ),
    createStreamingPort: () async => VoskSpeechToTextAdapter(
      modelPathResolver: () async => '/data/app/vosk-model-small-fr',
      modelDirectoryChecker: (_) => true,
      client: _InMemoryVoskClient(streamingMode: true),
    ),
    createFailingPort: () async => VoskSpeechToTextAdapter(
      modelPathResolver: () async => '/data/app/vosk-model-small-fr',
      modelDirectoryChecker: (_) => true,
      client: _InMemoryVoskClient()
        ..startError = PlatformException(
          code: 'PERMISSION_DENIED',
          message: 'Microphone refusé',
        ),
    ),
    disposePort: (port) => (port as VoskSpeechToTextAdapter).dispose(),
  );

  group('VoskSpeechToTextAdapter & MethodChannelVoskClient details', () {
    test('parseVoskJsonHypothesis handles partial, final, accents & malformed',
        () {
      expect(
        parseVoskJsonHypothesis('{"partial": "  allo  "}', isFinal: false),
        equals('allo'),
      );
      expect(
        parseVoskJsonHypothesis(
          '{"text": "Quelle est la météo à Paris ?"}',
          isFinal: true,
        ),
        equals('Quelle est la météo à Paris ?'),
      );
      expect(parseVoskJsonHypothesis('{invalid json', isFinal: true), isEmpty);
      expect(
        parseVoskJsonHypothesis('plain text', isFinal: false),
        equals('plain text'),
      );
      expect(
        parseVoskChannelEvent({
          'type': 'result',
          'rawJson': '{"text": "bonjour"}',
          'isFinal': true,
          'confidence': 0.88,
        })?.text,
        equals('bonjour'),
      );
      expect(parseVoskChannelEvent(42), isNull);
    });

    test('concurrent preload coalesces initModel and ignores empty partials',
        () async {
      final client = _InMemoryVoskClient(
        events: const [
          VoskRawEvent(text: '   ', isFinal: false),
          VoskRawEvent(text: 'bonjour', isFinal: false),
          VoskRawEvent(type: 'result', text: 'bonjour l edge', isFinal: true),
        ],
      );
      final adapter = VoskSpeechToTextAdapter(
        modelPathResolver: () async => '/data/app/vosk-model-small-fr',
        modelDirectoryChecker: (_) => true,
        client: client,
      );

      final preloads = await Future.wait([
        adapter.preload(),
        adapter.preload(),
      ]);
      expect(preloads.every((r) => r.isSuccess), isTrue);
      expect(client.initCount, equals(1));
      expect(adapter.isLoaded, isTrue);

      final items = await adapter.listen().toList();
      expect(items, hasLength(2));
      expect(items[0].valueOrNull?.text, equals('bonjour'));
      expect(items[1].valueOrNull?.isFinal, isTrue);

      await adapter.dispose();
    });

    test('reports ModelNotReadyFailure when model folder is absent', () async {
      final adapter = VoskSpeechToTextAdapter(
        modelPathResolver: () async => '/data/app/missing-vosk',
        modelDirectoryChecker: (_) => false,
        client: _InMemoryVoskClient(),
      );

      final events = await adapter.listen().toList();
      expect(events.single.failureOrNull, isA<ModelNotReadyFailure>());
      await adapter.dispose();
    });

    test('stop maps PlatformException into typed Failure cleanly', () async {
      final client = _InMemoryVoskClient()
        ..stopError = PlatformException(
          code: 'STOP_ERROR',
          message: 'AudioRecord busy',
        );
      final adapter = VoskSpeechToTextAdapter(
        modelPathResolver: () async => '/data/app/vosk',
        modelDirectoryChecker: (_) => true,
        client: client,
      );

      final res = await adapter.stop();
      expect(res.failureOrNull, isA<InferenceFailure>());
    });

    test('MethodChannelVoskClient invokes native channels & checks dirs',
        () async {
      final calls = <MethodCall>[];
      const methodChannel =
          MethodChannel('com.edgeassistant.engine_vosk/methods');
      const eventChannel =
          EventChannel('com.edgeassistant.engine_vosk/transcripts');

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            ..setMockMethodCallHandler(methodChannel, (call) async {
              calls.add(call);
              return null;
            })
            ..setMockStreamHandler(
              eventChannel,
              MockStreamHandler.inline(
                onListen: (args, events) {
                  events
                    ..success({
                      'type': 'result',
                      'rawJson': '{"text": "mets une alarme à 7 h"}',
                      'isFinal': true,
                    })
                    ..endOfStream();
                },
              ),
            );

      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(methodChannel, null)
          ..setMockStreamHandler(eventChannel, null);
      });

      final client = MethodChannelVoskClient();
      final emittedFuture = client.transcriptEvents.first;
      await client.initModel('/data/vosk');
      await client.startListening();
      final event = await emittedFuture;
      await client.stopListening();
      await client.dispose();

      expect(event.text, equals('mets une alarme à 7 h'));
      expect(event.isFinal, isTrue);
      expect(
        calls.map((c) => c.method).toList(),
        equals(['initModel', 'startListening', 'stopListening', 'dispose']),
      );

      final tmpDir = Directory.systemTemp.createTempSync('ea_vosk_dir_');
      try {
        expect(MethodChannelVoskClient.modelDirectoryExists(''), isFalse);
        expect(
          MethodChannelVoskClient.modelDirectoryExists(tmpDir.path),
          isFalse,
        );
        File('${tmpDir.path}/README').writeAsStringSync('ok');
        expect(
          MethodChannelVoskClient.modelDirectoryExists(tmpDir.path),
          isTrue,
        );
      } finally {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test('WakeWordMatcher detects ENIAD phonetic variants and ignores normal '
        'French sentences', () {
      const matcher = WakeWordMatcher();

      for (final hit in const [
        'eniad',
        'hey eniad',
        'éniade',
        'et niade',
        'salut éniard',
        'bonjour enyat',
        'ok assistant',
        'hey edge',
      ]) {
        expect(matcher.match(hit), equals('Hey ENIAD'), reason: hit);
      }

      for (final miss in const [
        '',
        'bonjour comment ça va',
        'il y a un chat dans le jardin',
        'ouvre whatsapp',
        'mets une alarme à 7 heures',
      ]) {
        expect(matcher.match(miss), isNull, reason: miss);
      }
    });

    test('VoskWakeWordAdapter streams events with cooldown deduplication & '
        'maps native failures', () async {
      var now = DateTime.utc(2026, 12, 14, 23, 15);
      final client = _InMemoryVoskClient();
      final adapter = VoskWakeWordAdapter(
        modelPathResolver: () async => '/data/app/vosk-model-small-fr',
        modelDirectoryChecker: (_) => true,
        client: client,
        now: () => now,
      );

      final received = <Result<WakeEvent>>[];
      final sub = adapter.events().listen(received.add);

      final startRes = await adapter.start();
      expect(startRes.isSuccess, isTrue);
      expect(adapter.isActive, isTrue);
      expect(client.wakeWordStartCount, equals(1));

      // Ignore non-wake speech, emit wake phrase, deduplicate partial repeats.
      client
        ..emitWakeWordRaw(const VoskRawEvent(text: 'bonjour', isFinal: false))
        ..emitWakeWordRaw(
          const VoskRawEvent(
            text: 'hey eniad',
            isFinal: false,
            confidence: 0.9,
          ),
        );
      now = now.add(const Duration(milliseconds: 500));
      client.emitWakeWordRaw(
        const VoskRawEvent(type: 'result', text: 'et niade', isFinal: true),
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      expect(received.single.valueOrNull?.keyword, equals('Hey ENIAD'));

      // After cooldown expires, second wake utterance triggers cleanly.
      now = now.add(const Duration(seconds: 2));
      client.emitWakeWordRaw(
        const VoskRawEvent(text: 'salut éniard', isFinal: false),
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(2));

      await adapter.stop();
      expect(adapter.isActive, isFalse);
      expect(client.wakeWordStopCount, equals(1));
      // Stopped right after a wake event: microphone handed over.
      expect(client.stopKeepAudioFlags, equals([true]));
      await sub.cancel();
      await adapter.dispose();

      // Missing model returns ModelNotReadyFailure.
      final missingAdapter = VoskWakeWordAdapter(
        modelPathResolver: () async => '/data/app/missing',
        modelDirectoryChecker: (_) => false,
        client: _InMemoryVoskClient(),
      );
      expect(
        (await missingAdapter.start()).failureOrNull,
        isA<ModelNotReadyFailure>(),
      );
      await missingAdapter.dispose();
    });

    test('stopping long after a wake event releases the microphone', () async {
      var now = DateTime.utc(2026, 12, 15, 9);
      final client = _InMemoryVoskClient();
      final adapter = VoskWakeWordAdapter(
        modelPathResolver: () async => '/data/app/vosk-model-small-fr',
        modelDirectoryChecker: (_) => true,
        client: client,
        now: () => now,
      );
      final sub = adapter.events().listen((_) {});

      await adapter.start();
      await adapter.stop();
      expect(client.stopKeepAudioFlags, equals([false]));

      await adapter.start();
      client.emitWakeWordRaw(
        const VoskRawEvent(text: 'hey eniad', isFinal: false),
      );
      await Future<void>.delayed(Duration.zero);
      now = now.add(const Duration(seconds: 10));
      await adapter.stop();
      expect(client.stopKeepAudioFlags, equals([false, false]));

      await sub.cancel();
      await adapter.dispose();
    });

    test('WakeWordMatcher strips a leading wake phrase only', () {
      const matcher = WakeWordMatcher();
      expect(
        matcher.stripLeadingWakePhrase('hey eniad ouvre WhatsApp'),
        equals('ouvre WhatsApp'),
      );
      expect(
        matcher.stripLeadingWakePhrase('ok assistant quelle heure est-il'),
        equals('quelle heure est-il'),
      );
      expect(matcher.stripLeadingWakePhrase('hey eniad'), isEmpty);
      expect(
        matcher.stripLeadingWakePhrase('ouvre WhatsApp'),
        equals('ouvre WhatsApp'),
      );
      expect(
        matcher.stripLeadingWakePhrase("c'est quoi l'eniac"),
        equals("c'est quoi l'eniac"),
      );
    });
  });
}
