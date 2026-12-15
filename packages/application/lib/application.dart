/// Application layer (use cases, routing, and voice pipeline) for
/// Edge Assistant.
library;

import 'package:domain/domain.dart';

export 'package:application/src/pipeline/sentence_splitter.dart';
export 'package:application/src/pipeline/speech_text_sanitizer.dart';
export 'package:application/src/pipeline/voice_pipeline.dart';
export 'package:application/src/routing/request_router.dart';
export 'package:application/src/routing/routing_context.dart';
export 'package:application/src/routing/routing_handler.dart';
export 'package:application/src/routing/routing_strategy.dart';
export 'package:application/src/use_cases/ask_question.dart';
export 'package:application/src/use_cases/classify_image.dart';
export 'package:application/src/use_cases/execute_command.dart';
export 'package:application/src/use_cases/generation_defaults.dart';
export 'package:application/src/use_cases/run_benchmark.dart';
export 'package:application/src/use_cases/sync_measurements.dart';

/// Identifier of the application package.
const String applicationPackageName = 'application';

/// Returns the dependency summary for smoke verification in I0.
String describeApplicationLayer() =>
    '$applicationPackageName -> $domainPackageName';
