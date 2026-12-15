/// Pure Dart domain layer for Edge Assistant.
library;

export 'package:domain/src/common/cancel_token.dart';
export 'package:domain/src/common/failure.dart';
export 'package:domain/src/common/result.dart';
export 'package:domain/src/common/uuid_v7.dart';
export 'package:domain/src/entities/answer.dart';
export 'package:domain/src/entities/command.dart';
export 'package:domain/src/entities/config.dart';
export 'package:domain/src/entities/device_state.dart';
export 'package:domain/src/entities/image_label.dart';
export 'package:domain/src/entities/intent.dart';
export 'package:domain/src/entities/measurement.dart';
export 'package:domain/src/entities/prompt.dart';
export 'package:domain/src/entities/provenance.dart';
export 'package:domain/src/entities/route_decision.dart';
export 'package:domain/src/entities/token.dart';
export 'package:domain/src/entities/transcript.dart';
export 'package:domain/src/entities/utterance.dart';
export 'package:domain/src/ports/cache_port.dart';
export 'package:domain/src/ports/config_port.dart';
export 'package:domain/src/ports/device_state_port.dart';
export 'package:domain/src/ports/intent_classifier_port.dart';
export 'package:domain/src/ports/llm_port.dart';
export 'package:domain/src/ports/metrics_port.dart';
export 'package:domain/src/ports/outbox_port.dart';
export 'package:domain/src/ports/phone_action_port.dart';
export 'package:domain/src/ports/remote_measurement_store_port.dart';
export 'package:domain/src/ports/speech_to_text_port.dart';
export 'package:domain/src/ports/text_to_speech_port.dart';
export 'package:domain/src/ports/vision_port.dart';
export 'package:domain/src/ports/wake_word_port.dart';
export 'package:domain/src/rules/phone_app_catalog.dart';
export 'package:domain/src/rules/privacy_policy.dart';
export 'package:domain/src/rules/routing_priority.dart';

/// Identifier of the domain package.
const String domainPackageName = 'domain';
