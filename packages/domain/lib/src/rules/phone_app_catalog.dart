/// Pure allowlist catalogue of launchable phone applications (US-A2).
///
/// Shared by the intent classifier (to tell commands from questions) and by
/// the phone action adapter (to enforce the allowlist before any Intent).
/// It only maps spoken aliases to Android identifiers: it never launches
/// anything itself.
library;

/// Spoken-alias allowlist with tolerant, bounded matching.
class PhoneAppCatalog {
  /// Creates a [PhoneAppCatalog] over [aliases] (defaults to
  /// [defaultAliases]).
  const new({this.aliases = defaultAliases});

  /// Pseudo-package meaning "open the still image camera" Intent action.
  static const String cameraIntentAction =
      'android.media.action.STILL_IMAGE_CAMERA';

  /// Built-in allowlist: normalized spoken alias -> Android package name
  /// (or [cameraIntentAction]).
  static const Map<String, String> defaultAliases = {
    'whatsapp': 'com.whatsapp',
    'whats app': 'com.whatsapp',
    'whatsap': 'com.whatsapp',
    'watsap': 'com.whatsapp',
    'watsapp': 'com.whatsapp',
    'what s app': 'com.whatsapp',
    'what s up': 'com.whatsapp',
    'whatsup': 'com.whatsapp',
    'ouatsap': 'com.whatsapp',
    'ouatssap': 'com.whatsapp',
    'ouat sap': 'com.whatsapp',
    'ouats app': 'com.whatsapp',
    'wat sap': 'com.whatsapp',
    'wats app': 'com.whatsapp',
    'whatsapp business': 'com.whatsapp',
    'wa': 'com.whatsapp',
    'chrome': 'com.android.chrome',
    'google chrome': 'com.android.chrome',
    'google': 'com.android.chrome',
    'navigateur': 'com.android.chrome',
    'browser': 'com.android.chrome',
    'web': 'com.android.chrome',
    'internet': 'com.android.chrome',
    'crome': 'com.android.chrome',
    'krome': 'com.android.chrome',
    'phoenix': 'com.android.chrome',
    'youtube': 'com.google.android.youtube',
    'you tube': 'com.google.android.youtube',
    'youtubes': 'com.google.android.youtube',
    'utube': 'com.google.android.youtube',
    'yt': 'com.google.android.youtube',
    'video': 'com.google.android.youtube',
    'videos': 'com.google.android.youtube',
    'youtube music': 'com.google.android.apps.youtube.music',
    'yt music': 'com.google.android.apps.youtube.music',
    'you tube music': 'com.google.android.apps.youtube.music',
    'maps': 'com.google.android.apps.maps',
    'map': 'com.google.android.apps.maps',
    'google maps': 'com.google.android.apps.maps',
    'google map': 'com.google.android.apps.maps',
    'carte': 'com.google.android.apps.maps',
    'cartes': 'com.google.android.apps.maps',
    'gps': 'com.google.android.apps.maps',
    'navigation': 'com.google.android.apps.maps',
    'itineraire': 'com.google.android.apps.maps',
    'parametres': 'com.android.settings',
    'parametre': 'com.android.settings',
    'reglages': 'com.android.settings',
    'reglage': 'com.android.settings',
    'settings': 'com.android.settings',
    'setting': 'com.android.settings',
    'config': 'com.android.settings',
    'configuration': 'com.android.settings',
    'options': 'com.android.settings',
    'preferences': 'com.android.settings',
    'horloge': 'com.google.android.deskclock',
    'clock': 'com.google.android.deskclock',
    'chrono': 'com.google.android.deskclock',
    'chronometre': 'com.google.android.deskclock',
    'stopwatch': 'com.google.android.deskclock',
    'minuteur': 'com.google.android.deskclock',
    'minuterie': 'com.google.android.deskclock',
    'timer': 'com.google.android.deskclock',
    'reveil': 'com.google.android.deskclock',
    'alarme': 'com.google.android.deskclock',
    'alarmes': 'com.google.android.deskclock',
    'montre': 'com.google.android.deskclock',
    'heure': 'com.google.android.deskclock',
    'calculatrice': 'com.google.android.calculator',
    'calculator': 'com.google.android.calculator',
    'calculette': 'com.google.android.calculator',
    'calcul': 'com.google.android.calculator',
    'calc': 'com.google.android.calculator',
    'gmail': 'com.google.android.gm',
    'g mail': 'com.google.android.gm',
    'mail': 'com.google.android.gm',
    'mails': 'com.google.android.gm',
    'email': 'com.google.android.gm',
    'emails': 'com.google.android.gm',
    'e mail': 'com.google.android.gm',
    'courriel': 'com.google.android.gm',
    'courriels': 'com.google.android.gm',
    'boite mail': 'com.google.android.gm',
    'spotify': 'com.spotify.music',
    'musique': 'com.spotify.music',
    'music': 'com.spotify.music',
    'messages': 'com.google.android.apps.messaging',
    'message': 'com.google.android.apps.messaging',
    'sms': 'com.google.android.apps.messaging',
    'texto': 'com.google.android.apps.messaging',
    'textos': 'com.google.android.apps.messaging',
    'messagerie': 'com.google.android.apps.messaging',
    'mms': 'com.google.android.apps.messaging',
    'telephone': 'com.google.android.dialer',
    'tel': 'com.google.android.dialer',
    'appel': 'com.google.android.dialer',
    'appels': 'com.google.android.dialer',
    'phone': 'com.google.android.dialer',
    'dialer': 'com.google.android.dialer',
    'clavier': 'com.google.android.dialer',
    'contacts': 'com.google.android.contacts',
    'contact': 'com.google.android.contacts',
    'repertoire': 'com.google.android.contacts',
    'annuaire': 'com.google.android.contacts',
    'appareil photo': cameraIntentAction,
    'appareil': cameraIntentAction,
    'camera': cameraIntentAction,
    'cam': cameraIntentAction,
    'photo': cameraIntentAction,
    'photos': cameraIntentAction,
    'selfie': cameraIntentAction,
    'calendrier': 'com.google.android.calendar',
    'calendar': 'com.google.android.calendar',
    'agenda': 'com.google.android.calendar',
    'play store': 'com.android.vending',
    'playstore': 'com.android.vending',
    'store': 'com.android.vending',
    'google play': 'com.android.vending',
    'boutique': 'com.android.vending',
    'galerie': 'com.google.android.apps.photos',
    'gallery': 'com.google.android.apps.photos',
    'google photos': 'com.google.android.apps.photos',
    'album': 'com.google.android.apps.photos',
    'fichiers': 'com.google.android.documentsui',
    'fichier': 'com.google.android.documentsui',
    'files': 'com.google.android.documentsui',
    'gestionnaire de fichiers': 'com.google.android.documentsui',
    'explorateur': 'com.google.android.documentsui',
    'notes': 'com.google.android.keep',
    'note': 'com.google.android.keep',
    'keep': 'com.google.android.keep',
    'bloc notes': 'com.google.android.keep',
};

  /// Normalized spoken alias -> Android package name (or
  /// [cameraIntentAction]).
  final Map<String, String> aliases;

  /// Resolves a raw spoken application name to its allowlisted Android
  /// identifier, or returns `null` when it is not allowlisted.
  ///
  /// Matching order: exact alias, space-insensitive alias, whole-word alias
  /// inside filler words, then a bounded Levenshtein distance (aliases of
  /// five letters or more, ties rejected) to absorb speech-to-text slips.
  String? resolve(String rawAppName) =>
      _resolveNormalized(normalize(rawAppName));

  String? _resolveNormalized(String normalized) {
    if (normalized.isEmpty) return null;

    // 1. Exact alias hit.
    final exact = aliases[normalized];
    if (exact != null) return exact;

    // 2. Space-collapsed match (e.g. "whats app" vs "whatsapp", "playstore").
    final compact = normalized.replaceAll(' ', '');
    for (final entry in aliases.entries) {
      if (entry.key.replaceAll(' ', '') == compact) {
        return entry.value;
      }
    }

    // 3. Whole-word / phrase containment inside extra filler words
    //    (e.g. "mon whatsapp rapide" -> whatsapp). Pick longest alias first.
    final sortedKeys = aliases.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final key in sortedKeys) {
      if (key.length < 3) continue;
      if (RegExp('(?:^| )${RegExp.escape(key)}(?:\$| )').hasMatch(normalized)) {
        return aliases[key];
      }
    }

    // 4. Bounded Levenshtein fuzzy match strictly against allowlist keys
    //    of length >= 5 so typos or Vosk phonetic slips still resolve safely.
    final candidates = <String>{
      normalized,
      ...normalized.split(' ').where((t) => t.length >= 5),
    };
    var bestDist = 1 << 20;
    String? bestPkg;
    var tied = false;

    for (final probe in candidates) {
      if (probe.length < 5) continue;
      for (final entry in aliases.entries) {
        final key = entry.key;
        if (key.length < 5) continue;
        final maxLen = probe.length > key.length ? probe.length : key.length;
        final maxDist = maxLen >= 7 ? 2 : 1;
        if ((probe.length - key.length).abs() > maxDist) continue;

        final dist = _levenshtein(probe, key);
        if (dist <= maxDist && dist / maxLen <= 0.30) {
          if (dist < bestDist) {
            bestDist = dist;
            bestPkg = entry.value;
            tied = false;
          } else if (dist == bestDist && entry.value != bestPkg) {
            tied = true;
          }
        }
      }
    }

    if (!tied && bestPkg != null) {
      return bestPkg;
    }
    return null;
  }

  static int _levenshtein(String a, String b) {
    final m = a.length;
    final n = b.length;
    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);

    for (var i = 1; i <= m; i++) {
      curr[0] = i;
      for (var j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        var minVal = del < ins ? del : ins;
        if (sub < minVal) minVal = sub;
        curr[j] = minVal;
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  /// Lower-cases, strips accents and collapses spaces in [raw].
  static String normalize(String raw) => raw
      .toLowerCase()
      .replaceAll("'", ' ')
      .replaceAll('\u2019', ' ')
      .replaceAll('-', ' ')
      .replaceAll(RegExp('[àâä]'), 'a')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[îï]'), 'i')
      .replaceAll(RegExp('[ôö]'), 'o')
      .replaceAll(RegExp('[ùûü]'), 'u')
      .replaceAll('ÿ', 'y')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
