/// End-to-end voice interaction pipeline (STT -> intent -> command or LLM/TTS).
library;

import 'dart:async';

import 'package:application/src/pipeline/sentence_splitter.dart';
import 'package:application/src/pipeline/speech_text_sanitizer.dart';
import 'package:application/src/routing/routing_strategy.dart';
import 'package:application/src/use_cases/ask_question.dart';
import 'package:application/src/use_cases/execute_command.dart';
import 'package:domain/domain.dart';

/// Events emitted by [VoicePipeline.run].
sealed class VoicePipelineEvent {
  /// Creates a [VoicePipelineEvent].
  const new();
}

/// Emitted for partial and final transcripts from [SpeechToTextPort].
final class VoiceTranscriptUpdated extends VoicePipelineEvent {
  /// Creates a [VoiceTranscriptUpdated].
  const new(this.transcript);

  /// Latest transcript snapshot.
  final Transcript transcript;
}

/// Emitted when a recognized phone command executes without invoking any LLM.
final class VoiceCommandExecuted extends VoicePipelineEvent {
  /// Creates a [VoiceCommandExecuted].
  const new(this.result);

  /// Execution outcome from [ExecuteCommand].
  final ActionResult result;
}

/// Emitted when routing completes for a spoken question.
final class VoiceQuestionStarted extends VoicePipelineEvent {
  /// Creates a [VoiceQuestionStarted].
  const new(this.decision);

  /// Routing decision for the question.
  final RouteDecision decision;
}

/// Emitted for each streamed LLM token during a voice answer.
final class VoiceAnswerToken extends VoicePipelineEvent {
  /// Creates a [VoiceAnswerToken].
  const new({
    required this.provenance,
    required this.token,
  });

  /// Backend producing the token.
  final Provenance provenance;

  /// Streamed token chunk.
  final Token token;
}

/// Emitted each time a complete sentence is dispatched to [TextToSpeechPort].
final class VoiceSentenceSpoken extends VoicePipelineEvent {
  /// Creates a [VoiceSentenceSpoken].
  const new(this.sentence);

  /// Sentence spoken aloud.
  final String sentence;
}

/// Emitted once an answer finishes generating and its final sentence is spoken.
final class VoiceQuestionFinished extends VoicePipelineEvent {
  /// Creates a [VoiceQuestionFinished].
  const new(this.answer);

  /// Completed answer with provenance and metrics.
  final Answer answer;
}

/// Emitted when the voice pipeline is cancelled via [VoicePipeline.cancel].
final class VoicePipelineCancelled extends VoicePipelineEvent {
  /// Creates a [VoicePipelineCancelled].
  const new();
}

/// Emitted when any stage fails cleanly with a typed [Failure].
final class VoicePipelineFailed extends VoicePipelineEvent {
  /// Creates a [VoicePipelineFailed].
  const new(this.failure);

  /// Typed domain failure.
  final Failure failure;
}

/// Orchestrates push-to-talk speech recognition, intent routing, and TTS.
class VoicePipeline {
  /// Creates a [VoicePipeline].
  const new({
    required this._speechToText,
    required this._intentClassifier,
    required this._executeCommand,
    required this._askQuestion,
    required this._textToSpeech,
    UuidV7 Function()? idGenerator,
    DateTime Function()? now,
  }) : _idGenerator = idGenerator ?? UuidV7.generate,
       _now = now ?? _defaultNow;

  final SpeechToTextPort _speechToText;
  final IntentClassifierPort _intentClassifier;
  final ExecuteCommand _executeCommand;
  final AskQuestion _askQuestion;
  final TextToSpeechPort _textToSpeech;
  final UuidV7 Function() _idGenerator;
  final DateTime Function() _now;

  static DateTime _defaultNow() => DateTime.now().toUtc();

  /// Runs a full voice interaction cycle until completion or cancellation.
  Stream<VoicePipelineEvent> run({
    CancelToken? cancelToken,
    RoutingStrategy? strategyOverride,
  }) async* {
    final effectiveToken = cancelToken ?? CancelToken();
    var finalText = '';
    Failure? sttFailure;

    final sttIterator = StreamIterator<Result<Transcript>>(
      _speechToText.listen(),
    );
    try {
      while (await sttIterator.moveNext()) {
        final item = sttIterator.current;
        if (effectiveToken.isCancelled) {
          await _speechToText.stop();
          yield const VoicePipelineCancelled();
          return;
        }

        switch (item) {
          case Success<Transcript>(:final value):
            yield VoiceTranscriptUpdated(value);
            finalText = value.text;
            if (value.isFinal) {
              await _speechToText.stop();
            }
          case Err<Transcript>(:final failure):
            sttFailure = failure;
        }

        if (sttFailure != null ||
            (finalText.isNotEmpty && _isTranscriptFinal(item))) {
          break;
        }
      }
    } finally {
      unawaited(sttIterator.cancel());
    }

    if (sttFailure != null) {
      yield VoicePipelineFailed(sttFailure);
      return;
    }

    if (effectiveToken.isCancelled) {
      yield const VoicePipelineCancelled();
      return;
    }

    final trimmed = finalText.trim();
    if (trimmed.isEmpty) {
      yield const VoicePipelineFailed(
        ValidationFailure(message: 'Aucune parole détectée.'),
      );
      return;
    }

    final intentResult = await _intentClassifier.classify(trimmed);
    if (intentResult case Err<Intent?>(:final failure)) {
      yield VoicePipelineFailed(failure);
      return;
    }
    final intent = (intentResult as Success<Intent?>).value;

    if (intent != null &&
        intent.kind == IntentKind.command &&
        intent.command != null) {
      final actionResult = await _executeCommand.executeIntent(
        intent,
        text: trimmed,
      );
      switch (actionResult) {
        case Success<ActionResult>(:final value):
          yield VoiceCommandExecuted(value);
          if (!effectiveToken.isCancelled) {
            await _textToSpeech.speak(value.userMessage);
          }
        case Err<ActionResult>(:final failure):
          yield VoicePipelineFailed(failure);
      }
      return;
    }

    final utterance = Utterance(
      id: _idGenerator(),
      text: trimmed,
      timestamp: _now().toUtc(),
    );

    final splitter = SentenceSplitter();
    // Speech runs on its own sequential queue so TTS playback never applies
    // backpressure to the LLM token stream: the UI keeps streaming and the
    // inference timings measured upstream exclude speaking time.
    final speech = _SpeechQueue(
      textToSpeech: _textToSpeech,
      cancelToken: effectiveToken,
    );
    await for (final event in _askQuestion.execute(
      utterance,
      cancelToken: effectiveToken,
      strategyOverride: strategyOverride,
    )) {
      yield* Stream.fromIterable(speech.takeSpoken());
      switch (event) {
        case AskQuestionRouted(:final decision):
          yield VoiceQuestionStarted(decision);
        case AskQuestionToken(:final provenance, :final token):
          yield VoiceAnswerToken(provenance: provenance, token: token);
          splitter.addChunk(token.text).forEach(speech.enqueue);
        case AskQuestionCompleted(:final answer):
          final tail = splitter.flush();
          if (tail != null) speech.enqueue(tail);
          await speech.drained;
          yield* Stream.fromIterable(speech.takeSpoken());
          yield VoiceQuestionFinished(answer);
        case AskQuestionFailed(:final failure):
          splitter.clear();
          if (failure is CancelledFailure) {
            yield const VoicePipelineCancelled();
          } else {
            yield VoicePipelineFailed(failure);
          }
      }
    }
    await speech.drained;
    yield* Stream.fromIterable(speech.takeSpoken());
  }

  /// Cancels active listening, LLM generation, and TTS playback (US-A6).
  Future<void> cancel(CancelToken cancelToken) async {
    cancelToken.cancel();
    await _speechToText.stop();
    await _textToSpeech.stop();
  }

  bool _isTranscriptFinal(Result<Transcript> item) => switch (item) {
    Success<Transcript>(:final value) => value.isFinal,
    Err<Transcript>() => false,
  };
}

/// Sequential, non-blocking TTS queue used by [VoicePipeline].
///
/// Sentences are spoken one after another in enqueue order while the caller
/// keeps consuming LLM tokens. Pending sentences are skipped once the
/// [CancelToken] is cancelled.
final class _SpeechQueue {
  new({
    required TextToSpeechPort textToSpeech,
    required CancelToken cancelToken,
  }) : _textToSpeech = textToSpeech,
       _cancelToken = cancelToken;

  final TextToSpeechPort _textToSpeech;
  final CancelToken _cancelToken;
  final List<VoiceSentenceSpoken> _spoken = [];
  Future<void> _tail = Future<void>.value();

  /// Completes once every sentence enqueued so far has been handled.
  Future<void> get drained => _tail;

  /// Schedules [sentence] after the sentences already queued.
  ///
  /// Markdown is removed first; a sentence left with nothing to say, such
  /// as a lone list number, is skipped.
  void enqueue(String sentence) {
    final speakable = SpeechTextSanitizer.sanitize(sentence);
    if (speakable.isEmpty) return;
    _tail = _tail.then((_) async {
      if (_cancelToken.isCancelled) return;
      final result = await _textToSpeech.speak(speakable);
      if (result case Success<void>() when !_cancelToken.isCancelled) {
        _spoken.add(VoiceSentenceSpoken(speakable));
      }
    });
  }

  /// Returns and clears the sentences spoken since the previous call.
  List<VoiceSentenceSpoken> takeSpoken() {
    if (_spoken.isEmpty) return const [];
    final done = List<VoiceSentenceSpoken>.of(_spoken);
    _spoken.clear();
    return done;
  }
}
