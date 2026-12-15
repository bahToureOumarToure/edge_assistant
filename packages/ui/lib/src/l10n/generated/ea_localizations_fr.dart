// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'ea_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class EaLocalizationsFr extends EaLocalizations {
  EaLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'Edge Assistant';

  @override
  String get tabAssistant => 'Assistant';

  @override
  String get tabVision => 'Vision';

  @override
  String get settingsTitle => 'Réglages';

  @override
  String get settingsOpenTooltip => 'Ouvrir les réglages';

  @override
  String get provenanceLocal => 'Local';

  @override
  String get provenanceCloud => 'Cloud';

  @override
  String get provenanceFallback => 'Repli local';

  @override
  String get privacyProtectedBadge => 'Gardé en local';

  @override
  String get privacyProtectedDetails => 'Données personnelles détectées — aucune donnée envoyée hors du téléphone';

  @override
  String get thermalNormal => 'Normal';

  @override
  String get thermalWarm => 'Tiède';

  @override
  String get thermalHot => 'Chaud';

  @override
  String get networkWifi => 'Wi-Fi';

  @override
  String get networkCellular => '4G';

  @override
  String get networkOffline => 'Hors ligne';

  @override
  String get modeNormal => 'Normal';

  @override
  String get modeTest => 'Test';

  @override
  String statusPendingSync(int count) {
    return '$count en attente';
  }

  @override
  String get statusModelLoading => 'Modèle en chargement… L\'interface reste utilisable.';

  @override
  String get statusModelReady => 'Modèle local prêt';

  @override
  String get statusOfflineNotice => 'Mode hors ligne actif : les requêtes restent en local.';

  @override
  String get orbIdle => 'Appuyez pour parler';

  @override
  String get orbListening => 'J\'écoute…';

  @override
  String get orbGenerating => 'Je réfléchis…';

  @override
  String get orbTestMode => 'Mode test · sphère statique';

  @override
  String get orbError => 'Erreur — appuyez pour réessayer';

  @override
  String get actionSpeak => 'Parler';

  @override
  String get actionCancel => 'Annuler';

  @override
  String get actionSend => 'Envoyer';

  @override
  String get actionClose => 'Fermer';

  @override
  String get actionRetry => 'Réessayer';

  @override
  String get actionClearConversation => 'Effacer la conversation';

  @override
  String get actionWhyLocal => 'Pourquoi local ?';

  @override
  String get actionClassifyPhoto => 'Classifier une photo';

  @override
  String get actionPickGallery => 'Galerie';

  @override
  String get actionSyncNow => 'Synchroniser';

  @override
  String get actionExportCsv => 'Exporter CSV';

  @override
  String get actionRunBenchmark => 'Lancer une série test';

  @override
  String get assistantEmptyTitle => 'Bonjour';

  @override
  String get assistantEmptySubtitle => 'Posez une question ou dictez une commande du téléphone.';

  @override
  String get assistantInputHint => 'Poser une question ou dicter une commande…';

  @override
  String get quickPromptEdge => 'C\'est quoi l\'edge ?';

  @override
  String get quickPromptCommand => 'Ouvre WhatsApp';

  @override
  String get quickPromptPrivacy => 'Mon code pin est 1234';

  @override
  String get commandExecutedLabel => 'Exécuté';

  @override
  String get commandUnsupportedLabel => 'Non reconnue';

  @override
  String get whyLocalSheetTitle => 'Trace du routeur';

  @override
  String get whyLocalDecisiveRule => 'Règle décisive';

  @override
  String get whyLocalEvaluatedRules => 'Règles évaluées';

  @override
  String get whyLocalBytesSent => 'Octets envoyés au cloud';

  @override
  String get whyLocalRulePrivacy => 'Règle 1 · Confidentialité';

  @override
  String get whyLocalRuleTestMode => 'Règle 2 · Mode test';

  @override
  String get whyLocalRuleAvailability => 'Règle 3 · Disponibilité';

  @override
  String get whyLocalRuleThermal => 'Règle 4 · État thermique';

  @override
  String get whyLocalRuleComplexity => 'Règle 5 · Complexité';

  @override
  String get whyLocalRuleDefault => 'Règle 6 · Défaut local';

  @override
  String get metricFirstToken => '1er mot';

  @override
  String get metricThroughput => 'Débit';

  @override
  String get metricTotalLatency => 'Total';

  @override
  String get metricServerDuration => 'Serveur';

  @override
  String get metricTpsUnit => 't/s';

  @override
  String get metricMsUnit => 'ms';

  @override
  String get metricSUnit => 's';

  @override
  String get metricBytesUnit => 'o';

  @override
  String get visionEmptyTitle => 'Classification d\'images';

  @override
  String get visionEmptySubtitle => 'Analysez une image localement en moins de 200 ms ou via le cloud.';

  @override
  String get visionLoadingLabel => 'Classification en cours…';

  @override
  String get visionConfidenceLabel => 'Confiance';

  @override
  String get visionLatencyLabel => 'Latence';

  @override
  String get visionModelLabel => 'Modèle';

  @override
  String get visionOfflineNotice => 'Hors ligne : classification exécutée sur le téléphone.';

  @override
  String get visionPreferCloudLabel => 'Préférer le cloud (comparaison)';

  @override
  String get visionDemoPortNotice => 'Mode démonstration : branchez packages/engine_tflite pour la classification réelle.';

  @override
  String get settingsModeSection => 'Mode de fonctionnement';

  @override
  String get settingsTestModeSwitch => 'Mode test (local + cloud)';

  @override
  String get settingsTestModeSubtitle => 'Fige la sphère et compare local et cloud sur un jeu fixe.';

  @override
  String get settingsEngineSection => 'Paramètres moteur';

  @override
  String settingsThreadsLabel(int count) {
    return 'Threads CPU : $count';
  }

  @override
  String get settingsReduceMotionSwitch => 'Réduire les animations';

  @override
  String get settingsReduceMotionSubtitle => 'Désactive les transitions et rend la sphère statique.';

  @override
  String get settingsWakeWordSwitch => 'Écoute mains libres (« Hey ENIAD »)';

  @override
  String get settingsWakeWordSubtitle => 'Déclenche l\'assistant à la voix sans appuyer sur le bouton.';

  @override
  String get wakeWordListeningHint => 'Mains libres actif · Dites « Hey ENIAD »';

  @override
  String get settingsSyncSection => 'Mesures et synchronisation';

  @override
  String get settingsCloudConfigured => 'Proxy cloud : configuré';

  @override
  String get settingsCloudUnconfigured => 'Proxy cloud : non configuré (config/dev.json)';

  @override
  String settingsPendingCountLabel(int count) {
    return 'En attente d\'envoi : $count';
  }

  @override
  String settingsLastSyncLabel(String time) {
    return 'Dernier envoi : $time';
  }

  @override
  String get settingsLastSyncNever => 'Jamais';

  @override
  String get settingsDemoEnvSection => 'Simulation appareil (faux adaptateurs)';

  @override
  String get settingsNetworkLabel => 'Réseau';

  @override
  String get settingsThermalLabel => 'Thermique';

  @override
  String get settingsThermalHotTitle => 'Téléphone chaud';

  @override
  String get settingsWarmBanner => 'Téléphone tiède : déport cloud privilégié si disponible.';

  @override
  String settingsCsvCopied(int lines) {
    return 'Export CSV prêt ($lines lignes).';
  }

  @override
  String benchmarkDone(int count) {
    return 'Série terminée : $count mesures enregistrées.';
  }

  @override
  String get feedbackSyncSkipped => 'Synchronisation reportée : elle reprendra automatiquement sur Wi-Fi.';

  @override
  String feedbackSyncFailed(int count) {
    return 'Échec réseau : $count mesure(s) en attente de nouvel essai.';
  }

  @override
  String feedbackSyncDone(int count) {
    return '$count mesure(s) synchronisée(s).';
  }

  @override
  String settingsCsvSaved(int lines, String path) {
    return 'Export CSV prêt ($lines lignes), copié et enregistré : $path';
  }

  @override
  String get visionCloudUnavailableNote => 'Comparaison cloud indisponible : la classification s\'exécute sur le téléphone.';

  @override
  String get errorCancelled => 'Action annulée.';

  @override
  String get errorNetwork => 'Cloud injoignable pour le moment. Les réponses restent possibles en local.';

  @override
  String get errorModelNotReady => 'Modèle pas encore prêt. Vérifiez que ses fichiers sont installés sur le téléphone.';

  @override
  String get errorInference => 'Le moteur n\'a pas pu terminer. Réessayez.';

  @override
  String get errorUnsupportedCommand => 'Commande non disponible : cette application est hors liste blanche.';

  @override
  String get errorPermission => 'Autorisation refusée. Activez le micro ou la caméra dans les réglages Android.';

  @override
  String get errorStorage => 'Enregistrement local impossible. Libérez de l\'espace puis réessayez.';

  @override
  String get errorCircuitOpen => 'Cloud momentanément indisponible : exécution locale.';

  @override
  String get errorPrivacy => 'Données personnelles détectées : la requête reste sur le téléphone.';

  @override
  String get errorUnexpected => 'Une erreur inattendue est survenue. Réessayez.';

  @override
  String get visionUncertainNote => 'Résultat incertain : l\'objet ne fait peut-être pas partie des classes connues du modèle.';

  @override
  String visionAlternativesLabel(String labels) {
    return 'Autres possibilités : $labels';
  }
}
