/// Phonetic and fuzzy matcher for hands-free `"Hey ENIAD"` wake-word phrases.
library;

/// Matches spoken wake-word hypotheses emitted by French Vosk (`Hey ENIAD`,
/// `ENIAD`, phonetic French spellings, and `Hey Edge` / `OK Assistant`).
class WakeWordMatcher {
  /// Creates a [WakeWordMatcher].
  const new({
    this.canonicalKeyword = 'Hey ENIAD',
  });

  /// Canonical wake keyword stored on emitted wake events.
  final String canonicalKeyword;

  static final RegExp _multiSpace = RegExp(r'\s+');

  static const Set<String> _standaloneTokens = {
    'eniad',
    'eniade',
    'eniades',
    'eniard',
    'eniarde',
    'eniat',
    'eniate',
    'heniad',
    'heniade',
    'iniad',
    'iniade',
    'enyiad',
    'enyad',
    'nyad',
    'niad',
    'niade',
  };

  static const List<String> _multiWordPhrases = [
    'et niad',
    'et niade',
    'eh niade',
    'et niard',
    'et niat',
    'en yade',
    'et yade',
    'est yade',
    'les niades',
    'un niad',
    'eh niad',
    'et niac',
    'et nyad',
    'en niade',
    'en niad',
    'hey eniad',
    'hey edge',
    'eh edge',
    'ok assistant',
    'okay assistant',
    'hey assistant',
  ];

  static const Set<String> _triggerPrefixes = {
    'hey',
    'eh',
    'he',
    'ok',
    'okay',
    'salut',
    'bonjour',
    'coucou',
    'dis',
    'allo',
  };

  static const Set<String> _triggeredTargets = {
    'edge',
    'assistant',
    'enia',
    'niad',
    'yade',
    'iade',
  };

  /// Returns [canonicalKeyword] when [transcript] matches a wake phrase, or
  /// `null` otherwise.
  String? match(String transcript) {
    final normalized = _normalize(transcript);
    if (normalized.isEmpty) return null;

    for (final phrase in _multiWordPhrases) {
      if (RegExp('(?:^| )${RegExp.escape(phrase)}(?:\$| )')
          .hasMatch(normalized)) {
        return canonicalKeyword;
      }
    }

    final tokens = normalized.split(' ').where((t) => t.isNotEmpty).toList();
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (_standaloneTokens.contains(token)) {
        return canonicalKeyword;
      }
      if (token.length >= 5 &&
          (_levenshtein(token, 'eniad') <= 1 ||
              _levenshtein(token, 'eniade') <= 1)) {
        return canonicalKeyword;
      }

      if (i + 1 < tokens.length && _triggerPrefixes.contains(token)) {
        final next = tokens[i + 1];
        if (_triggeredTargets.contains(next)) {
          return canonicalKeyword;
        }
        if (next.length >= 4 &&
            (_levenshtein(next, 'eniad') <= 2 ||
                _levenshtein(next, 'eniade') <= 2)) {
          return canonicalKeyword;
        }
      }
    }

    return null;
  }

  /// Removes a leading wake phrase ("Hey ENIAD", "ok assistant", ...) from
  /// [transcript] and returns the rest, trimmed.
  ///
  /// Used when the microphone is handed over from wake-word monitoring to
  /// command capture: the first words heard may still be the wake phrase.
  /// Only the first two words are inspected (every wake phrase fits in two
  /// words) and the shortest matching prefix is removed; a transcript
  /// without leading wake phrase is returned unchanged.
  String stripLeadingWakePhrase(String transcript) {
    final words = transcript
        .trim()
        .split(_multiSpace)
        .where((w) => w.isNotEmpty)
        .toList();
    final maxPrefix = words.length < 2 ? words.length : 2;
    for (var k = 1; k <= maxPrefix; k++) {
      if (match(words.take(k).join(' ')) != null) {
        return words.skip(k).join(' ');
      }
    }
    return words.join(' ');
  }

  String _normalize(String input) => _foldAccents(input.toLowerCase())
      .replaceAll(RegExp(r"['’\-.,!?]"), ' ')
      .replaceAll(_multiSpace, ' ')
      .trim();

  String _foldAccents(String text) => text
      .replaceAll(RegExp('[àâä]'), 'a')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp('[éèêë]'), 'e')
      .replaceAll(RegExp('[îï]'), 'i')
      .replaceAll(RegExp('[ôö]'), 'o')
      .replaceAll(RegExp('[ùûü]'), 'u')
      .replaceAll('ÿ', 'y');

  int _levenshtein(String a, String b) {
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
}
