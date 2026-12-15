import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'ea_localizations_fr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of EaLocalizations
/// returned by `EaLocalizations.of(context)`.
///
/// Applications need to include `EaLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/ea_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: EaLocalizations.localizationsDelegates,
///   supportedLocales: EaLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the EaLocalizations.supportedLocales
/// property.
abstract class EaLocalizations {
  EaLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static EaLocalizations of(BuildContext context) {
    return Localizations.of<EaLocalizations>(context, EaLocalizations)!;
  }

  static const LocalizationsDelegate<EaLocalizations> delegate =
      _EaLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('fr')];

  /// No description provided for @appTitle.
  ///
  /// In fr, this message translates to:
  /// **'Edge Assistant'**
  String get appTitle;

  /// No description provided for @tabAssistant.
  ///
  /// In fr, this message translates to:
  /// **'Assistant'**
  String get tabAssistant;

  /// No description provided for @tabVision.
  ///
  /// In fr, this message translates to:
  /// **'Vision'**
  String get tabVision;

  /// No description provided for @settingsTitle.
  ///
  /// In fr, this message translates to:
  /// **'Réglages'**
  String get settingsTitle;

  /// No description provided for @settingsOpenTooltip.
  ///
  /// In fr, this message translates to:
  /// **'Ouvrir les réglages'**
  String get settingsOpenTooltip;

  /// No description provided for @provenanceLocal.
  ///
  /// In fr, this message translates to:
  /// **'Local'**
  String get provenanceLocal;

  /// No description provided for @provenanceCloud.
  ///
  /// In fr, this message translates to:
  /// **'Cloud'**
  String get provenanceCloud;

  /// No description provided for @provenanceFallback.
  ///
  /// In fr, this message translates to:
  /// **'Repli local'**
  String get provenanceFallback;

  /// No description provided for @privacyProtectedBadge.
  ///
  /// In fr, this message translates to:
  /// **'Gardé en local'**
  String get privacyProtectedBadge;

  /// No description provided for @privacyProtectedDetails.
  ///
  /// In fr, this message translates to:
  /// **'Données personnelles détectées — aucune donnée envoyée hors du téléphone'**
  String get privacyProtectedDetails;

  /// No description provided for @thermalNormal.
  ///
  /// In fr, this message translates to:
  /// **'Normal'**
  String get thermalNormal;

  /// No description provided for @thermalWarm.
  ///
  /// In fr, this message translates to:
  /// **'Tiède'**
  String get thermalWarm;

  /// No description provided for @thermalHot.
  ///
  /// In fr, this message translates to:
  /// **'Chaud'**
  String get thermalHot;

  /// No description provided for @networkWifi.
  ///
  /// In fr, this message translates to:
  /// **'Wi-Fi'**
  String get networkWifi;

  /// No description provided for @networkCellular.
  ///
  /// In fr, this message translates to:
  /// **'4G'**
  String get networkCellular;

  /// No description provided for @networkOffline.
  ///
  /// In fr, this message translates to:
  /// **'Hors ligne'**
  String get networkOffline;

  /// No description provided for @modeNormal.
  ///
  /// In fr, this message translates to:
  /// **'Normal'**
  String get modeNormal;

  /// No description provided for @modeTest.
  ///
  /// In fr, this message translates to:
  /// **'Test'**
  String get modeTest;

  /// No description provided for @statusPendingSync.
  ///
  /// In fr, this message translates to:
  /// **'{count} en attente'**
  String statusPendingSync(int count);

  /// No description provided for @statusModelLoading.
  ///
  /// In fr, this message translates to:
  /// **'Modèle en chargement… L\'interface reste utilisable.'**
  String get statusModelLoading;

  /// No description provided for @statusModelReady.
  ///
  /// In fr, this message translates to:
  /// **'Modèle local prêt'**
  String get statusModelReady;

  /// No description provided for @statusOfflineNotice.
  ///
  /// In fr, this message translates to:
  /// **'Mode hors ligne actif : les requêtes restent en local.'**
  String get statusOfflineNotice;

  /// No description provided for @orbIdle.
  ///
  /// In fr, this message translates to:
  /// **'Appuyez pour parler'**
  String get orbIdle;

  /// No description provided for @orbListening.
  ///
  /// In fr, this message translates to:
  /// **'J\'écoute…'**
  String get orbListening;

  /// No description provided for @orbGenerating.
  ///
  /// In fr, this message translates to:
  /// **'Je réfléchis…'**
  String get orbGenerating;

  /// No description provided for @orbTestMode.
  ///
  /// In fr, this message translates to:
  /// **'Mode test · sphère statique'**
  String get orbTestMode;

  /// No description provided for @orbError.
  ///
  /// In fr, this message translates to:
  /// **'Erreur — appuyez pour réessayer'**
  String get orbError;

  /// No description provided for @actionSpeak.
  ///
  /// In fr, this message translates to:
  /// **'Parler'**
  String get actionSpeak;

  /// No description provided for @actionCancel.
  ///
  /// In fr, this message translates to:
  /// **'Annuler'**
  String get actionCancel;

  /// No description provided for @actionSend.
  ///
  /// In fr, this message translates to:
  /// **'Envoyer'**
  String get actionSend;

  /// No description provided for @actionClose.
  ///
  /// In fr, this message translates to:
  /// **'Fermer'**
  String get actionClose;

  /// No description provided for @actionRetry.
  ///
  /// In fr, this message translates to:
  /// **'Réessayer'**
  String get actionRetry;

  /// No description provided for @actionClearConversation.
  ///
  /// In fr, this message translates to:
  /// **'Effacer la conversation'**
  String get actionClearConversation;

  /// No description provided for @actionWhyLocal.
  ///
  /// In fr, this message translates to:
  /// **'Pourquoi local ?'**
  String get actionWhyLocal;

  /// No description provided for @actionClassifyPhoto.
  ///
  /// In fr, this message translates to:
  /// **'Classifier une photo'**
  String get actionClassifyPhoto;

  /// No description provided for @actionPickGallery.
  ///
  /// In fr, this message translates to:
  /// **'Galerie'**
  String get actionPickGallery;

  /// No description provided for @actionSyncNow.
  ///
  /// In fr, this message translates to:
  /// **'Synchroniser'**
  String get actionSyncNow;

  /// No description provided for @actionExportCsv.
  ///
  /// In fr, this message translates to:
  /// **'Exporter CSV'**
  String get actionExportCsv;

  /// No description provided for @actionRunBenchmark.
  ///
  /// In fr, this message translates to:
  /// **'Lancer une série test'**
  String get actionRunBenchmark;

  /// No description provided for @assistantEmptyTitle.
  ///
  /// In fr, this message translates to:
  /// **'Bonjour'**
  String get assistantEmptyTitle;

  /// No description provided for @assistantEmptySubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Posez une question ou dictez une commande du téléphone.'**
  String get assistantEmptySubtitle;

  /// No description provided for @assistantInputHint.
  ///
  /// In fr, this message translates to:
  /// **'Poser une question ou dicter une commande…'**
  String get assistantInputHint;

  /// No description provided for @quickPromptEdge.
  ///
  /// In fr, this message translates to:
  /// **'C\'est quoi l\'edge ?'**
  String get quickPromptEdge;

  /// No description provided for @quickPromptCommand.
  ///
  /// In fr, this message translates to:
  /// **'Ouvre WhatsApp'**
  String get quickPromptCommand;

  /// No description provided for @quickPromptPrivacy.
  ///
  /// In fr, this message translates to:
  /// **'Mon code pin est 1234'**
  String get quickPromptPrivacy;

  /// No description provided for @commandExecutedLabel.
  ///
  /// In fr, this message translates to:
  /// **'Exécuté'**
  String get commandExecutedLabel;

  /// No description provided for @commandUnsupportedLabel.
  ///
  /// In fr, this message translates to:
  /// **'Non reconnue'**
  String get commandUnsupportedLabel;

  /// No description provided for @whyLocalSheetTitle.
  ///
  /// In fr, this message translates to:
  /// **'Trace du routeur'**
  String get whyLocalSheetTitle;

  /// No description provided for @whyLocalDecisiveRule.
  ///
  /// In fr, this message translates to:
  /// **'Règle décisive'**
  String get whyLocalDecisiveRule;

  /// No description provided for @whyLocalEvaluatedRules.
  ///
  /// In fr, this message translates to:
  /// **'Règles évaluées'**
  String get whyLocalEvaluatedRules;

  /// No description provided for @whyLocalBytesSent.
  ///
  /// In fr, this message translates to:
  /// **'Octets envoyés au cloud'**
  String get whyLocalBytesSent;

  /// No description provided for @whyLocalRulePrivacy.
  ///
  /// In fr, this message translates to:
  /// **'Règle 1 · Confidentialité'**
  String get whyLocalRulePrivacy;

  /// No description provided for @whyLocalRuleTestMode.
  ///
  /// In fr, this message translates to:
  /// **'Règle 2 · Mode test'**
  String get whyLocalRuleTestMode;

  /// No description provided for @whyLocalRuleAvailability.
  ///
  /// In fr, this message translates to:
  /// **'Règle 3 · Disponibilité'**
  String get whyLocalRuleAvailability;

  /// No description provided for @whyLocalRuleThermal.
  ///
  /// In fr, this message translates to:
  /// **'Règle 4 · État thermique'**
  String get whyLocalRuleThermal;

  /// No description provided for @whyLocalRuleComplexity.
  ///
  /// In fr, this message translates to:
  /// **'Règle 5 · Complexité'**
  String get whyLocalRuleComplexity;

  /// No description provided for @whyLocalRuleDefault.
  ///
  /// In fr, this message translates to:
  /// **'Règle 6 · Défaut local'**
  String get whyLocalRuleDefault;

  /// No description provided for @metricFirstToken.
  ///
  /// In fr, this message translates to:
  /// **'1er mot'**
  String get metricFirstToken;

  /// No description provided for @metricThroughput.
  ///
  /// In fr, this message translates to:
  /// **'Débit'**
  String get metricThroughput;

  /// No description provided for @metricTotalLatency.
  ///
  /// In fr, this message translates to:
  /// **'Total'**
  String get metricTotalLatency;

  /// No description provided for @metricServerDuration.
  ///
  /// In fr, this message translates to:
  /// **'Serveur'**
  String get metricServerDuration;

  /// No description provided for @metricTpsUnit.
  ///
  /// In fr, this message translates to:
  /// **'t/s'**
  String get metricTpsUnit;

  /// No description provided for @metricMsUnit.
  ///
  /// In fr, this message translates to:
  /// **'ms'**
  String get metricMsUnit;

  /// No description provided for @metricSUnit.
  ///
  /// In fr, this message translates to:
  /// **'s'**
  String get metricSUnit;

  /// No description provided for @metricBytesUnit.
  ///
  /// In fr, this message translates to:
  /// **'o'**
  String get metricBytesUnit;

  /// No description provided for @visionEmptyTitle.
  ///
  /// In fr, this message translates to:
  /// **'Classification d\'images'**
  String get visionEmptyTitle;

  /// No description provided for @visionEmptySubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Analysez une image localement en moins de 200 ms ou via le cloud.'**
  String get visionEmptySubtitle;

  /// No description provided for @visionLoadingLabel.
  ///
  /// In fr, this message translates to:
  /// **'Classification en cours…'**
  String get visionLoadingLabel;

  /// No description provided for @visionConfidenceLabel.
  ///
  /// In fr, this message translates to:
  /// **'Confiance'**
  String get visionConfidenceLabel;

  /// No description provided for @visionLatencyLabel.
  ///
  /// In fr, this message translates to:
  /// **'Latence'**
  String get visionLatencyLabel;

  /// No description provided for @visionModelLabel.
  ///
  /// In fr, this message translates to:
  /// **'Modèle'**
  String get visionModelLabel;

  /// No description provided for @visionOfflineNotice.
  ///
  /// In fr, this message translates to:
  /// **'Hors ligne : classification exécutée sur le téléphone.'**
  String get visionOfflineNotice;

  /// No description provided for @visionPreferCloudLabel.
  ///
  /// In fr, this message translates to:
  /// **'Préférer le cloud (comparaison)'**
  String get visionPreferCloudLabel;

  /// No description provided for @visionDemoPortNotice.
  ///
  /// In fr, this message translates to:
  /// **'Mode démonstration : branchez packages/engine_tflite pour la classification réelle.'**
  String get visionDemoPortNotice;

  /// No description provided for @settingsModeSection.
  ///
  /// In fr, this message translates to:
  /// **'Mode de fonctionnement'**
  String get settingsModeSection;

  /// No description provided for @settingsTestModeSwitch.
  ///
  /// In fr, this message translates to:
  /// **'Mode test (local + cloud)'**
  String get settingsTestModeSwitch;

  /// No description provided for @settingsTestModeSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Fige la sphère et compare local et cloud sur un jeu fixe.'**
  String get settingsTestModeSubtitle;

  /// No description provided for @settingsEngineSection.
  ///
  /// In fr, this message translates to:
  /// **'Paramètres moteur'**
  String get settingsEngineSection;

  /// No description provided for @settingsThreadsLabel.
  ///
  /// In fr, this message translates to:
  /// **'Threads CPU : {count}'**
  String settingsThreadsLabel(int count);

  /// No description provided for @settingsReduceMotionSwitch.
  ///
  /// In fr, this message translates to:
  /// **'Réduire les animations'**
  String get settingsReduceMotionSwitch;

  /// No description provided for @settingsReduceMotionSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Désactive les transitions et rend la sphère statique.'**
  String get settingsReduceMotionSubtitle;

  /// No description provided for @settingsWakeWordSwitch.
  ///
  /// In fr, this message translates to:
  /// **'Écoute mains libres (« Hey ENIAD »)'**
  String get settingsWakeWordSwitch;

  /// No description provided for @settingsWakeWordSubtitle.
  ///
  /// In fr, this message translates to:
  /// **'Déclenche l\'assistant à la voix sans appuyer sur le bouton.'**
  String get settingsWakeWordSubtitle;

  /// No description provided for @wakeWordListeningHint.
  ///
  /// In fr, this message translates to:
  /// **'Mains libres actif · Dites « Hey ENIAD »'**
  String get wakeWordListeningHint;

  /// No description provided for @settingsSyncSection.
  ///
  /// In fr, this message translates to:
  /// **'Mesures et synchronisation'**
  String get settingsSyncSection;

  /// No description provided for @settingsCloudConfigured.
  ///
  /// In fr, this message translates to:
  /// **'Proxy cloud : configuré'**
  String get settingsCloudConfigured;

  /// No description provided for @settingsCloudUnconfigured.
  ///
  /// In fr, this message translates to:
  /// **'Proxy cloud : non configuré (config/dev.json)'**
  String get settingsCloudUnconfigured;

  /// No description provided for @settingsPendingCountLabel.
  ///
  /// In fr, this message translates to:
  /// **'En attente d\'envoi : {count}'**
  String settingsPendingCountLabel(int count);

  /// No description provided for @settingsLastSyncLabel.
  ///
  /// In fr, this message translates to:
  /// **'Dernier envoi : {time}'**
  String settingsLastSyncLabel(String time);

  /// No description provided for @settingsLastSyncNever.
  ///
  /// In fr, this message translates to:
  /// **'Jamais'**
  String get settingsLastSyncNever;

  /// No description provided for @settingsDemoEnvSection.
  ///
  /// In fr, this message translates to:
  /// **'Simulation appareil (faux adaptateurs)'**
  String get settingsDemoEnvSection;

  /// No description provided for @settingsNetworkLabel.
  ///
  /// In fr, this message translates to:
  /// **'Réseau'**
  String get settingsNetworkLabel;

  /// No description provided for @settingsThermalLabel.
  ///
  /// In fr, this message translates to:
  /// **'Thermique'**
  String get settingsThermalLabel;

  /// No description provided for @settingsThermalHotTitle.
  ///
  /// In fr, this message translates to:
  /// **'Téléphone chaud'**
  String get settingsThermalHotTitle;

  /// No description provided for @settingsWarmBanner.
  ///
  /// In fr, this message translates to:
  /// **'Téléphone tiède : déport cloud privilégié si disponible.'**
  String get settingsWarmBanner;

  /// No description provided for @settingsCsvCopied.
  ///
  /// In fr, this message translates to:
  /// **'Export CSV prêt ({lines} lignes).'**
  String settingsCsvCopied(int lines);

  /// No description provided for @benchmarkDone.
  ///
  /// In fr, this message translates to:
  /// **'Série terminée : {count} mesures enregistrées.'**
  String benchmarkDone(int count);

  /// No description provided for @feedbackSyncSkipped.
  ///
  /// In fr, this message translates to:
  /// **'Synchronisation reportée : elle reprendra automatiquement sur Wi-Fi.'**
  String get feedbackSyncSkipped;

  /// No description provided for @feedbackSyncFailed.
  ///
  /// In fr, this message translates to:
  /// **'Échec réseau : {count} mesure(s) en attente de nouvel essai.'**
  String feedbackSyncFailed(int count);

  /// No description provided for @feedbackSyncDone.
  ///
  /// In fr, this message translates to:
  /// **'{count} mesure(s) synchronisée(s).'**
  String feedbackSyncDone(int count);

  /// No description provided for @settingsCsvSaved.
  ///
  /// In fr, this message translates to:
  /// **'Export CSV prêt ({lines} lignes), copié et enregistré : {path}'**
  String settingsCsvSaved(int lines, String path);

  /// No description provided for @visionCloudUnavailableNote.
  ///
  /// In fr, this message translates to:
  /// **'Comparaison cloud indisponible : la classification s'exécute sur le téléphone.'**
  String get visionCloudUnavailableNote;

  /// No description provided for @errorCancelled.
  ///
  /// In fr, this message translates to:
  /// **'Action annulée.'**
  String get errorCancelled;

  /// No description provided for @errorNetwork.
  ///
  /// In fr, this message translates to:
  /// **'Cloud injoignable pour le moment. Les réponses restent possibles en local.'**
  String get errorNetwork;

  /// No description provided for @errorModelNotReady.
  ///
  /// In fr, this message translates to:
  /// **'Modèle pas encore prêt. Vérifiez que ses fichiers sont installés sur le téléphone.'**
  String get errorModelNotReady;

  /// No description provided for @errorInference.
  ///
  /// In fr, this message translates to:
  /// **'Le moteur n'a pas pu terminer. Réessayez.'**
  String get errorInference;

  /// No description provided for @errorUnsupportedCommand.
  ///
  /// In fr, this message translates to:
  /// **'Commande non disponible : cette application est hors liste blanche.'**
  String get errorUnsupportedCommand;

  /// No description provided for @errorPermission.
  ///
  /// In fr, this message translates to:
  /// **'Autorisation refusée. Activez le micro ou la caméra dans les réglages Android.'**
  String get errorPermission;

  /// No description provided for @errorStorage.
  ///
  /// In fr, this message translates to:
  /// **'Enregistrement local impossible. Libérez de l'espace puis réessayez.'**
  String get errorStorage;

  /// No description provided for @errorCircuitOpen.
  ///
  /// In fr, this message translates to:
  /// **'Cloud momentanément indisponible : exécution locale.'**
  String get errorCircuitOpen;

  /// No description provided for @errorPrivacy.
  ///
  /// In fr, this message translates to:
  /// **'Données personnelles détectées : la requête reste sur le téléphone.'**
  String get errorPrivacy;

  /// No description provided for @errorUnexpected.
  ///
  /// In fr, this message translates to:
  /// **'Une erreur inattendue est survenue. Réessayez.'**
  String get errorUnexpected;

  /// No description provided for @visionUncertainNote.
  ///
  /// In fr, this message translates to:
  /// **'Résultat incertain : l'objet ne fait peut-être pas partie des classes connues du modèle.'**
  String get visionUncertainNote;

  /// No description provided for @visionAlternativesLabel.
  ///
  /// In fr, this message translates to:
  /// **'Autres possibilités : {labels}'**
  String visionAlternativesLabel(String labels);
}

class _EaLocalizationsDelegate extends LocalizationsDelegate<EaLocalizations> {
  const _EaLocalizationsDelegate();

  @override
  Future<EaLocalizations> load(Locale locale) {
    return SynchronousFuture<EaLocalizations>(lookupEaLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['fr'].contains(locale.languageCode);

  @override
  bool shouldReload(_EaLocalizationsDelegate old) => false;
}

EaLocalizations lookupEaLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'fr':
      return EaLocalizationsFr();
  }

  throw FlutterError(
    'EaLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
