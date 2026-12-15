import 'dart:async';

import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:test/test.dart';

void main() {
  group('SentenceSplitter', () {
    test('splits sentences while preserving decimals like 5.7 across chunks',
        () {
      final splitter = SentenceSplitter();

      expect(splitter.addChunk('Vitesse : 5'), isEmpty);
      expect(splitter.addChunk('.'), isEmpty);
      expect(splitter.addChunk('7 t/s. Deuxième'), equals(['Vitesse : 5.7 t/s.']));
      expect(splitter.addChunk(' phrase ! '), equals(['Deuxième phrase !']));
      expect(splitter.addChunk('Fin'), isEmpty);
      expect(splitter.flush(), equals('Fin'));
      expect(splitter.flush(), isNull);
    });

    test('keeps a list number with its item', () {
      final splitter = SentenceSplitter();

      expect(splitter.addChunk('Deux points :\n1'), equals(['Deux points :']));
      expect(splitter.addChunk('.'), isEmpty);
      expect(
        splitter.addChunk(' Rapide. 2. Fiable.'),
        equals(['1. Rapide.', '2. Fiable.']),
      );
      expect(
        splitter.addChunk('Il en a 12. Fin.'),
        equals(['Il en a 12.', 'Fin.']),
      );
    });
  });

  group('SpeechTextSanitizer', () {
    test('removes markdown, list markers and links', () {
      expect(
        SpeechTextSanitizer.sanitize('## Les avantages'),
        equals('Les avantages'),
      );
      expect(
        SpeechTextSanitizer.sanitize('**Le TCP** est fiable.'),
        equals('Le TCP est fiable.'),
      );
      expect(
        SpeechTextSanitizer.sanitize('- Rapide et léger.'),
        equals('Rapide et léger.'),
      );
      expect(
        SpeechTextSanitizer.sanitize('1. Premier point.'),
        equals('Premier point.'),
      );
      expect(
        SpeechTextSanitizer.sanitize('Voir [la doc](https://x.y).'),
        equals('Voir la doc.'),
      );
      expect(SpeechTextSanitizer.sanitize('| A | B |'), equals('A, B'));
      expect(
        SpeechTextSanitizer.sanitize('`ls` liste les fichiers.'),
        equals('ls liste les fichiers.'),
      );
    });

    test('keeps plain text and numbers untouched', () {
      expect(
        SpeechTextSanitizer.sanitize('Il fait 25 degrés.'),
        equals('Il fait 25 degrés.'),
      );
      expect(SpeechTextSanitizer.sanitize('42.'), equals('42.'));
      expect(
        SpeechTextSanitizer.sanitize('La variable mon_nom est utile.'),
        equals('La variable mon_nom est utile.'),
      );
    });

    test('returns an empty string for markup-only sentences', () {
      expect(SpeechTextSanitizer.sanitize('---'), isEmpty);
      expect(SpeechTextSanitizer.sanitize('**'), isEmpty);
    });
  });

  group('VoicePipeline', () {
    test('US-A2: routes voice command directly without invoking LLM', () async {
      final stt = FakeSpeechToTextPort(
        scriptedTranscripts: const [
          Transcript(text: 'Ouvre', isFinal: false),
          Transcript(text: 'Ouvre WhatsApp', isFinal: true),
        ],
      );
      final classifier = FakeIntentClassifierPort();
      final phoneAction = FakePhoneActionPort();
      final localLlm = FakeLlmPort();
      final tts = FakeTextToSpeechPort();
      final configPort = FakeConfigPort();
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );

      final pipeline = VoicePipeline(
        speechToText: stt,
        intentClassifier: classifier,
        executeCommand: ExecuteCommand(
          classifier: classifier,
          phoneAction: phoneAction,
        ),
        askQuestion: AskQuestion(
          localLlm: localLlm,
          router: router,
          configPort: configPort,
        ),
        textToSpeech: tts,
      );

      final events = await pipeline.run().toList();
      expect(events.whereType<VoiceTranscriptUpdated>(), hasLength(2));
      expect(events.whereType<VoiceCommandExecuted>(), hasLength(1));
      expect(localLlm.callCount, equals(0));
      expect(phoneAction.executedCommands, hasLength(1));
      expect(tts.spokenSentences, equals(['Ouverture de whatsapp.']));
      expect(stt.stopCount, equals(1));
    });

    test('US-A1: streams question answer and speaks sentence by sentence',
        () async {
      final stt = FakeSpeechToTextPort(
        scriptedTranscripts: const [
          Transcript(text: "C'est quoi l'edge ?", isFinal: true),
        ],
      );
      final classifier = FakeIntentClassifierPort();
      final localLlm = FakeLlmPort(
        tokens: const ['Première ', 'phrase. ', 'Deuxième ', 'phrase !'],
      );
      final tts = FakeTextToSpeechPort();
      final configPort = FakeConfigPort();
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );

      final pipeline = VoicePipeline(
        speechToText: stt,
        intentClassifier: classifier,
        executeCommand: ExecuteCommand(
          classifier: classifier,
          phoneAction: FakePhoneActionPort(),
        ),
        askQuestion: AskQuestion(
          localLlm: localLlm,
          router: router,
          configPort: configPort,
        ),
        textToSpeech: tts,
      );

      final events = await pipeline.run().toList();
      expect(events.whereType<VoiceQuestionStarted>(), hasLength(1));
      expect(events.whereType<VoiceAnswerToken>(), hasLength(4));
      expect(events.whereType<VoiceQuestionFinished>(), hasLength(1));
      expect(
        tts.spokenSentences,
        equals(['Première phrase.', 'Deuxième phrase !']),
      );
    });

    test('speaks answers without markdown symbols', () async {
      final stt = FakeSpeechToTextPort(
        scriptedTranscripts: const [
          Transcript(text: 'Avantages du edge ?', isFinal: true),
        ],
      );
      final classifier = FakeIntentClassifierPort();
      final localLlm = FakeLlmPort(
        tokens: const ['## Avantages\n', '**Rapide**. ', '---\n', 'Fin.'],
      );
      final tts = FakeTextToSpeechPort();
      final configPort = FakeConfigPort();
      final pipeline = VoicePipeline(
        speechToText: stt,
        intentClassifier: classifier,
        executeCommand: ExecuteCommand(
          classifier: classifier,
          phoneAction: FakePhoneActionPort(),
        ),
        askQuestion: AskQuestion(
          localLlm: localLlm,
          router: RequestRouter(
            privacyPolicy: const PrivacyPolicy(),
            configPort: configPort,
            deviceStatePort: FakeDeviceStatePort(),
          ),
          configPort: configPort,
        ),
        textToSpeech: tts,
      );

      final events = await pipeline.run().toList();

      expect(
        tts.spokenSentences,
        equals(['Avantages', 'Rapide.', 'Fin.']),
      );
      expect(
        events.whereType<VoiceSentenceSpoken>().map((e) => e.sentence),
        equals(['Avantages', 'Rapide.', 'Fin.']),
      );
    });

    test('TTS playback never blocks the LLM token stream', () async {
      final gate = Completer<void>();
      final tts = _GatedTextToSpeechPort(gate.future);
      final configPort = FakeConfigPort();
      final classifier = FakeIntentClassifierPort();
      final pipeline = VoicePipeline(
        speechToText: FakeSpeechToTextPort(
          scriptedTranscripts: const [
            Transcript(text: "C'est quoi l'edge ?", isFinal: true),
          ],
        ),
        intentClassifier: classifier,
        executeCommand: ExecuteCommand(
          classifier: classifier,
          phoneAction: FakePhoneActionPort(),
        ),
        askQuestion: AskQuestion(
          localLlm: FakeLlmPort(tokens: const ['Un. ', 'Deux. ', 'Trois.']),
          router: RequestRouter(
            privacyPolicy: const PrivacyPolicy(),
            configPort: configPort,
            deviceStatePort: FakeDeviceStatePort(),
          ),
          configPort: configPort,
        ),
        textToSpeech: tts,
      );

      final events = <VoicePipelineEvent>[];
      final done = pipeline.run().forEach(events.add);
      await pumpEventQueue();

      expect(events.whereType<VoiceAnswerToken>(), hasLength(3));
      expect(events.whereType<VoiceQuestionFinished>(), isEmpty);

      gate.complete();
      await done;

      expect(tts.spokenSentences, equals(['Un.', 'Deux.', 'Trois.']));
      expect(events.whereType<VoiceSentenceSpoken>(), hasLength(3));
      expect(events.last, isA<VoiceQuestionFinished>());
    });

    test('US-A6: cancel stops STT, LLM generation, and TTS playback', () async {
      final stt = FakeSpeechToTextPort(
        scriptedTranscripts: const [
          Transcript(text: 'Explique ?', isFinal: true),
        ],
      );
      final classifier = FakeIntentClassifierPort();
      final localLlm = FakeLlmPort(
        tokens: const ['Un.', ' Deux.', ' Trois.'],
        tokenDelay: const Duration(milliseconds: 20),
      );
      final tts = FakeTextToSpeechPort();
      final configPort = FakeConfigPort();
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );

      final pipeline = VoicePipeline(
        speechToText: stt,
        intentClassifier: classifier,
        executeCommand: ExecuteCommand(
          classifier: classifier,
          phoneAction: FakePhoneActionPort(),
        ),
        askQuestion: AskQuestion(
          localLlm: localLlm,
          router: router,
          configPort: configPort,
        ),
        textToSpeech: tts,
      );

      final token = CancelToken();
      final events = <VoicePipelineEvent>[];
      await for (final event in pipeline.run(cancelToken: token)) {
        events.add(event);
        if (event is VoiceAnswerToken) {
          await pipeline.cancel(token);
        }
      }

      expect(events.whereType<VoicePipelineCancelled>(), hasLength(1));
      expect(events.whereType<VoiceQuestionFinished>(), isEmpty);
      expect(tts.stopCount, equals(1));
      expect(stt.stopCount, greaterThanOrEqualTo(1));
    });

    test(
      'emits failures on STT error, empty transcript, and classifier error',
      () async {
      final stt = FakeSpeechToTextPort(
        forcedFailure: const PermissionFailure(message: 'mic denied'),
      );
      final classifier = FakeIntentClassifierPort();
      final configPort = FakeConfigPort();
      final router = RequestRouter(
        privacyPolicy: const PrivacyPolicy(),
        configPort: configPort,
        deviceStatePort: FakeDeviceStatePort(),
      );

      final pipeline = VoicePipeline(
        speechToText: stt,
        intentClassifier: classifier,
        executeCommand: ExecuteCommand(
          classifier: classifier,
          phoneAction: FakePhoneActionPort(),
        ),
        askQuestion: AskQuestion(
          localLlm: FakeLlmPort(),
          router: router,
          configPort: configPort,
        ),
        textToSpeech: FakeTextToSpeechPort(),
      );

      final sttFail = await pipeline.run().toList();
      expect(
        (sttFail.single as VoicePipelineFailed).failure,
        isA<PermissionFailure>(),
      );

      stt
        ..forcedFailure = null
        ..scriptedTranscripts = const [Transcript(text: '   ', isFinal: true)];
      final emptyFail = await pipeline.run().toList();
      expect(
        (emptyFail.last as VoicePipelineFailed).failure,
        isA<ValidationFailure>(),
      );

      stt.scriptedTranscripts = const [
        Transcript(text: 'bonjour', isFinal: true),
      ];
      classifier.forcedFailure = const InferenceFailure(message: 'clf err');
      final clfFail = await pipeline.run().toList();
      expect(
        (clfFail.last as VoicePipelineFailed).failure,
        isA<InferenceFailure>(),
      );
    });
  });
}

/// TTS fake whose playback stays pending until [_gate] completes.
class _GatedTextToSpeechPort implements TextToSpeechPort {
  new(this._gate);

  final Future<void> _gate;

  /// Sentences whose playback completed, in order.
  final List<String> spokenSentences = [];

  @override
  Future<Result<void>> speak(String sentence) async {
    await _gate;
    spokenSentences.add(sentence);
    return const Success(null);
  }

  @override
  Future<Result<void>> stop() async => const Success(null);
}
