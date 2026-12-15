import 'package:application/application.dart';
import 'package:domain/domain.dart';
import 'package:domain/fakes.dart';
import 'package:test/test.dart';

void main() {
  group('ExecuteCommand', () {
    test('US-A2: executes allowlisted commands directly without an LLM',
        () async {
      final phoneAction = FakePhoneActionPort();
      final useCase = ExecuteCommand(
        classifier: FakeIntentClassifierPort(),
        phoneAction: phoneAction,
      );

      final openRes = await useCase.execute('Ouvre WhatsApp');
      expect(openRes.isSuccess, isTrue);
      expect(openRes.valueOrNull?.commandType, equals(CommandType.openApp));

      final alarmRes = await useCase.execute('Mets une alarme à 7 h');
      expect(alarmRes.isSuccess, isTrue);
      expect(alarmRes.valueOrNull?.commandType, equals(CommandType.setAlarm));

      final wifiRes = await useCase.execute('Ouvre le Wi-Fi');
      expect(wifiRes.isSuccess, isTrue);
      expect(
        wifiRes.valueOrNull?.commandType,
        equals(CommandType.openWifiSettings),
      );

      expect(phoneAction.executedCommands, hasLength(3));
    });

    test('rejects empty text, unknown questions, and non-allowlisted commands',
        () async {
      final phoneAction = FakePhoneActionPort();
      final useCase = ExecuteCommand(
        classifier: FakeIntentClassifierPort(),
        phoneAction: phoneAction,
        allowedCommands: const {CommandType.openApp},
      );

      final empty = await useCase.execute('  ');
      expect(empty.failureOrNull, isA<ValidationFailure>());

      final question = await useCase.execute("C'est quoi l'edge ?");
      expect(question.failureOrNull, isA<UnsupportedCommandFailure>());

      final blocked = await useCase.execute('Ouvre le Wi-Fi');
      expect(blocked.failureOrNull, isA<UnsupportedCommandFailure>());
      expect(phoneAction.executedCommands, isEmpty);
    });

    test('propagates classifier and phone action failures', () async {
      final classifier = FakeIntentClassifierPort(
        forcedFailure: const InferenceFailure(message: 'classifier err'),
      );
      final phoneAction = FakePhoneActionPort();
      final useCase = ExecuteCommand(
        classifier: classifier,
        phoneAction: phoneAction,
      );

      expect(
        (await useCase.execute('Ouvre WhatsApp')).failureOrNull,
        isA<InferenceFailure>(),
      );

      classifier.forcedFailure = null;
      phoneAction.forcedFailure = const PermissionFailure(message: 'denied');
      expect(
        (await useCase.execute('Ouvre WhatsApp')).failureOrNull,
        isA<PermissionFailure>(),
      );
    });

    test('executeIntent reuses the intent without classifying again',
        () async {
      final phoneAction = FakePhoneActionPort();
      final useCase = ExecuteCommand(
        // A second classification would surface this failure.
        classifier: FakeIntentClassifierPort(
          forcedFailure: const InferenceFailure(message: 'reclassified'),
        ),
        phoneAction: phoneAction,
        allowedCommands: const {CommandType.openApp},
      );
      const wifi = Intent(
        kind: IntentKind.command,
        command: Command(
          type: CommandType.openWifiSettings,
          rawText: 'Ouvre le Wi-Fi',
        ),
      );
      const whatsApp = Intent(
        kind: IntentKind.command,
        command: Command(
          type: CommandType.openApp,
          rawText: 'Ouvre WhatsApp',
          parameters: {'appName': 'WhatsApp'},
        ),
      );

      final allowed = await useCase.executeIntent(
        whatsApp,
        text: 'Ouvre WhatsApp',
      );
      expect(allowed.isSuccess, isTrue);

      final blocked = await useCase.executeIntent(wifi, text: 'Ouvre le Wi-Fi');
      expect(blocked.failureOrNull, isA<UnsupportedCommandFailure>());

      final question = await useCase.executeIntent(
        const Intent(kind: IntentKind.question),
        text: "C'est quoi l'edge ?",
      );
      expect(question.failureOrNull, isA<UnsupportedCommandFailure>());
      expect(phoneAction.executedCommands, hasLength(1));
    });
  });
}
