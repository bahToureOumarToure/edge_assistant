/// Settings bottom sheet for mode, engine threads, sync & demo state.
library;

import 'package:domain/domain.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ui/src/components/ea_badge.dart';
import 'package:ui/src/components/ea_glass_card.dart';
import 'package:ui/src/components/ea_pill_button.dart';
import 'package:ui/src/l10n/generated/ea_localizations.dart';
import 'package:ui/src/state/assistant_controller.dart';
import 'package:ui/src/state/ea_providers.dart';
import 'package:ui/src/state/settings_controller.dart';
import 'package:ui/src/theme/ea_theme.dart';

/// Opens the [SettingsSheet] modal bottom sheet.
Future<void> showSettingsSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: EaSize.sheetMaxWidth),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      barrierColor: Theme.of(context).colorScheme.scrim,
      elevation: 1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(EaRadius.l)),
      ),
      builder: (_) => const SettingsSheet(),
    );

/// Settings bottom sheet bound to [ConfigNotifier] & [SettingsController].
class SettingsSheet extends ConsumerWidget {
  /// Creates a [SettingsSheet].
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = EaLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final config = ref.watch(configControllerProvider);
    final deviceState = ref.watch(deviceStateControllerProvider);
    final pendingCount = ref.watch(pendingOutboxCountProvider);
    final lastSyncAt = ref.watch(lastSyncAtProvider);
    final settingsState = ref.watch(settingsControllerProvider);
    final settingsCtrl = ref.read(settingsControllerProvider.notifier);
    final assistantCtrl = ref.read(assistantControllerProvider.notifier);
    final hasDemoUpdater = ref.watch(demoDeviceStateUpdaterProvider) != null;
    final hasCloudProxy = ref.watch(cloudLlmPortProvider) != null;
    final hasWakeWord = ref.watch(wakeWordPortProvider) != null;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final lastSyncText = lastSyncAt == null
        ? l10n.settingsLastSyncNever
        : '${lastSyncAt.hour.toString().padLeft(2, '0')}:'
            '${lastSyncAt.minute.toString().padLeft(2, '0')}';

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          EaSpace.s5,
          EaSpace.s3,
          EaSpace.s5,
          EaSpace.s5 + bottomInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: EaSize.sheetHandleWidth,
                height: EaSize.sheetHandleHeight,
                decoration: BoxDecoration(
                  color: colors.outline,
                  borderRadius: BorderRadius.circular(EaRadius.pill),
                ),
              ),
            ),
            const SizedBox(height: EaSpace.s4),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                spacing: EaSpace.s2,
                runSpacing: EaSpace.s2,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(l10n.settingsTitle, style: textTheme.titleLarge),
                  EaModeBadge(mode: config.mode),
                ],
              ),
            ),
            const SizedBox(height: EaSpace.s4),
            Text(l10n.settingsModeSection, style: textTheme.titleSmall),
            const SizedBox(height: EaSpace.s2),
            EaGlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      l10n.settingsTestModeSwitch,
                      style: textTheme.titleMedium,
                    ),
                    subtitle: Text(
                      l10n.settingsTestModeSubtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    value: config.mode == AppMode.test,
                    onChanged: (value) =>
                        settingsCtrl.setTestMode(enabled: value),
                  ),
                  const SizedBox(height: EaSpace.s2),
                  EaPillButton(
                    label: l10n.actionRunBenchmark,
                    icon: Symbols.science_rounded,
                    variant: EaPillButtonVariant.secondary,
                    onPressed: () async {
                      await settingsCtrl.setTestMode(enabled: true);
                      if (context.mounted) Navigator.of(context).pop();
                      await assistantCtrl.runBenchmarkSeries();
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: EaSpace.s4),
            Text(l10n.settingsEngineSection, style: textTheme.titleSmall),
            const SizedBox(height: EaSpace.s2),
            EaGlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsThreadsLabel(config.llmThreads),
                    style: textTheme.titleMedium,
                  ),
                  Slider(
                    min: 2,
                    max: 8,
                    divisions: 6,
                    value: config.llmThreads.clamp(2, 8).toDouble(),
                    onChanged: (val) => settingsCtrl.setThreads(val.round()),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      l10n.settingsReduceMotionSwitch,
                      style: textTheme.titleMedium,
                    ),
                    subtitle: Text(
                      l10n.settingsReduceMotionSubtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    value: config.reduceMotion,
                    onChanged: (value) =>
                        settingsCtrl.setReduceMotion(enabled: value),
                  ),
                  if (hasWakeWord)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        l10n.settingsWakeWordSwitch,
                        style: textTheme.titleMedium,
                      ),
                      subtitle: Text(
                        l10n.settingsWakeWordSubtitle,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      value: config.wakeWordEnabled,
                      onChanged: (value) =>
                          settingsCtrl.setWakeWordEnabled(enabled: value),
                    ),
                ],
              ),
            ),
            const SizedBox(height: EaSpace.s4),
            Text(l10n.settingsSyncSection, style: textTheme.titleSmall),
            const SizedBox(height: EaSpace.s2),
            EaGlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.settingsPendingCountLabel(pendingCount),
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: EaSpace.s1),
                  Text(
                    l10n.settingsLastSyncLabel(lastSyncText),
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: EaSpace.s1),
                  Text(
                    hasCloudProxy
                        ? l10n.settingsCloudConfigured
                        : l10n.settingsCloudUnconfigured,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: EaSpace.s3),
                  Wrap(
                    spacing: EaSpace.s2,
                    runSpacing: EaSpace.s2,
                    children: [
                      EaPillButton(
                        label: l10n.actionSyncNow,
                        icon: Symbols.sync_rounded,
                        onPressed: settingsState.isSyncing
                            ? null
                            : settingsCtrl.syncNow,
                      ),
                      EaPillButton(
                        label: l10n.actionExportCsv,
                        icon: Symbols.download_rounded,
                        variant: EaPillButtonVariant.secondary,
                        onPressed: settingsCtrl.exportCsv,
                      ),
                    ],
                  ),
                  if (settingsState.feedback != null) ...[
                    const SizedBox(height: EaSpace.s2),
                    Text(
                      settingsState.feedback!.resolve(l10n),
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (hasDemoUpdater) ...[
              const SizedBox(height: EaSpace.s4),
              Text(l10n.settingsDemoEnvSection, style: textTheme.titleSmall),
              const SizedBox(height: EaSpace.s2),
              EaGlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.settingsNetworkLabel,
                      style: textTheme.labelMedium,
                    ),
                    const SizedBox(height: EaSpace.s2),
                    Wrap(
                      spacing: EaSpace.s2,
                      runSpacing: EaSpace.s2,
                      children: [
                        for (final net in NetworkType.values)
                          ChoiceChip(
                            label: Text(_networkLabel(l10n, net)),
                            selected: deviceState.network == net,
                            onSelected: (_) => settingsCtrl.setDemoNetwork(net),
                          ),
                      ],
                    ),
                    const SizedBox(height: EaSpace.s3),
                    Text(
                      l10n.settingsThermalLabel,
                      style: textTheme.labelMedium,
                    ),
                    const SizedBox(height: EaSpace.s2),
                    Wrap(
                      spacing: EaSpace.s2,
                      runSpacing: EaSpace.s2,
                      children: [
                        for (final therm in ThermalState.values)
                          ChoiceChip(
                            label: Text(_thermalLabel(l10n, therm)),
                            selected: deviceState.thermal == therm,
                            onSelected: (_) =>
                                settingsCtrl.setDemoThermal(therm),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _networkLabel(EaLocalizations l10n, NetworkType network) =>
      switch (network) {
        NetworkType.wifi => l10n.networkWifi,
        NetworkType.cellular => l10n.networkCellular,
        NetworkType.offline => l10n.networkOffline,
      };

  String _thermalLabel(EaLocalizations l10n, ThermalState thermal) =>
      switch (thermal) {
        ThermalState.normal => l10n.thermalNormal,
        ThermalState.warm => l10n.thermalWarm,
        ThermalState.hot => l10n.thermalHot,
      };
}
