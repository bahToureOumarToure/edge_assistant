import 'package:domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/src/l10n/generated/ea_localizations_fr.dart';
import 'package:ui/ui.dart';

void main() {
  final l10n = EaLocalizationsFr();

  group('EaFeedback', () {
    test('resolves controller notices through app_fr.arb', () {
      expect(
        const BenchmarkDoneFeedback(6).resolve(l10n),
        equals('Série terminée : 6 mesures enregistrées.'),
      );
      expect(
        const SyncDoneFeedback(1).resolve(l10n),
        equals('1 mesure(s) synchronisée(s).'),
      );
      expect(
        const SyncFailedFeedback(3).resolve(l10n),
        contains('3 mesure(s)'),
      );
      expect(const SyncSkippedFeedback().resolve(l10n), isNotEmpty);
      expect(
        const CsvExportedFeedback(lines: 4).resolve(l10n),
        equals('Export CSV prêt (4 lignes).'),
      );
      expect(
        const CsvExportedFeedback(lines: 4, savedPath: '/x/m.csv')
            .resolve(l10n),
        contains('/x/m.csv'),
      );
    });

    test('localizes every failure type without technical details', () {
      const failures = <Failure>[
        CancelledFailure(),
        NetworkFailure(message: 'socket closed'),
        ModelNotReadyFailure(message: '/data/model.gguf'),
        InferenceFailure(message: 'ggml abort'),
        UnsupportedCommandFailure(message: 'instagram'),
        PermissionFailure(message: 'RECORD_AUDIO'),
        StorageFailure(message: 'SQLITE_FULL'),
        CircuitOpenFailure(),
        PrivacyViolationFailure(message: 'pii'),
        UnexpectedFailure(message: 'boom'),
      ];
      for (final failure in failures) {
        final text = FailureFeedback(failure).resolve(l10n);
        expect(text, isNotEmpty, reason: '$failure');
        expect(text, isNot(contains(failure.message)), reason: '$failure');
      }
      expect(
        localizeFailure(l10n, const UnsupportedCommandFailure(message: 'x')),
        contains('hors liste blanche'),
      );
    });

    test('keeps user-facing validation messages verbatim', () {
      expect(
        localizeFailure(
          l10n,
          const ValidationFailure(message: 'Aucune parole détectée.'),
        ),
        equals('Aucune parole détectée.'),
      );
    });
  });
}
