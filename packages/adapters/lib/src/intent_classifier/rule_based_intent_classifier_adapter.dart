/// Deterministic bilingual (FR/EN) rule-based classifier separating phone
/// commands from general LLM questions (`IntentClassifierPort`).
library;

import 'package:domain/domain.dart';

/// Offline deterministic [IntentClassifierPort] running before any LLM call.
class RuleBasedIntentClassifierAdapter implements IntentClassifierPort {
  /// Creates a [RuleBasedIntentClassifierAdapter].
  ///
  /// [catalog] is the same allowlist the phone action adapter enforces, so
  /// "is this a command?" and "may this command run?" never disagree.
  const new({PhoneAppCatalog catalog = const PhoneAppCatalog()})
    : _catalog = catalog;

  final PhoneAppCatalog _catalog;

  static final RegExp _multiSpace = RegExp(r'\s+');
  static final RegExp _trailingPunct = RegExp(r'[.!?]+$');
  static final RegExp _wakeOrGreetingPrefix = RegExp(
    '^(?:hey eniad|ok eniad|okay eniad|salut eniad|bonjour eniad|eniad|'
    'hey edge|ok edge|ok assistant|hey assistant|'
    'bonjour|salut|coucou|hello|hi|hey|allo|dis moi|dis|ecoute|'
    's il te plait|s il vous plait|stp|svp|please|pls|'
    r'euh|ben|bah|bon|alors|maintenant|attends|voila)\b\s*',
  );
  static final RegExp _politeCommandWrapper = RegExp(
    r'^(?:est ce que\s+)?'
    '(?:tu peux|vous pouvez|peux tu|pouvez vous|pourrais tu|pourriez vous|'
    'peut tu|j aimerais que tu|je veux bien que tu|je veux|je voudrais|'
    'je souhaite|j ai besoin de|tu vas|fais moi|laisse moi|'
    'can you|could you|would you|will you|i want to|i would like to|'
    r'i need to|let s|lets|go ahead and)\s+'
    r'(?:me\s+|m\s+)?',
  );
  static final RegExp _leadingArticlePattern = RegExp(
    '^(?:le|la|les|l|du|de la|des|mon|ma|mes|ton|ta|un|une|the|my|a|an|'
    r'sur|dans|vers|to|for)\s+',
  );
  static final RegExp _leadingAppNounPattern = RegExp(
    r'^(?:l\s+application|l\s+appli|application|appli|app)\s+',
  );
  static final RegExp _trailingNoiseSuffix = RegExp(
    r'\s+(?:s il te plait|s il vous plait|stp|svp|merci|merci beaucoup|'
    'please|pls|thanks|thank you|maintenant|tout de suite|vite fait|vite|'
    'rapidement|now|right now|pour moi|for me|sur mon telephone|'
    'sur le telephone|sur mon tel|sur le tel|on my phone|on phone|'
    r'l application|l appli|application|appli|app)$',
  );
  static final RegExp _openAppPattern = RegExp(
    '^(ouvre|ouvres|ouvrir|lance|lances|lancer|demarre|demarres|demarrer|'
    'execute|executes|executer|affiche|affiches|afficher|montre|montres|'
    'montrer|va sur|va dans|aller sur|aller dans|accede a|acceder a|passe sur|'
    'bascule sur|basculer sur|open|launch|start|run|show|go to|switch to|'
    r'take me to|pull up|bring up)\s+(.+)$',
  );

  /// Verbs that unambiguously ask to launch something. Weaker verbs such as
  /// "montre", "affiche", "show" or "run" also start ordinary questions
  /// ("montre-moi comment faire une pâte"), so they only yield a command when
  /// the target resolves against the allowlist catalogue.
  static const Set<String> _strongOpenVerbs = {
    'ouvre',
    'ouvres',
    'ouvrir',
    'lance',
    'lances',
    'lancer',
    'demarre',
    'demarres',
    'demarrer',
    'open',
    'launch',
  };

  /// Longest app name (in words) accepted without an allowlist match.
  static const int _maxUnresolvedAppNameWords = 3;
  static final RegExp _alarmKeywordPattern = RegExp(
    r'\b(?:alarme|alarmes|alarm|alarms|reveil|reveils|reveille|reveiller|'
    r'sonnerie|wake me|wake up)\b',
  );
  static final RegExp _alarmTimePattern = RegExp(
    r'(\d{1,2})\s*(?:heures?|hrs?|h|:)\s*(\d{0,2})',
  );
  static final RegExp _englishAlarmTimePattern = RegExp(
    r'\b(?:for|at|to)\s+(\d{1,2})(?:\s*[:h]\s*(\d{1,2})|\s+(\d{2}))?'
    r'\s*(am|pm)?\b',
  );
  static final RegExp _amPmSuffixPattern = RegExp(
    r'\b(\d{1,2})\s*(?::\s*(\d{1,2}))?\s*(am|pm)\b',
  );
  static final RegExp _wifiActionVerb = RegExp(
    r'\b(?:ouvre|ouvres|ouvrir|lance|lances|lancer|active|activer|'
    'desactive|desactiver|allume|allumer|eteins|eteindre|coupe|couper|'
    'regle|regler|configure|configurer|parametre|parametres|reglage|reglages|'
    'panneau|affiche|affiches|afficher|montre|montres|montrer|'
    'va dans|aller dans|accede|acceder|open|launch|turn on|turn off|'
    r'enable|disable|toggle|show|settings|panel|connect|disconnect)\b',
  );

  static const List<String> _informationalQuestionPrefixes = [
    'c est quoi',
    'qu est ce',
    'pourquoi',
    'comment fonctionne',
    'comment marche',
    'comment fait on',
    'explique',
    'expliquer',
    'definis',
    'definir',
    'que signifie',
    'quel est',
    'quelle est',
    'qui est',
    'what is',
    'what are',
    'how does',
    'how do',
    'why',
    'explain',
    'define',
    'who is',
  ];

  static const List<MapEntry<RegExp, String>> _implicitCommandPatterns = [];

  static const Map<String, int> _wordNumbers = {
    'zero': 0,
    'un': 1,
    'une': 1,
    'one': 1,
    'deux': 2,
    'two': 2,
    'trois': 3,
    'three': 3,
    'quatre': 4,
    'four': 4,
    'cinq': 5,
    'five': 5,
    'six': 6,
    'sept': 7,
    'seven': 7,
    'huit': 8,
    'eight': 8,
    'neuf': 9,
    'nine': 9,
    'dix': 10,
    'ten': 10,
    'onze': 11,
    'eleven': 11,
    'douze': 12,
    'twelve': 12,
    'treize': 13,
    'thirteen': 13,
    'quatorze': 14,
    'fourteen': 14,
    'quinze': 15,
    'fifteen': 15,
    'seize': 16,
    'sixteen': 16,
    'dix sept': 17,
    'seventeen': 17,
    'dix huit': 18,
    'eighteen': 18,
    'dix neuf': 19,
    'nineteen': 19,
    'vingt': 20,
    'twenty': 20,
    'vingt et un': 21,
    'vingt un': 21,
    'twenty one': 21,
    'vingt deux': 22,
    'twenty two': 22,
    'vingt trois': 23,
    'twenty three': 23,
    'vingt cinq': 25,
    'twenty five': 25,
    'trente': 30,
    'thirty': 30,
    'trente cinq': 35,
    'thirty five': 35,
    'quarante': 40,
    'forty': 40,
    'quarante cinq': 45,
    'forty five': 45,
    'cinquante': 50,
    'fifty': 50,
    'cinquante cinq': 55,
    'fifty five': 55,
  };

  @override
  Future<Result<Intent?>> classify(String text) async {
    try {
      final rawTrimmed = text.trim();
      if (rawTrimmed.isEmpty) {
        return const Success(null);
      }

      final normalized = _normalize(rawTrimmed);
      if (normalized.isEmpty) {
        return const Success(null);
      }

      // Emails / long phone numbers in conversational messages are questions for
      // privacy-protected local LLM processing, never app launches.
      if (rawTrimmed.contains('@')) {
        return const Success(
          Intent(
            kind: IntentKind.question,
            confidence: 0.95,
            matchedRule: 'informational-or-personal-text',
          ),
        );
      }

      final strippedResult = _stripWrappers(normalized);
      final commandText = strippedResult.text;

      if (_looksLikeQuestion(
        originalNormalized: normalized,
        strippedNormalized: commandText,
        rawTrimmed: rawTrimmed,
        hadPoliteCommandWrapper: strippedResult.hadPoliteCommandWrapper,
      )) {
        return const Success(
          Intent(
            kind: IntentKind.question,
            confidence: 0.95,
            matchedRule: 'interrogative-question',
          ),
        );
      }

      if (commandText.isNotEmpty &&
          _matchesWifiSettings(
            commandText,
            hadPoliteWrapper: strippedResult.hadPoliteCommandWrapper,
          )) {
        return Success(
          Intent(
            kind: IntentKind.command,
            matchedRule: 'wifi-settings',
            command: Command(
              type: CommandType.openWifiSettings,
              rawText: rawTrimmed,
            ),
          ),
        );
      }

      if (commandText.isNotEmpty && _matchesAlarm(commandText)) {
        final params = _extractAlarmParams(commandText);
        return Success(
          Intent(
            kind: IntentKind.command,
            matchedRule: 'set-alarm',
            command: Command(
              type: CommandType.setAlarm,
              rawText: rawTrimmed,
              parameters: Map<String, String>.unmodifiable(params),
            ),
          ),
        );
      }

      final explicitOpen = _extractExplicitOpenApp(commandText);
      if (explicitOpen != null) {
        return Success(
          Intent(
            kind: IntentKind.command,
            matchedRule: 'open-app',
            command: Command(
              type: CommandType.openApp,
              rawText: rawTrimmed,
              parameters: Map<String, String>.unmodifiable({
                'appName': explicitOpen,
              }),
            ),
          ),
        );
      }

      final implicitOpen = _matchImplicitAppCommand(commandText);
      if (implicitOpen != null) {
        return Success(
          Intent(
            kind: IntentKind.command,
            matchedRule: 'implicit-open-app',
            command: Command(
              type: CommandType.openApp,
              rawText: rawTrimmed,
              parameters: Map<String, String>.unmodifiable({
                'appName': implicitOpen,
              }),
            ),
          ),
        );
      }

      return const Success(
        Intent(
          kind: IntentKind.question,
          confidence: 0.9,
          matchedRule: 'default-question',
        ),
      );
    } on Object catch (error) {
      return Err(
        InferenceFailure(
          message: "Échec de classification de l'intention.",
          cause: error,
        ),
      );
    }
  }

  _StrippedCommand _stripWrappers(String normalized) {
    var current = normalized.trim();
    var hadPoliteCommandWrapper = false;
    while (current.isNotEmpty) {
      final afterGreeting =
          current.replaceFirst(_wakeOrGreetingPrefix, '').trim();
      if (afterGreeting != current) {
        current = afterGreeting;
        continue;
      }
      final afterPolite =
          current.replaceFirst(_politeCommandWrapper, '').trim();
      if (afterPolite != current) {
        hadPoliteCommandWrapper = true;
        current = afterPolite;
        continue;
      }
      break;
    }

    current = _stripTrailingNoise(current);
    return _StrippedCommand(
      text: current,
      hadPoliteCommandWrapper: hadPoliteCommandWrapper,
    );
  }

  String _stripTrailingNoise(String input) {
    var current = input.trim();
    while (current.isNotEmpty) {
      final stripped = current.replaceFirst(_trailingNoiseSuffix, '').trim();
      if (stripped == current) break;
      current = stripped;
    }
    return current;
  }

  String? _extractExplicitOpenApp(String commandText) {
    if (commandText.isEmpty) return null;
    final openMatch = _openAppPattern.firstMatch(commandText);
    if (openMatch == null) return null;
    final appName = _cleanAppName(openMatch.group(2) ?? '');
    if (appName.isEmpty) return null;

    final isStrongVerb = _strongOpenVerbs.contains(openMatch.group(1));
    final isShortName =
        appName.split(' ').length <= _maxUnresolvedAppNameWords;
    final isAllowlisted = _catalog.resolve(appName) != null;
    // Strong verb: always a command so an unknown short app name gets the
    // clear "not allowlisted" answer. Weak verb: only when the target is a
    // short allowlisted app name, otherwise it is a question for the LLM.
    if (isStrongVerb && (isAllowlisted || isShortName)) return appName;
    if (!isStrongVerb && isAllowlisted && isShortName) return appName;
    return null;
  }

  String? _matchImplicitAppCommand(String commandText) {
    if (commandText.isEmpty) return null;
    for (final entry in _implicitCommandPatterns) {
      if (entry.key.hasMatch(commandText)) {
        return entry.value;
      }
    }

    if (RegExp(
      r'^(?:prends|prendre|fais|faire|take)\s+(?:une\s+|un\s+|a\s+)?(?:photo|picture|selfie)\b',
    ).hasMatch(commandText)) {
      return 'camera';
    }
    if (RegExp(
      r'^(?:mets|mettre|demarre|lance|start|set)?\s*(?:le\s+|un\s+|the\s+|a\s+)?'
      r'(?:chronometre|chrono|minuteur|minuterie|stopwatch|timer)$',
    ).hasMatch(commandText)) {
      return 'chrono';
    }
    if (RegExp(
      r'^(?:mets|mettre|ecouter|ecoute|play)\s+(?:de la\s+)?(?:musique|music)\b',
    ).hasMatch(commandText)) {
      return 'musique';
    }
    if (RegExp(
      r'^(?:voir|lire|ouvre|check|read)\s+(?:mes\s+|my\s+)?(?:messages|sms|textos)\b',
    ).hasMatch(commandText)) {
      return 'messages';
    }
    if (RegExp(
      r'^(?:voir|lire|ouvre|check|read)\s+(?:mes\s+|my\s+)?(?:mails|emails|gmail)\b',
    ).hasMatch(commandText)) {
      return 'gmail';
    }
    if (RegExp(
      r'^(?:passer|faire|lancer|make)\s+(?:un\s+|a\s+)?(?:appel|call)\b',
    ).hasMatch(commandText)) {
      return 'telephone';
    }
    if (RegExp(
      r'^(?:faire un calcul|calculer|calcule)\b',
    ).hasMatch(commandText)) {
      return 'calculatrice';
    }
    if (RegExp(
      r'^(?:parametres|reglages)\s+(?:du|de)\s+(?:telephone|tel|systeme)$',
    ).hasMatch(commandText)) {
      return 'parametres';
    }
    return null;
  }

  String _cleanAppName(String raw) {
    var result = _stripTrailingNoise(raw.trim());
    while (true) {
      final afterAppNoun =
          result.replaceFirst(_leadingAppNounPattern, '').trim();
      if (afterAppNoun != result) {
        result = afterAppNoun;
        continue;
      }
      final stripped = result.replaceFirst(_leadingArticlePattern, '').trim();
      if (stripped != result) {
        result = stripped;
        continue;
      }
      break;
    }
    return _stripTrailingNoise(result);
  }

  bool _looksLikeQuestion({
    required String originalNormalized,
    required String strippedNormalized,
    required String rawTrimmed,
    required bool hadPoliteCommandWrapper,
  }) {
    if (_startsWithAny(originalNormalized, _informationalQuestionPrefixes) ||
        _startsWithAny(strippedNormalized, _informationalQuestionPrefixes)) {
      return true;
    }
    if (!hadPoliteCommandWrapper && rawTrimmed.endsWith('?')) {
      return true;
    }
    if (!hadPoliteCommandWrapper &&
        (originalNormalized == 'est ce que' ||
            originalNormalized.startsWith('est ce que '))) {
      return true;
    }
    return false;
  }

  bool _startsWithAny(String text, List<String> prefixes) {
    for (final prefix in prefixes) {
      if (text == prefix || text.startsWith('$prefix ')) {
        return true;
      }
    }
    return false;
  }

  bool _matchesWifiSettings(
    String commandText, {
    required bool hadPoliteWrapper,
  }) {
    final mentionsWifi =
        commandText.contains('wifi') || commandText.contains('wi fi');
    if (!mentionsWifi) return false;
    return _wifiActionVerb.hasMatch(commandText) ||
        commandText == 'wifi' ||
        commandText == 'wi fi' ||
        hadPoliteWrapper;
  }

  bool _matchesAlarm(String normalized) =>
      _alarmKeywordPattern.hasMatch(normalized);

  Map<String, String> _extractAlarmParams(String normalized) {
    final numeric = _replaceSpokenTimeWords(normalized);
    final params = <String, String>{};

    final amPmMatch = _amPmSuffixPattern.firstMatch(numeric);
    if (amPmMatch != null) {
      var parsedHour = int.tryParse(amPmMatch.group(1) ?? '');
      if (parsedHour != null) {
        final period = amPmMatch.group(3);
        if (period == 'pm' && parsedHour >= 1 && parsedHour < 12) {
          parsedHour += 12;
        } else if (period == 'am' && parsedHour == 12) {
          parsedHour = 0;
        }
        params['hour'] = parsedHour.toString();
      }
      final rawMin = (amPmMatch.group(2) ?? '').trim();
      params['minute'] = rawMin.isEmpty ? '00' : rawMin.padLeft(2, '0');
      return params;
    }

    final match = _alarmTimePattern.firstMatch(numeric);
    if (match != null) {
      final rawHour = match.group(1);
      final parsedHour = rawHour == null ? null : int.tryParse(rawHour);
      if (parsedHour != null) {
        params['hour'] = parsedHour.toString();
      }
      final rawMin = (match.group(2) ?? '').trim();
      params['minute'] = rawMin.isEmpty ? '00' : rawMin.padLeft(2, '0');
      return params;
    }

    final enMatch = _englishAlarmTimePattern.firstMatch(numeric);
    if (enMatch != null) {
      final parsedHour = int.tryParse(enMatch.group(1) ?? '');
      if (parsedHour != null) {
        params['hour'] = parsedHour.toString();
      }
      final rawMin = (enMatch.group(2) ?? enMatch.group(3) ?? '').trim();
      params['minute'] = rawMin.isEmpty ? '00' : rawMin.padLeft(2, '0');
    }
    return params;
  }

  String _replaceSpokenTimeWords(String input) {
    var result = input
        .replaceAll(RegExp(r'\bmidi\b'), '12 h')
        .replaceAll(RegExp(r'\bminuit\b'), '0 h')
        .replaceAll(RegExp(r'\b(?:et\s+)?demie?\b'), '30')
        .replaceAll(RegExp(r'\b(?:et\s+)?quart\b'), '15');

    // Replace longest compound number phrases first (e.g. 'vingt trois' first).
    final sortedKeys = _wordNumbers.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final key in sortedKeys) {
      result = result.replaceAll(
        RegExp('\\b${RegExp.escape(key)}\\b'),
        _wordNumbers[key].toString(),
      );
    }
    return result.replaceAllMapped(
      RegExp(r'\b(\d{1,2})\s+(\d{2})\b'),
      (match) => '${match.group(1)} h ${match.group(2)}',
    );
  }

  String _normalize(String input) {
    final folded = _foldFrenchAccents(input.toLowerCase());
    final cleaned = folded
        .replaceAll("'", ' ')
        .replaceAll('\u2019', ' ')
        .replaceAll('-', ' ')
        .replaceAll(',', ' ')
        .replaceAll(_multiSpace, ' ')
        .trim()
        .replaceAll(_trailingPunct, '')
        .trim();
    return cleaned;
  }

  String _foldFrenchAccents(String text) => text
      .replaceAll(RegExp('[àâä]'), 'a')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[îï]'), 'i')
      .replaceAll(RegExp('[ôö]'), 'o')
      .replaceAll(RegExp('[ùûü]'), 'u')
      .replaceAll('ÿ', 'y');
}

class _StrippedCommand {
  const new({
    required this.text,
    required this.hadPoliteCommandWrapper,
  });

  final String text;
  final bool hadPoliteCommandWrapper;
}
