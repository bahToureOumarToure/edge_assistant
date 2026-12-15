/// Prompt and sampling defaults shared by every LLM use case.
library;

import 'package:domain/domain.dart';

/// System prompt shared by questions and benchmark runs.
///
/// Answers are read aloud by the TTS engine, so the prompt rules out
/// markdown and keeps answers short, which also bounds latency on the
/// 0.8B model running on the target phone.
const String defaultAssistantSystemPrompt =
    'Tu es ENIAD, un assistant vocal. Réponds toujours en français, '
    'en deux ou trois phrases courtes et simples. '
    "N'utilise ni listes, ni titres, ni symboles de mise en forme, "
    'car ta réponse sera lue à voix haute. '
    'Si tu ne sais pas, dis-le simplement.';

/// Repeat penalty applied to every generation.
///
/// Greedy decoding of a 0.8B model tends to loop on one phrase; `1.1` is
/// the value recommended by llama.cpp and keeps the output deterministic.
const double defaultRepeatPenalty = 1.1;

/// Builds the [GenerationParams] of one inference from the user [config].
///
/// Temperature stays at `0.0` in every mode so benchmark runs remain
/// reproducible and answers can be served from the cache.
GenerationParams generationParamsFromConfig(Config config) =>
    GenerationParams(
      maxTokens: config.llmMaxTokens,
      contextSize: config.llmContextSize,
      threads: config.llmThreads,
      numGpuLayers: config.llmNumGpuLayers,
      repeatPenalty: defaultRepeatPenalty,
    );
