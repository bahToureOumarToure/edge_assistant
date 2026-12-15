/// Chain-of-Responsibility handlers implementing routing rules 1 through 6.
library;

import 'package:application/src/routing/routing_context.dart';
import 'package:domain/domain.dart';

/// Base link in the routing chain of responsibility (section 3.4).
abstract class RoutingHandler {
  /// Creates a [RoutingHandler] forwarding unresolved decisions to [next].
  const new({this.next});

  /// Next handler in priority order.
  final RoutingHandler? next;

  /// The [RoutingRule] represented by this handler.
  RoutingRule get rule;

  /// Evaluates this handler and delegates to [next] if no decision is made.
  RouteDecision handle(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) {
    final updated = List<RoutingRule>.unmodifiable([...evaluatedRules, rule]);
    final decision = tryDecide(context, updated);
    if (decision != null) return decision;
    final successor = next;
    if (successor != null) {
      return successor.handle(context, updated);
    }
    return RouteDecision(
      target: RouteTarget.local,
      decisiveRule: RoutingRule.defaultLocal,
      reason: 'Exécution locale par défaut.',
      evaluatedRules: updated,
    );
  }

  /// Attempts to produce a [RouteDecision] for [context], or returns `null`.
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  );
}

/// Rule 1: Personal data or doubt always stays strictly local (US-A3).
final class PrivacyRoutingHandler extends RoutingHandler {
  /// Creates a [PrivacyRoutingHandler].
  const new({super.next});

  @override
  RoutingRule get rule => RoutingRule.privacy;

  @override
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) {
    if (!context.privacyAssessment.isSensitive) return null;
    return RouteDecision(
      target: RouteTarget.local,
      decisiveRule: RoutingRule.privacy,
      reason: context.privacyAssessment.reason,
      evaluatedRules: evaluatedRules,
      isPrivacyProtected: true,
    );
  }
}

/// Rule 2: Benchmark test mode runs queries on both local and cloud (US-A7).
final class TestModeRoutingHandler extends RoutingHandler {
  /// Creates a [TestModeRoutingHandler].
  const new({super.next});

  @override
  RoutingRule get rule => RoutingRule.testMode;

  @override
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) {
    if (context.config.mode != AppMode.test) return null;
    if (!context.deviceState.isCloudReachable) return null;
    return RouteDecision(
      target: RouteTarget.both,
      decisiveRule: RoutingRule.testMode,
      reason: 'Mode test : exécution locale et cloud.',
      evaluatedRules: evaluatedRules,
    );
  }
}

/// Rule 3: Offline, open circuit breaker or unconfigured cloud forces local
/// execution.
final class AvailabilityRoutingHandler extends RoutingHandler {
  /// Creates an [AvailabilityRoutingHandler].
  const new({super.next});

  @override
  RoutingRule get rule => RoutingRule.availability;

  @override
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) {
    if (!context.deviceState.hasNetwork) {
      return RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.availability,
        reason: 'Hors ligne : exécution locale.',
        evaluatedRules: evaluatedRules,
      );
    }
    if (context.deviceState.isCloudCircuitOpen) {
      return RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.availability,
        reason: 'Cloud indisponible (disjoncteur ouvert) : repli local.',
        evaluatedRules: evaluatedRules,
      );
    }
    if (!context.deviceState.isCloudConfigured) {
      return RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.availability,
        reason: 'Cloud non configuré sur le serveur : exécution locale.',
        evaluatedRules: evaluatedRules,
      );
    }
    return null;
  }
}

/// Rule 4: Warm or hot device offloads to cloud when network is available.
final class ThermalRoutingHandler extends RoutingHandler {
  /// Creates a [ThermalRoutingHandler].
  const new({super.next});

  @override
  RoutingRule get rule => RoutingRule.thermal;

  @override
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) {
    if (!context.deviceState.isWarmOrHot) return null;
    if (!context.deviceState.hasNetwork ||
        context.deviceState.isCloudCircuitOpen) {
      return null;
    }
    return RouteDecision(
      target: RouteTarget.cloud,
      decisiveRule: RoutingRule.thermal,
      reason: 'Appareil chaud : déport vers le cloud.',
      evaluatedRules: evaluatedRules,
    );
  }
}

/// Rule 5: Long or multi-part questions offload to cloud using `Config` limits.
final class ComplexityRoutingHandler extends RoutingHandler {
  /// Creates a [ComplexityRoutingHandler].
  const new({super.next});

  static final RegExp _questionMarkPattern = RegExp(r'\?');

  @override
  RoutingRule get rule => RoutingRule.complexity;

  @override
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) {
    if (!context.deviceState.hasNetwork ||
        context.deviceState.isCloudCircuitOpen) {
      return null;
    }
    final text = context.utterance.text.trim();
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final questionCount = _questionMarkPattern.allMatches(text).length;

    final isComplex =
        text.length >= context.config.complexityCharThreshold ||
        words >= context.config.complexityWordThreshold ||
        questionCount >= 2;
    if (!isComplex) return null;

    return RouteDecision(
      target: RouteTarget.cloud,
      decisiveRule: RoutingRule.complexity,
      reason: 'Question complexe : déport vers le cloud.',
      evaluatedRules: evaluatedRules,
    );
  }
}

/// Rule 6: Default fallback to local execution.
final class DefaultLocalRoutingHandler extends RoutingHandler {
  /// Creates a [DefaultLocalRoutingHandler].
  const new();

  @override
  RoutingRule get rule => RoutingRule.defaultLocal;

  @override
  RouteDecision? tryDecide(
    RoutingContext context,
    List<RoutingRule> evaluatedRules,
  ) =>
      RouteDecision(
        target: RouteTarget.local,
        decisiveRule: RoutingRule.defaultLocal,
        reason: 'Exécution locale par défaut.',
        evaluatedRules: evaluatedRules,
      );
}
