import 'package:adapters/adapters.dart';
import 'package:domain/contract_tests.dart';
import 'package:domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  runIntentClassifierPortContractTests(
    group: group,
    test: test,
    createPort: () async => const RuleBasedIntentClassifierAdapter(),
  );

  group('RuleBasedIntentClassifierAdapter details', () {
    const adapter = RuleBasedIntentClassifierAdapter();

    test('distinguishes general questions containing command keywords',
        () async {
      const questions = [
        'Comment fonctionne le Wi-Fi ?',
        "C'est quoi une alarme réseau ?",
        'Explique pourquoi ouvre WhatsApp consomme peu de RAM',
        'Tu peux expliquer le cloud ?',
      ];

      for (final text in questions) {
        final res = await adapter.classify(text);
        final intent = res.valueOrNull;
        expect(intent, isNotNull, reason: 'Failed on: $text');
        expect(intent!.kind, equals(IntentKind.question), reason: text);
        expect(intent.command, isNull);
      }
    });

    test('extracts alarm hours and minutes cleanly in French variations',
        () async {
      final exact =
          (await adapter.classify('Mets un réveil à 07:05')).valueOrNull;
      expect(exact?.command?.type, equals(CommandType.setAlarm));
      expect(exact?.command?.parameters['hour'], equals('7'));
      expect(exact?.command?.parameters['minute'], equals('05'));

      final hoursWord =
          (await adapter.classify('Règle une alarme pour 6 heures 30'))
              .valueOrNull;
      expect(hoursWord?.command?.type, equals(CommandType.setAlarm));
      expect(hoursWord?.command?.parameters['hour'], equals('6'));
      expect(hoursWord?.command?.parameters['minute'], equals('30'));
    });

    test('extracts app names for multiple French launch verbs', () async {
      final chrome =
          (await adapter.classify("Lance l'application Chrome!")).valueOrNull;
      expect(chrome?.command?.type, equals(CommandType.openApp));
      expect(chrome?.command?.parameters['appName'], equals('chrome'));

      final youtube = (await adapter.classify('Démarre YouTube.')).valueOrNull;
      expect(youtube?.command?.type, equals(CommandType.openApp));
      expect(youtube?.command?.parameters['appName'], equals('youtube'));
    });

    test('strips leading French articles & trailing politeness suffixes',
        () async {
      final cases = <String, String>{
        'Ouvre les paramètres': 'parametres',
        'Ouvre la calculatrice': 'calculatrice',
        "Ouvre l'horloge": 'horloge',
        "Ouvre WhatsApp s'il te plaît": 'whatsapp',
        'Lance mon mail svp': 'mail',
      };
      for (final entry in cases.entries) {
        final intent = (await adapter.classify(entry.key)).valueOrNull;
        expect(
          intent?.command?.type,
          equals(CommandType.openApp),
          reason: entry.key,
        );
        expect(
          intent?.command?.parameters['appName'],
          equals(entry.value),
          reason: entry.key,
        );
      }
    });

    test('understands English commands, polite wrappers & suffixes', () async {
      final cases = <String, String>{
        'Open WhatsApp': 'whatsapp',
        'Launch Chrome please': 'chrome',
        'Could you please open YouTube for me now?': 'youtube',
        "Hey ENIAD, est-ce que tu peux ouvrir WhatsApp s'il te plaît ?":
            'whatsapp',
        'Bonjour tu peux lancer le chrono sur mon téléphone vite fait':
            'chrono',
        'Va dans mes messages': 'messages',
        'Prends une photo': 'camera',
        'Lancer le chronomètre': 'chronometre',
        'Mets le minuteur': 'chrono',
      };

      for (final entry in cases.entries) {
        final intent = (await adapter.classify(entry.key)).valueOrNull;
        expect(
          intent?.command?.type,
          equals(CommandType.openApp),
          reason: entry.key,
        );
        expect(
          intent?.command?.parameters['appName'],
          equals(entry.value),
          reason: entry.key,
        );
      }

      final enWifi =
          (await adapter.classify('Can you open wifi settings?')).valueOrNull;
      expect(enWifi?.command?.type, equals(CommandType.openWifiSettings));

      final frQuestion =
          (await adapter.classify('Tu peux expliquer le cloud ?')).valueOrNull;
      expect(frQuestion?.kind, equals(IntentKind.question));

      final enQuestion =
          (await adapter.classify('What is edge computing?')).valueOrNull;
      expect(enQuestion?.kind, equals(IntentKind.question));
    });

    test('parses spoken French/English alarm words and am/pm times', () async {
      final spokenFr =
          (await adapter.classify('Mets une alarme à sept heures trente'))
              .valueOrNull;
      expect(spokenFr?.command?.type, equals(CommandType.setAlarm));
      expect(spokenFr?.command?.parameters['hour'], equals('7'));
      expect(spokenFr?.command?.parameters['minute'], equals('30'));

      final halfPast =
          (await adapter.classify('Réveil à huit heures et demie')).valueOrNull;
      expect(halfPast?.command?.type, equals(CommandType.setAlarm));
      expect(halfPast?.command?.parameters['hour'], equals('8'));
      expect(halfPast?.command?.parameters['minute'], equals('30'));

      final noon = (await adapter.classify('Alarme à midi')).valueOrNull;
      expect(noon?.command?.type, equals(CommandType.setAlarm));
      expect(noon?.command?.parameters['hour'], equals('12'));
      expect(noon?.command?.parameters['minute'], equals('00'));

      final enAm =
          (await adapter.classify('Set alarm for 7:30 am')).valueOrNull;
      expect(enAm?.command?.type, equals(CommandType.setAlarm));
      expect(enAm?.command?.parameters['hour'], equals('7'));
      expect(enAm?.command?.parameters['minute'], equals('30'));

      final enPm =
          (await adapter.classify('Set an alarm for 8 pm')).valueOrNull;
      expect(enPm?.command?.type, equals(CommandType.setAlarm));
      expect(enPm?.command?.parameters['hour'], equals('20'));
      expect(enPm?.command?.parameters['minute'], equals('00'));

      final spokenEn =
          (await adapter.classify('Wake me up at six fifteen')).valueOrNull;
      expect(spokenEn?.command?.type, equals(CommandType.setAlarm));
      expect(spokenEn?.command?.parameters['hour'], equals('6'));
      expect(spokenEn?.command?.parameters['minute'], equals('15'));
    });

    test('weak verbs only yield a command for allowlisted app names',
        () async {
      const questions = [
        'Montre-moi comment faire une pâte à crêpes',
        'Affiche la recette du gâteau au chocolat',
        'Show me how photosynthesis works',
        'Run a quick summary of the news',
      ];
      for (final text in questions) {
        final intent = (await adapter.classify(text)).valueOrNull;
        expect(intent?.kind, equals(IntentKind.question), reason: text);
        expect(intent?.command, isNull, reason: text);
      }

      final shown = (await adapter.classify('Affiche YouTube')).valueOrNull;
      expect(shown?.command?.type, equals(CommandType.openApp));
      expect(shown?.command?.parameters['appName'], equals('youtube'));
    });

    test('strong verbs keep unknown short app names as refusable commands',
        () async {
      final unknown = (await adapter.classify('Ouvre Instagram')).valueOrNull;
      expect(unknown?.command?.type, equals(CommandType.openApp));
      expect(unknown?.command?.parameters['appName'], equals('instagram'));

      final search = (await adapter.classify(
        'Lance une recherche sur les volcans actifs',
      )).valueOrNull;
      expect(search?.kind, equals(IntentKind.question));
    });
  });
}
