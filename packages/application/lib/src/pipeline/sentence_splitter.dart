/// Incremental sentence splitter for sentence-by-sentence TTS playback.
library;

/// Buffers streamed token chunks and emits complete sentences for TTS.
///
/// Avoids splitting decimal numbers such as `5.7` or `3.5`.
class SentenceSplitter {
  /// Creates an empty [SentenceSplitter].
  new();

  final StringBuffer _buffer = StringBuffer();

  /// Appends [chunk] and returns any newly completed trimmed sentences.
  List<String> addChunk(String chunk) {
    if (chunk.isEmpty) return const [];
    _buffer.write(chunk);
    return _extractCompleteSentences();
  }

  /// Flushes and clears any remaining non-empty text in the buffer.
  String? flush() {
    final remaining = _buffer.toString().trim();
    _buffer.clear();
    return remaining.isEmpty ? null : remaining;
  }

  /// Clears any buffered text without returning it.
  void clear() {
    _buffer.clear();
  }

  List<String> _extractCompleteSentences() {
    final text = _buffer.toString();
    final sentences = <String>[];
    var start = 0;

    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      final isTerminator =
          unit == 0x2E || // '.'
          unit == 0x21 || // '!'
          unit == 0x3F || // '?'
          unit == 0x0A; // '\n'
      if (!isTerminator) continue;

      if (unit == 0x2E) {
        final prevIsDigit = i > 0 && _isDigit(text.codeUnitAt(i - 1));
        if (prevIsDigit) {
          if (i + 1 >= text.length) {
            // Wait for the next token to distinguish e.g. "5." + "7" vs "5."
            break;
          }
          if (_isDigit(text.codeUnitAt(i + 1))) {
            continue;
          }
          if (_isListMarker(text.substring(start, i))) {
            // "1. Premier point." stays one sentence instead of "1.".
            continue;
          }
        }
      }

      final candidate = text.substring(start, i + 1).trim();
      if (candidate.isNotEmpty) {
        sentences.add(candidate);
      }
      start = i + 1;
    }

    if (start > 0) {
      final remainder = text.substring(start);
      _buffer
        ..clear()
        ..write(remainder);
    }

    return sentences;
  }

  bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

  /// Whether [prefix] holds only the one or two digits of a list item.
  bool _isListMarker(String prefix) {
    final digits = prefix.trim();
    return digits.isNotEmpty &&
        digits.length <= 2 &&
        digits.codeUnits.every(_isDigit);
  }
}
