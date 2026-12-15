/// Typed, locale-independent user notices produced by controllers.
///
/// Controllers have no `BuildContext`, so they never build user-facing
/// sentences themselves: they emit an [EaFeedback] and widgets resolve it
/// through [EaLocalizations] (`app_fr.arb`).
library;

import 'package:domain/domain.dart';
import 'package:ui/src/l10n/generated/ea_localizations.dart';

/// User notice resolved to localized text by the widget layer.
sealed class EaFeedback {
  /// Creates an [EaFeedback].
  const new();

  /// Returns the localized sentence for this notice.
  String resolve(EaLocalizations l10n);
}

/// A benchmark series finished and recorded [count] measurements.
final class BenchmarkDoneFeedback extends EaFeedback {
  /// Creates a [BenchmarkDoneFeedback].
  const new(this.count);

  /// Number of measurements recorded by the series.
  final int count;

  @override
  String resolve(EaLocalizations l10n) => l10n.benchmarkDone(count);
}

/// Synchronization was postponed (benchmark running, no Wi-Fi, backoff).
final class SyncSkippedFeedback extends EaFeedback {
  /// Creates a [SyncSkippedFeedback].
  const new();

  @override
  String resolve(EaLocalizations l10n) => l10n.feedbackSyncSkipped;
}

/// Some measurements failed to upload and will be retried.
final class SyncFailedFeedback extends EaFeedback {
  /// Creates a [SyncFailedFeedback].
  const new(this.pendingCount);

  /// Number of measurements waiting for a retry.
  final int pendingCount;

  @override
  String resolve(EaLocalizations l10n) =>
      l10n.feedbackSyncFailed(pendingCount);
}

/// [count] measurements were confirmed by the server.
final class SyncDoneFeedback extends EaFeedback {
  /// Creates a [SyncDoneFeedback].
  const new(this.count);

  /// Number of measurements confirmed by the server.
  final int count;

  @override
  String resolve(EaLocalizations l10n) => l10n.feedbackSyncDone(count);
}

/// The CSV export is ready, copied and optionally saved at [savedPath].
final class CsvExportedFeedback extends EaFeedback {
  /// Creates a [CsvExportedFeedback].
  const new({required this.lines, this.savedPath});

  /// Number of non-empty CSV lines (header included).
  final int lines;

  /// File written on the device, when a file exporter is configured.
  final String? savedPath;

  @override
  String resolve(EaLocalizations l10n) {
    final path = savedPath;
    return path == null
        ? l10n.settingsCsvCopied(lines)
        : l10n.settingsCsvSaved(lines, path);
  }
}

/// A typed domain [Failure] shown to the user.
final class FailureFeedback extends EaFeedback {
  /// Creates a [FailureFeedback].
  const new(this.failure);

  /// Failure to describe.
  final Failure failure;

  @override
  String resolve(EaLocalizations l10n) => localizeFailure(l10n, failure);
}

/// Returns a clear, localized and actionable sentence for [failure].
///
/// Validation failures carry a precise French message written for the user
/// (for example "Aucune parole détectée."), so it is kept as is. Every other
/// failure type maps to a stable localized sentence instead of exposing
/// technical details.
String localizeFailure(EaLocalizations l10n, Failure failure) =>
    switch (failure) {
      ValidationFailure(:final message) => message,
      CancelledFailure() => l10n.errorCancelled,
      NetworkFailure() => l10n.errorNetwork,
      ModelNotReadyFailure() => l10n.errorModelNotReady,
      InferenceFailure() => l10n.errorInference,
      UnsupportedCommandFailure() => l10n.errorUnsupportedCommand,
      PermissionFailure() => l10n.errorPermission,
      StorageFailure() => l10n.errorStorage,
      CircuitOpenFailure() => l10n.errorCircuitOpen,
      PrivacyViolationFailure() => l10n.errorPrivacy,
      UnexpectedFailure() => l10n.errorUnexpected,
    };
