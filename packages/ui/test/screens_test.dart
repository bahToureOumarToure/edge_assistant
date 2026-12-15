import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ui/ui.dart';

void main() {
  ProviderScope buildScope({
    required FakeLlmPort localLlm,
    required FakeLlmPort cloudLlm,
    required FakeDeviceStatePort deviceState,
    required FakeConfigPort config,
    FakeVisionPort? localVision,
    FakeSpeechToTextPort? stt,
    FakeWakeWordPort? wakeWord,
    FakePhoneActionPort? phoneAction,
    FakeOutboxPort? outbox,
    Future<int> Function()? runPublisher,
  }) {
    final effectiveOutbox = outbox ?? FakeOutboxPort();
    final metrics = FakeMetricsPort(outbox: effectiveOutbox);

    return ProviderScope(
      overrides: [
        localLlmPortProvider.overrideWithValue(localLlm),
        cloudLlmPortProvider.overrideWithValue(cloudLlm),
        speechToTextPortProvider.overrideWithValue(
          stt ?? FakeSpeechToTextPort(),
        ),
        wakeWordPortProvider.overrideWithValue(wakeWord),
        intentClassifierPortProvider.overrideWithValue(
          FakeIntentClassifierPort(),
        ),
        phoneActionPortProvider.overrideWithValue(
          phoneAction ?? FakePhoneActionPort(),
        ),
        textToSpeechPortProvider.overrideWithValue(FakeTextToSpeechPort()),
        visionPortProvider.overrideWithValue(localVision ?? FakeVisionPort()),
        metricsPortProvider.overrideWithValue(metrics),
        outboxPortProvider.overrideWithValue(effectiveOutbox),
        remoteStorePortProvider.overrideWithValue(
          FakeRemoteMeasurementStorePort(),
        ),
        deviceStatePortProvider.overrideWithValue(deviceState),
        configPortProvider.overrideWithValue(config),
        configUpdaterProvider.overrideWithValue((next) async {
          config.config = next;
        }),
        demoDeviceStateUpdaterProvider.overrideWithValue((next) async {
          deviceState.emit(next);
        }),
        benchmarkRunPublisherProvider.overrideWithValue(runPublisher),
      ],
      child: MaterialApp(
        theme: eaTheme(),
        locale: const Locale('fr'),
        supportedLocales: EaLocalizations.supportedLocales,
        localizationsDelegates: EaLocalizations.localizationsDelegates,
        home: const EdgeAssistantShell(),
      ),
    );
  }

  group('Edge Assistant screens', () {
    testWidgets(
      'AssistantScreen handles local question, privacy guard, command & sheet',
      (tester) async {
        final localLlm = FakeLlmPort(
          tokens: const ['L’edge ', 'computing ', 'est ', 'local.'],
        );
        final cloudLlm = FakeLlmPort(tokens: const ['Cloud']);
        final deviceState = FakeDeviceStatePort();
        final config = FakeConfigPort(
          initialConfig: const Config(reduceMotion: true),
        );
        final phoneAction = FakePhoneActionPort();

        await tester.pumpWidget(
          buildScope(
            localLlm: localLlm,
            cloudLlm: cloudLlm,
            deviceState: deviceState,
            config: config,
            phoneAction: phoneAction,
          ),
        );
        await tester.pump();

        // Direct allowlisted command without LLM invocation (US-A2).
        await tester.enterText(find.byType(TextField), 'Ouvre WhatsApp');
        await tester.tap(find.byIcon(Symbols.send_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Exécuté'), findsOneWidget);
        expect(localLlm.callCount, equals(0));
        expect(phoneAction.executedCommands, hasLength(1));

        // Sensitive prompt stays strictly local (US-A3).
        await tester.enterText(
          find.byType(TextField),
          'Envoie un mail à alice@example.com',
        );
        await tester.tap(find.byIcon(Symbols.send_rounded));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Gardé en local'),
          100,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        expect(find.text('Gardé en local'), findsOneWidget);
        expect(cloudLlm.callCount, equals(0));
        expect(cloudLlm.bytesReceived, equals(0));

        // Open « Pourquoi local ? » bottom sheet (US-A5).
        await tester.scrollUntilVisible(
          find.text('Pourquoi local ?'),
          100,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.tap(find.text('Pourquoi local ?').first);
        await tester.pumpAndSettle();
        expect(find.text('Trace du routeur'), findsOneWidget);
        expect(find.text('Règle 1 · Confidentialité'), findsAtLeastNWidgets(1));
        expect(find.text('0\u202Fo'), findsOneWidget);
      },
    );

    testWidgets('AssistantScreen cancels streaming generation cleanly (US-A6)',
        (tester) async {
      final localLlm = FakeLlmPort(
        tokens: const ['Un ', 'deux ', 'trois ', 'quatre.'],
        tokenDelay: const Duration(milliseconds: 50),
      );
      final cloudLlm = FakeLlmPort();
      final deviceState = FakeDeviceStatePort();
      final config = FakeConfigPort(
        initialConfig: const Config(reduceMotion: true),
      );

      await tester.pumpWidget(
        buildScope(
          localLlm: localLlm,
          cloudLlm: cloudLlm,
          deviceState: deviceState,
          config: config,
        ),
      );
      await tester.pump();

      await tester.tap(find.text("C'est quoi l'edge ?"));
      await tester.pump(const Duration(milliseconds: 60));

      expect(find.text('Annuler'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('Annuler'), findsNothing);
    });

    testWidgets('VisionScreen classifies locally and shows offline notice',
        (tester) async {
      final deviceState = FakeDeviceStatePort(
        initialState: const DeviceState(
          network: NetworkType.offline,
          thermal: ThermalState.normal,
          freeRamMb: 4096,
        ),
      );
      await tester.pumpWidget(
        buildScope(
          localLlm: FakeLlmPort(),
          cloudLlm: FakeLlmPort(),
          deviceState: deviceState,
          config: FakeConfigPort(
            initialConfig: const Config(reduceMotion: true),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Vision'));
      await tester.pump();

      expect(
        find.text('Hors ligne : classification exécutée sur le téléphone.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Classifier une photo'));
      await tester.pump();
      await tester.pump();

      expect(find.text('ordinateur portable'), findsOneWidget);
      expect(find.text('92\u202F%'), findsOneWidget);
    });

    testWidgets('VisionScreen flags an uncertain label and its alternatives',
        (tester) async {
      await tester.pumpWidget(
        buildScope(
          localLlm: FakeLlmPort(),
          cloudLlm: FakeLlmPort(),
          deviceState: FakeDeviceStatePort(),
          config: FakeConfigPort(
            initialConfig: const Config(reduceMotion: true),
          ),
          localVision: FakeVisionPort(
            defaultLabel: const ImageLabel(
              label: 'tabby',
              confidence: 0.31,
              provenance: Provenance.local,
              latencyMs: 40,
              modelName: 'EfficientNet-Lite0-int8',
              alternatives: [
                ImageLabelCandidate(label: 'tiger cat', confidence: 0.22),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Vision'));
      await tester.pump();
      await tester.tap(find.text('Classifier une photo'));
      await tester.pump();
      await tester.pump();

      expect(find.text('tabby'), findsOneWidget);
      expect(
        find.textContaining('Résultat incertain'),
        findsOneWidget,
      );
      expect(
        find.text('Autres possibilités : tiger cat (22\u202F%)'),
        findsOneWidget,
      );
    });

    testWidgets('SettingsSheet toggles test mode, reduces motion & syncs',
        (tester) async {
      final outbox = FakeOutboxPort();
      final m = Measurement(
        id: UuidV7.generate(now: () => DateTime.utc(2026, 12, 12, 10)),
        useCase: UseCaseType.askQuestion,
        provenance: Provenance.local,
        model: 'Qwen3.5-0.8B',
        quantization: 'Q4_K_M',
        threads: 4,
        firstTokenMs: 100,
        totalMs: 400,
        generatedTokens: 10,
        tokensPerSecond: 25,
        network: NetworkType.wifi,
        thermal: ThermalState.normal,
        routingRule: RoutingRule.defaultLocal,
      );
      outbox.enqueue(m);
      var publishCalls = 0;

      await tester.pumpWidget(
        buildScope(
          localLlm: FakeLlmPort(),
          cloudLlm: FakeLlmPort(),
          deviceState: FakeDeviceStatePort(),
          config: FakeConfigPort(
            initialConfig: const Config(reduceMotion: true),
          ),
          outbox: outbox,
          runPublisher: () async {
            publishCalls++;
            return 1;
          },
        ),
      );
      await tester.pump();

      await tester.tap(find.byTooltip('Ouvrir les réglages').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Réglages'), findsOneWidget);
      expect(find.text("En attente d'envoi : 1"), findsOneWidget);

      await tester.tap(find.text('Mode test (local + cloud)'));
      await tester.pump();
      expect(find.text('Test'), findsAtLeastNWidgets(1));

      await tester.scrollUntilVisible(
        find.text('Synchroniser'),
        120,
        scrollable: find.descendant(
          of: find.byType(SettingsSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Synchroniser'));
      await tester.pumpAndSettle();

      expect(find.text('1 mesure(s) synchronisée(s).'), findsOneWidget);
      // Benchmark runs follow the measurements so the back-office shows them.
      expect(publishCalls, equals(1));
    });

    testWidgets('Hands-free WakeWordPort triggers VoicePipeline & Settings '
        'toggles it cleanly', (tester) async {
      final localLlm = FakeLlmPort(tokens: const ['OK']);
      final cloudLlm = FakeLlmPort(tokens: const ['Cloud']);
      final deviceState = FakeDeviceStatePort();
      final config = FakeConfigPort(
        initialConfig: const Config(
          reduceMotion: true,
          wakeWordEnabled: true,
        ),
      );
      final wakeWord = FakeWakeWordPort();
      final stt = FakeSpeechToTextPort(
        scriptedTranscripts: const [
          Transcript(text: 'Ouvre WhatsApp', isFinal: true),
        ],
      );
      final phoneAction = FakePhoneActionPort();
      addTearDown(wakeWord.dispose);

      await tester.pumpWidget(
        buildScope(
          localLlm: localLlm,
          cloudLlm: cloudLlm,
          deviceState: deviceState,
          config: config,
          stt: stt,
          wakeWord: wakeWord,
          phoneAction: phoneAction,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(wakeWord.isListening, isTrue);
      expect(
        find.text('Mains libres actif · Dites « Hey ENIAD »'),
        findsOneWidget,
      );

      wakeWord.emit(
        WakeEvent(
          timestamp: DateTime.utc(2026, 12, 14, 23, 20),
          keyword: 'Hey ENIAD',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();

      expect(phoneAction.executedCommands, hasLength(1));
      expect(find.text('Exécuté'), findsOneWidget);
      expect(wakeWord.isListening, isTrue);

      await tester.tap(find.byTooltip('Ouvrir les réglages').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.scrollUntilVisible(
        find.text('Écoute mains libres (« Hey ENIAD »)'),
        120,
        scrollable: find.descendant(
          of: find.byType(SettingsSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Écoute mains libres (« Hey ENIAD »)'));
      await tester.pump();
      expect(wakeWord.isListening, isFalse);
      expect(config.config.wakeWordEnabled, isFalse);
    });
  });
}
