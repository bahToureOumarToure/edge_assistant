/// Removes markdown and list markers from text before it is spoken.
library;

/// Turns one LLM sentence into plain text for the TTS engine.
///
/// The system prompt asks the model for plain sentences, but a 0.8B model
/// still emits markdown now and then. Without this step the TTS engine
/// reads "astérisque" or "dièse" aloud.
abstract final class SpeechTextSanitizer {
  static final RegExp _heading = RegExp(r'^\s*#{1,6}\s*');
  static final RegExp _quote = RegExp(r'^\s*>+\s*');
  static final RegExp _bullet = RegExp(r'^\s*[-*+•]\s+');
  static final RegExp _orderedMarker = RegExp(r'^\s*\d{1,2}[.)]\s+');
  static final RegExp _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');
  static final RegExp _emphasis = RegExp(r'\*{1,3}|_{2,3}|~~|`+');
  static final RegExp _tableBar = RegExp(r'\s*\|\s*');
  static final RegExp _leadingComma = RegExp(r'^,\s*');
  static final RegExp _trailingComma = RegExp(r',\s*$');
  static final RegExp _spaces = RegExp(r'\s+');
  static final RegExp _speakable = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// Returns the speakable form of [sentence], or an empty string.
  ///
  /// An empty result means the sentence held only markup, such as a
  /// horizontal rule, and must be skipped.
  static String sanitize(String sentence) {
    final text = sentence
        .replaceFirst(_heading, '')
        .replaceFirst(_quote, '')
        .replaceFirst(_bullet, '')
        .replaceFirst(_orderedMarker, '')
        .replaceAllMapped(_link, (match) => match.group(1) ?? '')
        .replaceAll(_emphasis, '')
        .replaceAll(_tableBar, ', ')
        .replaceAll(_spaces, ' ')
        .trim();
    final withoutEdgeCommas = text
        .replaceFirst(_leadingComma, '')
        .replaceFirst(_trailingComma, '');
    return _speakable.hasMatch(withoutEdgeCommas) ? withoutEdgeCommas : '';
  }
}
