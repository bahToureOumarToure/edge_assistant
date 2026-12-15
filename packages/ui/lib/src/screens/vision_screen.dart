/// Image classification screen wired to `ClassifyImage` & `VisionPort`.
library;

import 'dart:async';

import 'package:domain/domain.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ui/src/components/ea_badge.dart';
import 'package:ui/src/components/ea_glass_card.dart';
import 'package:ui/src/components/ea_halo_background.dart';
import 'package:ui/src/components/ea_illustration.dart';
import 'package:ui/src/components/ea_pill_button.dart';
import 'package:ui/src/components/ea_status_strip.dart';
import 'package:ui/src/l10n/generated/ea_localizations.dart';
import 'package:ui/src/screens/settings_sheet.dart';
import 'package:ui/src/state/ea_feedback.dart';
import 'package:ui/src/state/ea_providers.dart';
import 'package:ui/src/state/vision_controller.dart';
import 'package:ui/src/theme/ea_formatters.dart';
import 'package:ui/src/theme/ea_theme.dart';

/// Vision tab classifying a photo on-device or via cloud (US-V1, US-V2).
class VisionScreen extends ConsumerWidget {
  /// Creates a [VisionScreen].
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ea = context.ea;
    final l10n = EaLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final state = ref.watch(visionControllerProvider);
    final controller = ref.read(visionControllerProvider.notifier);
    final deviceState = ref.watch(deviceStateControllerProvider);
    final config = ref.watch(configControllerProvider);
    final pendingSync = ref.watch(pendingOutboxCountProvider);
    final hasNativePicker = ref.watch(visionImagePickerProvider) != null;
    final isDemoVision = ref.watch(isDemoVisionPortProvider);
    // No cloud vision port wired in this build: never offer a switch that
    // would silently do nothing.
    final hasCloudVision = ref.watch(cloudVisionPortProvider) != null;
    final isOffline = deviceState.network == NetworkType.offline;

    return EaHaloBackground(
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow =
                constraints.maxWidth < EaSize.compactWidthBreakpoint;
            final isWide = constraints.maxWidth >= EaSize.wideBreakpointWidth;
            final isShort =
                constraints.maxHeight < EaSize.compactHeightBreakpoint;
            final compactNotices =
                constraints.maxHeight < EaSize.wideBreakpointWidth;
            final isLandscapeSplit = isShort &&
                constraints.maxWidth >= EaSize.landscapeBreakpointWidth;
            final horizontalPadding =
                isNarrow ? EaSpace.s3 : (isWide ? EaSpace.s6 : EaSpace.s4);
            final verticalGap = isShort ? EaSpace.s2 : EaSpace.s3;
            final maxFrameWidth = isLandscapeSplit
                ? EaSize.contentMaxWidth + EaSize.landscapeSidePanelWidth
                : EaSize.contentMaxWidth;

            final notices = <Widget>[
              if (isDemoVision) ...[
                SizedBox(height: verticalGap),
                EaGlassCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: EaSpace.s3,
                    vertical: EaSpace.s2,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.visionDemoPortNotice,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (isOffline) ...[
                SizedBox(height: verticalGap),
                EaGlassCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: EaSpace.s3,
                    vertical: EaSpace.s2,
                  ),
                  child: Row(
                    children: [
                      EaNetworkBadge(network: deviceState.network),
                      const SizedBox(width: EaSpace.s2),
                      Expanded(
                        child: Text(
                          l10n.visionOfflineNotice,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ];

            final mainVisualCard = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (deviceState.thermal == ThermalState.hot) ...[
                  EaIllustration(
                    asset: EaIllustrationAsset.thermiqueChaud,
                    title: l10n.settingsThermalHotTitle,
                    size: EaSize.illustrationS,
                  ),
                  SizedBox(height: isShort ? EaSpace.s2 : EaSpace.s4),
                ],
                if (state.failure != null)
                  EaGlassCard(
                    child: Column(
                      children: [
                        EaIllustration(
                          asset: EaIllustrationAsset.erreur,
                          title: localizeFailure(l10n, state.failure!),
                          size: EaSize.illustrationS,
                        ),
                      ],
                    ),
                  )
                else if (state.lastLabel != null)
                  _VisionResultCard(
                    label: state.lastLabel!,
                    image: state.lastImage,
                  )
                else
                  EaIllustration(
                    asset: EaIllustrationAsset.vision,
                    title: l10n.visionEmptyTitle,
                    subtitle: l10n.visionEmptySubtitle,
                    size: isShort ? EaSize.illustrationS : EaSize.illustrationM,
                  ),
              ],
            );

            final Widget cloudSwitchCard = hasCloudVision
                ? EaGlassCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: EaSpace.s4,
                      vertical: EaSpace.s2,
                    ),
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        l10n.visionPreferCloudLabel,
                        style: textTheme.bodyMedium,
                      ),
                      value: !isOffline && state.preferCloud,
                      onChanged: isOffline
                          ? null
                          : (val) => controller.setPreferCloud(
                                value: val,
                              ),
                    ),
                  )
                : EaGlassCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: EaSpace.s4,
                      vertical: EaSpace.s3,
                    ),
                    child: Text(
                      l10n.visionCloudUnavailableNote,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  );

            final actionButtons = Wrap(
              spacing: EaSpace.s2,
              runSpacing: EaSpace.s2,
              alignment: WrapAlignment.center,
              children: [
                EaPillButton(
                  label: state.isClassifying
                      ? l10n.visionLoadingLabel
                      : l10n.actionClassifyPhoto,
                  icon: Symbols.photo_camera_rounded,
                  onPressed: state.isClassifying
                      ? null
                      : () => unawaited(controller.classify()),
                ),
                if (hasNativePicker)
                  EaPillButton(
                    label: l10n.actionPickGallery,
                    icon: Symbols.photo_library_rounded,
                    variant: EaPillButtonVariant.secondary,
                    onPressed: state.isClassifying
                        ? null
                        : () => unawaited(
                              controller.classify(
                                null,
                                VisionImageSource.gallery,
                              ),
                            ),
                  ),
              ],
            );

            final serverDurationNote = state.lastLabel?.serverDurationMs == null
                ? null
                : Text(
                    '${l10n.metricServerDuration} : '
                    '${EaFormatters.formatDuration(
                      state.lastLabel!.serverDurationMs!,
                    )}',
                    style: ea.metricSmall.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  );

            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxFrameWidth),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                  child: Column(
                    children: [
                      SizedBox(height: verticalGap),
                      EaStatusStrip(
                        deviceState: deviceState,
                        mode: config.mode,
                        pendingSyncCount: pendingSync,
                        onOpenSettings: () =>
                            unawaited(showSettingsSheet(context)),
                      ),
                      if (isLandscapeSplit) ...[
                        SizedBox(height: verticalGap),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ...notices,
                                      if (notices.isNotEmpty)
                                        SizedBox(height: verticalGap),
                                      mainVisualCard,
                                      SizedBox(height: verticalGap),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: EaSpace.s4),
                              SizedBox(
                                width: EaSize.landscapeSidePanelWidth,
                                child: Center(
                                  child: SingleChildScrollView(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        cloudSwitchCard,
                                        SizedBox(height: verticalGap),
                                        actionButtons,
                                        if (serverDurationNote != null) ...[
                                          SizedBox(height: verticalGap),
                                          serverDurationNote,
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        if (!compactNotices) ...notices,
                        Expanded(
                          child: Center(
                            child: SingleChildScrollView(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (compactNotices) ...[
                                    ...notices,
                                    if (notices.isNotEmpty)
                                      SizedBox(height: verticalGap),
                                  ],
                                  mainVisualCard,
                                  SizedBox(
                                    height: isShort ? EaSpace.s2 : EaSpace.s4,
                                  ),
                                  cloudSwitchCard,
                                ],
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: verticalGap),
                        actionButtons,
                        SizedBox(height: isShort ? EaSpace.s2 : EaSpace.s4),
                        if (serverDurationNote != null) ...[
                          serverDurationNote,
                          const SizedBox(height: EaSpace.s2),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

String _describeCandidate(ImageLabelCandidate candidate) =>
    '${candidate.label} (${EaFormatters.formatPercent(candidate.confidence)})';

class _VisionResultCard extends StatelessWidget {
  const new({
    required this.label,
    this.image,
  });

  final ImageLabel label;
  final ImageBytes? image;

  @override
  Widget build(BuildContext context) {
    final ea = context.ea;
    final l10n = EaLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final showThumbnail = image != null && image!.bytes.length > 32;

    return EaGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showThumbnail) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(EaRadius.s),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: EaSize.visionThumbnailMaxHeight,
                ),
                child: Image.memory(
                  image!.bytes,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
            const SizedBox(height: EaSpace.s3),
          ],
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: EaSpace.s2,
              runSpacing: EaSpace.s2,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(label.label, style: textTheme.headlineSmall),
                EaProvenanceBadge(
                  provenance: label.provenance,
                  latencyMs: label.latencyMs,
                ),
              ],
            ),
          ),
          const SizedBox(height: EaSpace.s4),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: EaSpace.s4,
              runSpacing: EaSpace.s2,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.visionConfidenceLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      EaFormatters.formatPercent(label.confidence),
                      style: ea.metricLarge,
                    ),
                  ],
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      l10n.visionLatencyLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      EaFormatters.formatDuration(label.latencyMs),
                      style: ea.metricMedium,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (label.isUncertain) ...[
            const SizedBox(height: EaSpace.s3),
            Text(
              l10n.visionUncertainNote,
              style: textTheme.bodyMedium?.copyWith(color: ea.warning),
            ),
          ],
          if (label.alternatives.isNotEmpty) ...[
            const SizedBox(height: EaSpace.s2),
            Text(
              l10n.visionAlternativesLabel(
                label.alternatives.map(_describeCandidate).join(', '),
              ),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: EaSpace.s3),
          Text(
            '${l10n.visionModelLabel} · ${label.modelName}',
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
