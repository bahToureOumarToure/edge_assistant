import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:test/test.dart';

void main() {
  Utterance makeUtterance(String text) => Utterance(
        id: UuidV7.generate(now: () => DateTime.utc(2026, 12, 12, 10)),
        text: text,
        timestamp: DateTime.utc(2026, 12, 12, 10),
      );

  group('AskQuestion', () {
    test('streams local answer with enableThinking always false', () async {
      final localLlm = FakeLlmPort(
        tokens: const ['Bonjour ', 'tout le monde.'],
      );
      final cloudLlm = FakeLlmPort(tokens: const ['Cloud']);
      final configPort = FakeConfigPort(
        initialConfig: const Config(llmThreads: 6),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );
      final useCase = AskQuestion(
        localLlm: localLlm,
        cloudLlm: cloudLlm,
        router: router,
        configPort: configPort,
      );

      final events = await useCase
          .execute(makeUtterance("C'est quoi l'edge ?"))
          .toList();

      expect(events.whereType<AskQuestionRouted>(), hasLength(1));
      expect(events.whereType<AskQuestionToken>(), hasLength(2));
      final completed = events.whereType<AskQuestionCompleted>().single;
      expect(completed.answer.text, equals('Bonjour tout le monde.'));
      expect(completed.answer.provenance, equals(Provenance.local));
      expect(completed.answer.bytesSentToCloud, equals(0));
      expect(localLlm.lastParams?.threads, equals(6));
      expect(localLlm.lastParams?.enableThinking, isFalse);
      expect(localLlm.lastParams?.temperature, equals(0.0));
      expect(
        localLlm.lastParams?.repeatPenalty,
        equals(defaultRepeatPenalty),
      );
      expect(
        localLlm.lastPrompt?.systemPrompt,
        equals(defaultAssistantSystemPrompt),
      );
      expect(
        localLlm.lastPrompt?.routingRule,
        equals(
          events.whereType<AskQuestionRouted>().single.decision.decisiveRule,
        ),
      );
      expect(cloudLlm.callCount, equals(0));
    });

    test(
      'US-A3: zero bytes sent to cloud on sensitive prompt even in test mode',
      () async {
      final localLlm = FakeLlmPort(tokens: const ['Réponse locale.']);
      final cloudLlm = FakeLlmPort(tokens: const ['Cloud']);
      final configPort = FakeConfigPort(
        initialConfig: const Config(
          mode: AppMode.test,
          complexityCharThreshold: 5,
        ),
      );
      final devicePort = FakeDeviceStatePort(
        initialState: const DeviceState(
          network: NetworkType.wifi,
          thermal: ThermalState.hot,
          freeRamMb: 4096,
        ),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: devicePort,
      );
      final useCase = AskQuestion(
        localLlm: localLlm,
        cloudLlm: cloudLlm,
        router: router,
        configPort: configPort,
      );

      final events = await useCase
          .execute(makeUtterance('Envoie un mail à alice@example.com'))
          .toList();

      final completed = events.whereType<AskQuestionCompleted>().single;
      expect(completed.answer.provenance, equals(Provenance.local));
      expect(completed.answer.routeDecision.isPrivacyProtected, isTrue);
      expect(completed.answer.bytesSentToCloud, equals(0));
      expect(cloudLlm.callCount, equals(0));
      expect(cloudLlm.bytesReceived, equals(0));
    });

    test('routes to cloud on warm device and sequentially to both in test mode',
        () async {
      final localLlm = FakeLlmPort(tokens: const ['Local']);
      final cloudLlm = FakeLlmPort(
        tokens: const ['Cloud ', 'answer.'],
        serverDurationMs: 45,
      );
      final configPort = FakeConfigPort();
      final devicePort = FakeDeviceStatePort(
        initialState: const DeviceState(
          network: NetworkType.wifi,
          thermal: ThermalState.warm,
          freeRamMb: 4096,
        ),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: devicePort,
      );
      final useCase = AskQuestion(
        localLlm: localLlm,
        cloudLlm: cloudLlm,
        router: router,
        configPort: configPort,
      );

      final cloudEvents = await useCase
          .execute(makeUtterance("C'est quoi l'edge ?"))
          .toList();
      final cloudDone = cloudEvents.whereType<AskQuestionCompleted>().single;
      expect(cloudDone.answer.provenance, equals(Provenance.cloud));
      expect(cloudDone.answer.serverDurationMs, equals(45));
      expect(cloudDone.answer.bytesSentToCloud, greaterThan(0));

      configPort.config = const Config(mode: AppMode.test);
      final bothEvents = await useCase
          .execute(makeUtterance("C'est quoi l'edge ?"))
          .toList();
      final answers =
          bothEvents.whereType<AskQuestionCompleted>().map((e) => e.answer);
      expect(
        answers.map((a) => a.provenance),
        equals([Provenance.local, Provenance.cloud]),
      );
    });

    test('US-A6: cancels mid-stream via CancelToken and validates empty input',
        () async {
      final localLlm = FakeLlmPort(
        tokens: const ['un ', 'deux ', 'trois ', 'quatre'],
        tokenDelay: const Duration(milliseconds: 20),
      );
      final configPort = FakeConfigPort();
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );
      final useCase = AskQuestion(
        localLlm: localLlm,
        router: router,
        configPort: configPort,
      );

      final emptyEvents = await useCase.execute(makeUtterance('   ')).toList();
      expect(
        (emptyEvents.single as AskQuestionFailed).failure,
        isA<ValidationFailure>(),
      );

      final cancelToken = CancelToken();
      final collected = <AskQuestionEvent>[];
      await for (final event in useCase.execute(
        makeUtterance('Explique ?'),
        cancelToken: cancelToken,
      )) {
        collected.add(event);
        if (event is AskQuestionToken) {
          cancelToken.cancel();
        }
      }

      expect(collected.whereType<AskQuestionCompleted>(), isEmpty);
      expect(
        collected.whereType<AskQuestionFailed>().single.failure,
        isA<CancelledFailure>(),
      );
    });

    test(
      'propagates Provenance.fallback and clears partial cloud text cleanly',
      () async {
      final fallbackCloud = FakeLlmPort(
        tokens: const ['Nuage ', 'partiel ', 'Repli ', 'local.'],
      );
      final customStream = _FallbackInjectingLlmPort();
      final configPort = FakeConfigPort();
      final deviceState = FakeDeviceStatePort(
        initialState: const DeviceState(
          network: NetworkType.wifi,
          thermal: ThermalState.warm,
          freeRamMb: 4096,
        ),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: deviceState,
      );
      final useCase = AskQuestion(
        localLlm: fallbackCloud,
        cloudLlm: customStream,
        router: router,
        configPort: configPort,
      );

      final events =
          await useCase.execute(makeUtterance('Explique HTTP/3')).toList();
      final completed = events.whereType<AskQuestionCompleted>().single.answer;
      expect(completed.provenance, equals(Provenance.fallback));
      expect(completed.text, equals('Réponse locale.'));
      expect(completed.serverDurationMs, isNull);
    });
  });
}

class _FallbackInjectingLlmPort implements LlmPort {
  @override
  bool get isLoaded => true;

  @override
  Future<Result<void>> preload() async => const Success(null);

  @override
  Stream<Result<Token>> generate(
    Prompt prompt,
    GenerationParams params,
    CancelToken cancelToken,
  ) async* {
    yield const Success(
      Token(text: 'Début cloud ', index: 0, serverDurationMs: 25),
    );
    yield const Success(
      Token(
        text: 'Réponse ',
        index: 0,
        provenance: Provenance.fallback,
      ),
    );
    yield const Success(
      Token(
        text: 'locale.',
        index: 1,
        isFinal: true,
        provenance: Provenance.fallback,
      ),
    );
  }
}
