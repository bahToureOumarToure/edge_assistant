import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:test/test.dart';

void main() {
  Utterance utterance(String text) => Utterance(
        id: UuidV7.generate(now: () => DateTime.utc(2026, 12, 12, 10)),
        text: text,
        timestamp: DateTime.utc(2026, 12, 12, 10),
      );

  group('RequestRouter — 6 rules in strict priority order', () {
    test('rule 1: privacy always forces local even in test mode or warm',
        () async {
      final configPort = FakeConfigPort(
        initialConfig: const Config(
          mode: AppMode.test,
          complexityCharThreshold: 10,
        ),
      );
      final devicePort = FakeDeviceStatePort(
        initialState: const DeviceState(
          network: NetworkType.wifi,
          thermal: ThermalState.hot,
          freeRamMb: 2048,
        ),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: devicePort,
      );

      final result = await router.route(
        utterance('Envoie mon iban à alice@example.com'),
      );
      final decision = result.valueOrNull!;

      expect(decision.target, equals(RouteTarget.local));
      expect(decision.decisiveRule, equals(RoutingRule.privacy));
      expect(decision.isPrivacyProtected, isTrue);
      expect(decision.evaluatedRules, equals([RoutingRule.privacy]));
    });

    test('rule 2: test mode routes clean query to both when online', () async {
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: FakeConfigPort(
          initialConfig: const Config(mode: AppMode.test),
        ),
        deviceStatePort: FakeDeviceStatePort(),
      );

      final decision = (await router.route(
        utterance("C'est quoi l'edge computing ?"),
      ))
          .valueOrNull!;

      expect(decision.target, equals(RouteTarget.both));
      expect(decision.decisiveRule, equals(RoutingRule.testMode));
      expect(
        decision.evaluatedRules,
        equals([RoutingRule.privacy, RoutingRule.testMode]),
      );
    });

    test('rule 3: offline or open circuit breaker forces local', () async {
      final devicePort = FakeDeviceStatePort(
        initialState: const DeviceState(
          network: NetworkType.offline,
          thermal: ThermalState.hot,
          freeRamMb: 2048,
        ),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: FakeConfigPort(
          initialConfig: const Config(
            mode: AppMode.test,
            complexityCharThreshold: 5,
          ),
        ),
        deviceStatePort: devicePort,
      );

      final offlineDecision = (await router.route(
        utterance('Une question très longue ?'),
      ))
          .valueOrNull!;
      expect(offlineDecision.target, equals(RouteTarget.local));
      expect(offlineDecision.decisiveRule, equals(RoutingRule.availability));

      devicePort.emit(
        const DeviceState(
          network: NetworkType.wifi,
          thermal: ThermalState.hot,
          freeRamMb: 2048,
          isCloudCircuitOpen: true,
        ),
      );
      final circuitDecision = (await router.route(
        utterance('Une question très longue ?'),
      ))
          .valueOrNull!;
      expect(circuitDecision.target, equals(RouteTarget.local));
      expect(circuitDecision.decisiveRule, equals(RoutingRule.availability));
      expect(circuitDecision.reason, contains('disjoncteur'));
    });

    test('rule 3: unconfigured cloud keeps test mode and hot device local',
        () async {
      for (final mode in AppMode.values) {
        final router = RequestRouter(
          privacyPolicy: const PrivacyPolicy(),
          configPort: FakeConfigPort(initialConfig: Config(mode: mode)),
          deviceStatePort: FakeDeviceStatePort(
            initialState: const DeviceState(
              network: NetworkType.wifi,
              thermal: ThermalState.hot,
              freeRamMb: 2048,
              isCloudConfigured: false,
            ),
          ),
        );

        final decision = (await router.route(
          utterance("C'est quoi l'edge computing ?"),
        ))
            .valueOrNull!;

        expect(decision.target, equals(RouteTarget.local), reason: '$mode');
        expect(
          decision.decisiveRule,
          equals(RoutingRule.availability),
          reason: '$mode',
        );
        expect(decision.reason, contains('non configuré'));
      }
    });

    test('rule 4: warm or hot device offloads to cloud when online', () async {
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: FakeConfigPort(),
        deviceStatePort: FakeDeviceStatePort(
          initialState: const DeviceState(
            network: NetworkType.cellular,
            thermal: ThermalState.warm,
            freeRamMb: 2048,
          ),
        ),
      );

      final decision =
          (await router.route(utterance('Bonjour ?'))).valueOrNull!;
      expect(decision.target, equals(RouteTarget.cloud));
      expect(decision.decisiveRule, equals(RoutingRule.thermal));
      expect(
        decision.evaluatedRules,
        equals([
          RoutingRule.privacy,
          RoutingRule.availability,
          RoutingRule.thermal,
        ]),
      );
    });

    test('rule 5: complexity thresholds from ConfigPort offload to cloud',
        () async {
      final configPort = FakeConfigPort(
        initialConfig: const Config(
          complexityCharThreshold: 40,
          complexityWordThreshold: 8,
        ),
      );
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );

      final byLength = (await router.route(
        utterance('Explique en détail comment fonctionne la quantification Q4'),
      ))
          .valueOrNull!;
      expect(byLength.target, equals(RouteTarget.cloud));
      expect(byLength.decisiveRule, equals(RoutingRule.complexity));

      final byMultiQuestion = (await router.route(
        utterance('Pourquoi ? Comment ?'),
      ))
          .valueOrNull!;
      expect(byMultiQuestion.target, equals(RouteTarget.cloud));
      expect(byMultiQuestion.decisiveRule, equals(RoutingRule.complexity));

      configPort.config = const Config(
        complexityCharThreshold: 200,
        complexityWordThreshold: 50,
      );
      final nowLocal = (await router.route(
        utterance('Explique en détail comment fonctionne la quantification Q4'),
      ))
          .valueOrNull!;
      expect(nowLocal.target, equals(RouteTarget.local));
      expect(nowLocal.decisiveRule, equals(RoutingRule.defaultLocal));
    });

    test('rule 6: short neutral query online defaults to local', () async {
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: FakeConfigPort(),
        deviceStatePort: FakeDeviceStatePort(),
      );

      final decision = (await router.route(
        utterance("C'est quoi l'edge ?"),
      ))
          .valueOrNull!;
      expect(decision.target, equals(RouteTarget.local));
      expect(decision.decisiveRule, equals(RoutingRule.defaultLocal));
      expect(
        decision.evaluatedRules,
        equals([
          RoutingRule.privacy,
          RoutingRule.availability,
          RoutingRule.thermal,
          RoutingRule.complexity,
          RoutingRule.defaultLocal,
        ]),
      );
    });

    test('supports strategyOverride and propagates port errors', () async {
      final configPort = FakeConfigPort(
        initialConfig: const Config(mode: AppMode.test),
      );
      final devicePort = FakeDeviceStatePort();
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: devicePort,
      );

      final overridden = (await router.route(
        utterance("C'est quoi l'edge ?"),
        strategyOverride: const NormalRoutingStrategy(),
      ))
          .valueOrNull!;
      expect(overridden.target, equals(RouteTarget.local));
      expect(overridden.decisiveRule, equals(RoutingRule.defaultLocal));

      configPort.forcedFailure = const StorageFailure(message: 'cfg err');
      expect((await router.route(utterance('hi'))).isFailure, isTrue);

      configPort.forcedFailure = null;
      devicePort.forcedFailure = const StorageFailure(message: 'dev err');
      expect((await router.route(utterance('hi'))).isFailure, isTrue);
    });
  });
}
