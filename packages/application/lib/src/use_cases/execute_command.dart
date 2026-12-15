/// Use case for direct allowlisted phone commands without invoking an LLM.
library;

import 'package:domain/domain.dart';

/// Executes allowlisted device commands directly via [PhoneActionPort] (US-A2).
///
/// Intentionally holds no reference to any [LlmPort].
class ExecuteCommand {
  /// Creates an [ExecuteCommand] use case.
  const new({
    required this._classifier,
    required this._phoneAction,
    this._allowedCommands = const {
      CommandType.openApp,
      CommandType.setAlarm,
      CommandType.openWifiSettings,
    },
  });

  final IntentClassifierPort _classifier;
  final PhoneActionPort _phoneAction;
  final Set<CommandType> _allowedCommands;

  /// Classifies [text] and executes it if it matches an allowlisted command.
  Future<Result<ActionResult>> execute(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const Err(
        ValidationFailure(message: 'La commande est vide.'),
      );
    }

    final intentResult = await _classifier.classify(trimmed);
    if (intentResult case Err<Intent?>(:final failure)) {
      return Err(failure);
    }
    final intent = (intentResult as Success<Intent?>).value;
    return executeIntent(intent, text: trimmed);
  }

  /// Executes an [intent] already produced by the classifier for [text].
  ///
  /// Callers that classify first, to choose between a command and a
  /// question, use this to avoid running the classifier a second time.
  /// The allowlist is enforced exactly as in [execute].
  Future<Result<ActionResult>> executeIntent(
    Intent? intent, {
    required String text,
  }) async {
    final trimmed = text.trim();
    final command = intent?.command;

    if (intent == null ||
        intent.kind != IntentKind.command ||
        command == null) {
      return Err(
        UnsupportedCommandFailure(
          message: 'Commande non reconnue : "$trimmed".',
        ),
      );
    }

    if (!_allowedCommands.contains(command.type)) {
      return Err(
        UnsupportedCommandFailure(
          message: 'Commande non autorisée : ${command.type.name}.',
        ),
      );
    }

    return await _phoneAction.execute(command);
  }
}
