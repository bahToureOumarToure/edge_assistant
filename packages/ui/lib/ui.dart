/// Design system and presentation layer for Edge Assistant.
library;

import 'package:application/application.dart';
import 'package:domain/domain.dart';

export 'package:ui/src/components/ea_badge.dart';
export 'package:ui/src/components/ea_bottom_nav.dart';
export 'package:ui/src/components/ea_glass_card.dart';
export 'package:ui/src/components/ea_halo_background.dart';
export 'package:ui/src/components/ea_icon_tile.dart';
export 'package:ui/src/components/ea_illustration.dart';
export 'package:ui/src/components/ea_metrics_row.dart';
export 'package:ui/src/components/ea_pill_button.dart';
export 'package:ui/src/components/ea_status_strip.dart';
export 'package:ui/src/components/ea_voice_orb.dart';
export 'package:ui/src/l10n/generated/ea_localizations.dart';
export 'package:ui/src/screens/assistant_screen.dart';
export 'package:ui/src/screens/edge_assistant_shell.dart';
export 'package:ui/src/screens/settings_sheet.dart';
export 'package:ui/src/screens/vision_screen.dart';
export 'package:ui/src/screens/why_local_sheet.dart';
export 'package:ui/src/state/assistant_controller.dart';
export 'package:ui/src/state/ea_feedback.dart';
export 'package:ui/src/state/ea_providers.dart';
export 'package:ui/src/state/settings_controller.dart';
export 'package:ui/src/state/vision_controller.dart';
export 'package:ui/src/theme/ea_formatters.dart';
export 'package:ui/src/theme/ea_theme.dart';

/// Identifier of the UI package.
const String uiPackageName = 'ui';

/// Returns the UI layer dependency summary for smoke verification in I0.
String describeUiLayer() =>
    '$uiPackageName -> $applicationPackageName ($domainPackageName)';
