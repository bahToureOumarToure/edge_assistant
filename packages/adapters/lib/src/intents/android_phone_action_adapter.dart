/// Android Intent adapter implementing allowlisted [PhoneActionPort] actions.
library;

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:domain/domain.dart';
import 'package:flutter/services.dart';

/// Abstraction over platform Android Intent dispatching for testability.
abstract interface class AndroidIntentLauncher {
  /// Dispatches an Android Intent with explicit [action], target [package],
  /// optional [category], [arguments], and [flags].
  Future<void> launch({
    required String action,
    String? package,
    String? category,
    Map<String, dynamic>? arguments,
    List<int>? flags,
  });
}

/// Production [AndroidIntentLauncher] backed by `android_intent_plus`.
class DefaultAndroidIntentLauncher implements AndroidIntentLauncher {
  /// Creates a [DefaultAndroidIntentLauncher].
  const new();

  @override
  Future<void> launch({
    required String action,
    String? package,
    String? category,
    Map<String, dynamic>? arguments,
    List<int>? flags,
  }) {
    final intent = AndroidIntent(
      action: action,
      package: package,
      category: category,
      arguments: arguments,
      flags: flags,
    );
    return intent.launch();
  }
}

/// Executes strictly allowlisted device commands via Android Intents (US-A2).
class AndroidPhoneActionAdapter implements PhoneActionPort {
  /// Creates an [AndroidPhoneActionAdapter].
  new({
    AndroidIntentLauncher? launcher,
    Map<String, String>? allowedApps,
  }) : _launcher = launcher ?? const DefaultAndroidIntentLauncher(),
       _allowedApps = Map<String, String>.unmodifiable(
         allowedApps ?? defaultAllowedApps,
       );

  /// Action marker used when launching the camera app via explicit intent.
  static const String cameraAction = PhoneAppCatalog.cameraIntentAction;

  /// Default allowlist mapping normalized & phonetic aliases to Android
  /// package IDs (see [PhoneAppCatalog.defaultAliases]).
  static const Map<String, String> defaultAllowedApps =
      PhoneAppCatalog.defaultAliases;


  final AndroidIntentLauncher _launcher;
  final Map<String, String> _allowedApps;

  @override
  Future<Result<ActionResult>> execute(Command command) async {
    final sw = Stopwatch()..start();
    try {
      final message = switch (command.type) {
        CommandType.openApp => await _openApp(command),
        CommandType.setAlarm => await _setAlarm(command),
        CommandType.openWifiSettings => await _openWifiSettings(),
      };
      sw.stop();

      return message.fold<Result<ActionResult>>(
        onSuccess: (userMsg) => Success(
          ActionResult(
            executed: true,
            userMessage: userMsg,
            commandType: command.type,
            durationMs: sw.elapsedMilliseconds,
          ),
        ),
        onFailure: Err.new,
      );
    } on PlatformException catch (error) {
      return Err(_mapPlatformError(error));
    } on Object catch (error) {
      return Err(
        InferenceFailure(
          message: "Impossible d'exécuter l'action demandée.",
          cause: error,
        ),
      );
    }
  }

  Future<Result<String>> _openApp(Command command) async {
    final rawApp = (command.parameters['appName'] ?? '').trim();
    if (rawApp.isEmpty) {
      return const Err(
        ValidationFailure(message: "Nom d'application manquant."),
      );
    }

    final packageName = PhoneAppCatalog(aliases: _allowedApps).resolve(rawApp);
    if (packageName == null) {
      return Err(
        UnsupportedCommandFailure(
          message: 'Application hors liste blanche ou inconnue : $rawApp.',
        ),
      );
    }

    if (packageName == cameraAction) {
      await _launcher.launch(
        action: cameraAction,
        flags: const [Flag.FLAG_ACTIVITY_NEW_TASK],
      );
    } else {
      await _launcher.launch(
        action: 'android.intent.action.MAIN',
        package: packageName,
        category: 'android.intent.category.LAUNCHER',
        flags: const [Flag.FLAG_ACTIVITY_NEW_TASK],
      );
    }

    return Success('Ouverture de $rawApp.');
  }

  Future<Result<String>> _setAlarm(Command command) async {
    final hour = int.tryParse(command.parameters['hour'] ?? '');
    final minuteStr = command.parameters['minute'];
    final minute = minuteStr == null ? 0 : int.tryParse(minuteStr);

    if (hour == null || hour < 0 || hour > 23) {
      return const Err(
        ValidationFailure(message: "Heure d'alarme invalide (0-23 attendu)."),
      );
    }
    if (minute == null || minute < 0 || minute > 59) {
      return const Err(
        ValidationFailure(
          message: "Minutes d'alarme invalides (0-59 attendu).",
        ),
      );
    }

    final label = command.parameters['label']?.trim();
    final args = <String, dynamic>{
      'android.intent.extra.alarm.HOUR': hour,
      'android.intent.extra.alarm.MINUTES': minute,
      'android.intent.extra.alarm.SKIP_UI': false,
      if (label != null && label.isNotEmpty)
        'android.intent.extra.alarm.MESSAGE': label,
    };

    await _launcher.launch(
      action: 'android.intent.action.SET_ALARM',
      arguments: args,
      flags: const [Flag.FLAG_ACTIVITY_NEW_TASK],
    );

    final formattedMin = minute.toString().padLeft(2, '0');
    return Success('Alarme configurée pour $hour h $formattedMin.');
  }

  Future<Result<String>> _openWifiSettings() async {
    try {
      await _launcher.launch(
        action: 'android.settings.panel.action.WIFI',
        flags: const [Flag.FLAG_ACTIVITY_NEW_TASK],
      );
    } on PlatformException {
      // Fallback for API 28 (Galaxy S8) without Settings.Panel.
      await _launcher.launch(
        action: 'android.settings.WIFI_SETTINGS',
        flags: const [Flag.FLAG_ACTIVITY_NEW_TASK],
      );
    }
    return const Success('Ouverture du panneau Wi-Fi.');
  }

  Failure _mapPlatformError(PlatformException error) {
    final code = error.code.toUpperCase();
    final msg = error.message ?? error.code;
    if (code.contains('PERMISSION')) {
      return PermissionFailure(message: msg, cause: error);
    }
    if (code.contains('NOT_FOUND') || code.contains('UNABLE')) {
      return UnsupportedCommandFailure(message: msg, cause: error);
    }
    return InferenceFailure(message: msg, cause: error);
  }
}
