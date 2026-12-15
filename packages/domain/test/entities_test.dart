import 'dart:typed_data';

import 'package:domain/domain.dart';
import 'package:test/test.dart';

void main() {
  group('Domain entities', () {
    test('DeviceState exposes helpers, copyWith, and value equality', () {
      const online = DeviceState(
        network: NetworkType.wifi,
        thermal: ThermalState.normal,
        freeRamMb: 4096,
      );
      final hot = online.copyWith(
        network: NetworkType.cellular,
        thermal: ThermalState.hot,
        isCloudCircuitOpen: true,
      );
      final offline = online.copyWith(network: NetworkType.offline);

      expect(online.hasNetwork, isTrue);
      expect(online.isWarmOrHot, isFalse);
      expect(hot.hasNetwork, isTrue);
      expect(hot.isWarmOrHot, isTrue);
      expect(hot.isCloudCircuitOpen, isTrue);
      expect(offline.hasNetwork, isFalse);
      expect(online, equals(online.copyWith()));
      expect(online.hashCode, equals(online.copyWith().hashCode));
      expect(online.toString(), contains('NetworkType.wifi'));
    });

    test('Config supports copyWith and value equality', () {
      const cfg = Config();
      final updated = cfg.copyWith(
        llmThreads: 6,
        mode: AppMode.test,
        reduceMotion: true,
      );

      expect(cfg.llmThreads, equals(4));
      expect(updated.llmThreads, equals(6));
      expect(updated.mode, equals(AppMode.test));
      expect(updated.reduceMotion, isTrue);
      expect(cfg, equals(cfg.copyWith()));
      expect(cfg.hashCode, equals(cfg.copyWith().hashCode));
      expect(cfg.toString(), contains('Qwen3.5-0.8B'));
    });

    test('Utterance, Transcript, WakeEvent, Command, ActionResult, Intent', () {
      final id = UuidV7.generate(
        now: () => DateTime.utc(2026, 12, 12, 12),
      );
      final utterance = Utterance(
        id: id,
        text: 'Ouvre WhatsApp',
        timestamp: id.timestamp,
      );
      expect(
        utterance,
        equals(
          Utterance(id: id, text: 'Ouvre WhatsApp', timestamp: id.timestamp),
        ),
      );
      expect(utterance.hashCode, isA<int>());
      expect(utterance.toString(), contains('Ouvre WhatsApp'));

      const transcript = Transcript(text: 'bonjour', isFinal: true);
      expect(
        transcript,
        equals(const Transcript(text: 'bonjour', isFinal: true)),
      );
      expect(transcript.hashCode, isA<int>());
      expect(transcript.toString(), contains('bonjour'));

      final wake = WakeEvent(timestamp: id.timestamp, keyword: 'hey');
      expect(wake, equals(WakeEvent(timestamp: id.timestamp, keyword: 'hey')));
      expect(wake.hashCode, isA<int>());
      expect(wake.toString(), contains('hey'));

      final suffix = String.fromCharCode(112); // 'p' -> avoids const folding
      final cmd1 = Command(
        type: CommandType.openApp,
        rawText: 'ouvre whatsap$suffix',
        parameters: Map<String, String>.of({'appName': 'whatsap$suffix'}),
      );
      final cmd2 = Command(
        type: CommandType.openApp,
        rawText: 'ouvre whatsap$suffix',
        parameters: Map<String, String>.of({'appName': 'whatsap$suffix'}),
      );
      final cmdDifferent = Command(
        type: CommandType.openApp,
        rawText: 'ouvre whatsap$suffix',
        parameters: const {'appName': 'signal'},
      );
      final cmdExtraParam = Command(
        type: CommandType.openApp,
        rawText: 'ouvre whatsap$suffix',
        parameters: const {'appName': 'whatsapp', 'extra': '1'},
      );
      expect(cmd1, equals(cmd2));
      expect(cmd1, isNot(equals(cmdDifferent)));
      expect(cmd1, isNot(equals(cmdExtraParam)));
      expect(cmd1.hashCode, equals(cmd2.hashCode));
      expect(cmd1.toString(), contains('openApp'));

      final okMsg = 'O${String.fromCharCode(75)}';
      final action = ActionResult(
        executed: true,
        userMessage: okMsg,
        commandType: CommandType.openApp,
        durationMs: 10,
      );
      expect(
        action,
        equals(
          ActionResult(
            executed: true,
            userMessage: 'O${String.fromCharCode(75)}',
            commandType: CommandType.openApp,
            durationMs: 10,
          ),
        ),
      );
      expect(action.hashCode, isA<int>());
      expect(action.toString(), contains('durationMs: 10'));

      final intent = Intent(
        kind: IntentKind.command,
        command: cmd1,
        matchedRule: 'open-app',
      );
      expect(
        intent,
        equals(
          Intent(
            kind: IntentKind.command,
            command: cmd2,
            matchedRule: 'open-app',
          ),
        ),
      );
      expect(intent.hashCode, isA<int>());
      expect(intent.toString(), contains('IntentKind.command'));
    });

    test('Prompt, GenerationParams, Token, RouteDecision, Answer, ImageLabel',
        () {
      final sys = 'sy${String.fromCharCode(115)}';
      final prompt = Prompt(
        systemPrompt: sys,
        userMessage: 'user',
        containsSensitiveData: true,
      );
      final prompt2 = Prompt(
        systemPrompt: 'sy${String.fromCharCode(115)}',
        userMessage: 'user',
        containsSensitiveData: true,
      );
      final params = GenerationParams(
        maxTokens: 64,
        contextSize: 2048,
        threads: 4,
        temperature: double.parse('0.0'),
      );
      final params2 = GenerationParams(
        maxTokens: 64,
        contextSize: 2048,
        threads: 4,
        temperature: double.parse('0.0'),
      );
      expect(params.enableThinking, isFalse);
      expect(prompt, equals(prompt2));
      expect(params, equals(params2));
      expect(prompt.hashCode, equals(prompt2.hashCode));
      expect(prompt.toString(), contains('containsSensitiveData: true'));
      expect(prompt.routingRule, isNull);
      expect(
        prompt,
        isNot(
          equals(
            Prompt(
              systemPrompt: prompt.systemPrompt,
              userMessage: prompt.userMessage,
              containsSensitiveData: true,
              routingRule: RoutingRule.testMode,
            ),
          ),
        ),
      );
      expect(params.hashCode, equals(params2.hashCode));
      expect(params.toString(), contains('enableThinking: false'));
      expect(params.repeatPenalty, equals(1.0));
      expect(
        params,
        isNot(
          equals(
            const GenerationParams(
              maxTokens: 64,
              contextSize: 2048,
              threads: 4,
              repeatPenalty: 1.1,
            ),
          ),
        ),
      );

      final tokText = 'bonjou${String.fromCharCode(114)}';
      const provFallback = Provenance.fallback;
      final token = Token(
        text: tokText,
        index: 0,
        isFinal: true,
        provenance: provFallback,
      );
      final token2 = Token(
        text: 'bonjou${String.fromCharCode(114)}',
        index: 0,
        isFinal: true,
        provenance: Provenance.fallback,
      );
      expect(token, equals(token2));
      expect(token.provenance, equals(Provenance.fallback));
      expect(token.hashCode, equals(token2.hashCode));
      expect(token.toString(), contains('bonjour'));

      final decision = RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.defaultLocal,
        reason: 'local',
        evaluatedRules: List<RoutingRule>.of([
          RoutingRule.privacy,
          RoutingRule.defaultLocal,
        ]),
      );
      final decisionSame = RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.defaultLocal,
        reason: 'local',
        evaluatedRules: List<RoutingRule>.of([
          RoutingRule.privacy,
          RoutingRule.defaultLocal,
        ]),
      );
      const decisionDiffLen = RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.defaultLocal,
        reason: 'local',
        evaluatedRules: [RoutingRule.privacy],
      );
      const decisionDiffItem = RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.defaultLocal,
        reason: 'local',
        evaluatedRules: [RoutingRule.privacy, RoutingRule.thermal],
      );
      expect(decision, equals(decisionSame));
      expect(decision, isNot(equals(decisionDiffLen)));
      expect(decision, isNot(equals(decisionDiffItem)));
      expect(decision.hashCode, equals(decisionSame.hashCode));
      expect(decision.toString(), contains('defaultLocal'));

      final answerId = UuidV7.generate();
      final answer = Answer(
        id: answerId,
        text: 'Réponse',
        provenance: Provenance.local,
        routeDecision: decision,
        firstTokenMs: 120,
        totalMs: 400,
        generatedTokens: 4,
        tokensPerSecond: 14.2,
      );
      expect(
        answer,
        equals(
          Answer(
            id: answerId,
            text: 'Réponse',
            provenance: Provenance.local,
            routeDecision: decisionSame,
            firstTokenMs: 120,
            totalMs: 400,
            generatedTokens: 4,
            tokensPerSecond: 14.2,
          ),
        ),
      );
      expect(answer.hashCode, isA<int>());
      expect(answer.toString(), contains('14.2'));

      final imgA = ImageBytes(bytes: Uint8List.fromList([1, 2, 3]));
      final imgB = ImageBytes(bytes: Uint8List.fromList([1, 2, 3]));
      final imgDiffByte = ImageBytes(bytes: Uint8List.fromList([1, 9, 3]));
      final imgDiffLen = ImageBytes(bytes: Uint8List.fromList([1, 2]));
      expect(imgA, equals(imgB));
      expect(imgA, isNot(equals(imgDiffByte)));
      expect(imgA, isNot(equals(imgDiffLen)));
      expect(imgA.hashCode, equals(imgB.hashCode));
      expect(imgA.toString(), contains('length: 3'));

      final labelWord = 'cha${String.fromCharCode(116)}';
      final label = ImageLabel(
        label: labelWord,
        confidence: 0.9,
        provenance: Provenance.local,
        latencyMs: 50,
        modelName: 'EfficientNet-Lite0',
      );
      final label2 = ImageLabel(
        label: 'cha${String.fromCharCode(116)}',
        confidence: 0.9,
        provenance: Provenance.local,
        latencyMs: 50,
        modelName: 'EfficientNet-Lite0',
      );
      final cloudLabel = label.copyWith(
        provenance: Provenance.cloud,
        serverDurationMs: 25,
      );
      expect(label, equals(label2));
      expect(label.hashCode, equals(label2.hashCode));
      expect(cloudLabel.provenance, equals(Provenance.cloud));
      expect(cloudLabel.serverDurationMs, equals(25));
      expect(label.toString(), contains('chat'));
      expect(label.isUncertain, isFalse);
      expect(label.alternatives, isEmpty);
    });

    test('ImageLabel flags low confidence and compares alternatives', () {
      const candidate = ImageLabelCandidate(label: 'chien', confidence: 0.2);
      const label = ImageLabel(
        label: 'chat',
        confidence: 0.3,
        provenance: Provenance.local,
        latencyMs: 40,
        modelName: 'EfficientNet-Lite0',
        alternatives: [candidate],
      );

      expect(label.isUncertain, isTrue);
      expect(
        label.copyWith(confidence: ImageLabel.uncertainConfidenceThreshold)
            .isUncertain,
        isFalse,
      );
      expect(label, equals(label.copyWith()));
      expect(label.hashCode, equals(label.copyWith().hashCode));
      expect(label, isNot(equals(label.copyWith(alternatives: const []))));
      expect(
        candidate,
        equals(const ImageLabelCandidate(label: 'chien', confidence: 0.2)),
      );
      expect(
        candidate.hashCode,
        equals(
          const ImageLabelCandidate(label: 'chien', confidence: 0.2).hashCode,
        ),
      );
      expect(candidate.toString(), contains('chien'));
    });

    test('Measurement JSON roundtrip, OutboxEntry, BenchmarkRun, priority', () {
      final id = UuidV7.generate(now: () => DateTime.utc(2026, 12, 12, 8));
      final runId = UuidV7.generate(now: () => DateTime.utc(2026, 12, 12, 7));

      final measurement = Measurement(
        id: id,
        useCase: UseCaseType.benchmark,
        provenance: Provenance.cloud,
        model: 'Qwen3.5-0.8B',
        quantization: 'F16',
        threads: 4,
        firstTokenMs: 210,
        totalMs: 900,
        generatedTokens: 20,
        tokensPerSecond: 28.9,
        serverDurationMs: 180,
        network: NetworkType.wifi,
        thermal: ThermalState.normal,
        routingRule: RoutingRule.testMode,
        benchmarkRunId: runId,
        bytesSentToCloud: 128,
      );

      final roundtrip = Measurement.fromJson(measurement.toJson());
      expect(roundtrip, equals(measurement));
      expect(roundtrip.hashCode, equals(measurement.hashCode));
      expect(roundtrip.toString(), contains('28.9'));

      final localJson = Measurement(
        id: id,
        useCase: UseCaseType.askQuestion,
        provenance: Provenance.local,
        model: 'Qwen3.5-0.8B',
        quantization: 'Q4_K_M',
        threads: 4,
        firstTokenMs: 100,
        totalMs: 400,
        generatedTokens: 8,
        tokensPerSecond: 20,
        network: NetworkType.wifi,
        thermal: ThermalState.normal,
        routingRule: RoutingRule.defaultLocal,
      ).toJson();
      expect(Measurement.fromJson(localJson).benchmarkRunId, isNull);

      final outbox = OutboxEntry(
        id: id,
        measurement: measurement,
        createdAt: id.timestamp,
      );
      final outbox2 = OutboxEntry(
        id: id,
        measurement: roundtrip,
        createdAt: id.timestamp,
      );
      final retried = outbox.copyWith(
        attemptCount: 1,
        lastError: 'offline',
        nextRetryAt: id.timestamp.add(const Duration(seconds: 30)),
        status: OutboxStatus.pending,
      );
      expect(outbox, equals(outbox2));
      expect(outbox.hashCode, equals(outbox2.hashCode));
      expect(retried.attemptCount, equals(1));
      expect(outbox.toString(), contains('OutboxStatus.pending'));

      final run = BenchmarkRun(
        id: runId,
        startedAt: runId.timestamp,
        status: BenchmarkRunStatus.running,
        totalQuestions: 3,
      );
      final run2 = BenchmarkRun(
        id: runId,
        startedAt: runId.timestamp,
        status: BenchmarkRunStatus.running,
        totalQuestions: 3,
      );
      final done = run.copyWith(
        status: BenchmarkRunStatus.completed,
        completedQuestions: 3,
        completedAt: id.timestamp,
      );
      expect(run, equals(run2));
      expect(run.hashCode, equals(run2.hashCode));
      expect(done.status, equals(BenchmarkRunStatus.completed));
      expect(run.toString(), contains('0/3'));

      expect(
        RoutingPriority.order,
        equals(const [
          RoutingRule.privacy,
          RoutingRule.testMode,
          RoutingRule.availability,
          RoutingRule.thermal,
          RoutingRule.complexity,
          RoutingRule.defaultLocal,
        ]),
      );
    });
  });
}
