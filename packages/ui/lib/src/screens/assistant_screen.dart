/// Primary voice & text assistant screen (US-A1 to US-A7, US-T2).
library;

import 'dart:async';

import 'package:domain/domain.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ui/src/components/ea_badge.dart';
import 'package:ui/src/components/ea_glass_card.dart';
import 'package:ui/src/components/ea_halo_background.dart';
import 'package:ui/src/components/ea_icon_tile.dart';
import 'package:ui/src/components/ea_illustration.dart';
import 'package:ui/src/components/ea_pill_button.dart';
import 'package:ui/src/components/ea_status_strip.dart';
import 'package:ui/src/components/ea_voice_orb.dart';
import 'package:ui/src/l10n/generated/ea_localizations.dart';
import 'package:ui/src/screens/settings_sheet.dart';
import 'package:ui/src/screens/why_local_sheet.dart';
import 'package:ui/src/state/assistant_controller.dart';
import 'package:ui/src/state/ea_feedback.dart';
import 'package:ui/src/state/ea_providers.dart';
import 'package:ui/src/theme/ea_theme.dart';

/// Main assistant tab displaying conversation cards, voice orb, and controls.
class AssistantScreen extends ConsumerStatefulWidget {
  /// Creates an [AssistantScreen].
  const new({
    this.isKeyboardOpenOverride,
    super.key,
  });

  /// Optional soft-keyboard flag forwarded by `EdgeAssistantShell` before
  /// `Scaffold` consumes `viewInsets.bottom`.
  final bool? isKeyboardOpenOverride;

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen>
    with WidgetsBindingObserver {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isResumed = state == AppLifecycleState.resumed;
    ref
        .read(assistantControllerProvider.notifier)
        .setForegroundActive(isForeground: isResumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (target > _scrollController.offset) {
        _scrollController.jumpTo(target);
      }
    });
  }

  void _sendInput() {
    final text = _inputController.text;
    if (text.trim().isEmpty) return;
    _inputController.clear();
    unawaited(ref.read(assistantControllerProvider.notifier).submitText(text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = EaLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final state = ref.watch(assistantControllerProvider);
    final controller = ref.read(assistantControllerProvider.notifier);
    final deviceState = ref.watch(deviceStateControllerProvider);
    final config = ref.watch(configControllerProvider);
    final pendingSync = ref.watch(pendingOutboxCountProvider);

    ref.listen<AssistantState>(assistantControllerProvider, (previous, next) {
      final prevLen = previous?.entries.length ?? 0;
      final nextLen = next.entries.length;
      final prevLastText =
          prevLen > 0 ? previous!.entries.last.text.length : 0;
      final nextLastText = nextLen > 0 ? next.entries.last.text.length : 0;
      if (nextLen > prevLen ||
          (nextLen > 0 && nextLen == prevLen && nextLastText > prevLastText)) {
        _scrollToBottom();
      }
    });

    final isBusy =
        state.phase == EaOrbPhase.generating ||
        state.phase == EaOrbPhase.listening;

    return EaHaloBackground(
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
            final isKeyboardOpen =
                (widget.isKeyboardOpenOverride ?? false) ||
                    viewInsetsBottom > 0;
            final isNarrow =
                constraints.maxWidth < EaSize.compactWidthBreakpoint;
            final isWide = constraints.maxWidth >= EaSize.wideBreakpointWidth;
            final isShort =
                constraints.maxHeight < EaSize.compactHeightBreakpoint;
            final isDenseHeight =
                constraints.maxHeight < EaSize.wideBreakpointWidth;
            final isLandscapeSplit = isShort &&
                !isKeyboardOpen &&
                constraints.maxWidth >= EaSize.landscapeBreakpointWidth;
            final horizontalPadding =
                isNarrow ? EaSpace.s3 : (isWide ? EaSpace.s6 : EaSpace.s4);
            final verticalGap = isShort ? EaSpace.s2 : EaSpace.s3;
            final compactHeader = isShort || isKeyboardOpen;
            final compactNotices = isShort || isKeyboardOpen;

            final notices = _buildNotices(
              context: context,
              l10n: l10n,
              colors: colors,
              textTheme: textTheme,
              state: state,
              controller: controller,
              deviceState: deviceState,
            );

            final inlineHeaderNotices = compactNotices && notices.isNotEmpty;
            final Widget feed;
            if (state.entries.isEmpty) {
              feed = _EmptyAssistantView(
                onQuickPrompt: controller.submitText,
                compact: compactHeader,
                hideIllustration: isKeyboardOpen && isShort,
                headerNotices:
                    (!isLandscapeSplit && inlineHeaderNotices) ? notices : null,
              );
            } else if (!isLandscapeSplit && inlineHeaderNotices) {
              feed = ListView.separated(
                controller: _scrollController,
                itemCount: state.entries.length + 1,
                separatorBuilder: (_, _) => SizedBox(height: verticalGap),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: notices,
                    );
                  }
                  final entry = state.entries[index - 1];
                  return _EntryBubble(
                    key: ValueKey(entry.id),
                    entry: entry,
                  );
                },
              );
            } else {
              feed = ListView.separated(
                controller: _scrollController,
                itemCount: state.entries.length,
                separatorBuilder: (_, _) => SizedBox(height: verticalGap),
                itemBuilder: (context, index) => _EntryBubble(
                  key: ValueKey(state.entries[index].id),
                  entry: state.entries[index],
                ),
              );
            }

            final inputRow = Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputController,
                    enabled: !isBusy,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendInput(),
                    style: textTheme.bodyMedium,
                    decoration: InputDecoration(
                      hintText: l10n.assistantInputHint,
                      filled: true,
                      fillColor: colors.surfaceContainerLow,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: EaSpace.s4,
                        vertical: EaSpace.s3,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(EaRadius.pill),
                        borderSide: BorderSide(color: colors.outlineVariant),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(EaRadius.pill),
                        borderSide: BorderSide(color: colors.outlineVariant),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: EaSpace.s2),
                EaIconTile(
                  icon: Symbols.send_rounded,
                  semanticLabel: l10n.actionSend,
                  onTap: isBusy ? null : _sendInput,
                ),
                if (isKeyboardOpen) ...[
                  const SizedBox(width: EaSpace.s2),
                  EaIconTile(
                    icon: isBusy ? Symbols.close_rounded : Symbols.mic_rounded,
                    semanticLabel:
                        isBusy ? l10n.actionCancel : l10n.actionSpeak,
                    onTap: isBusy
                        ? controller.cancelActive
                        : controller.toggleVoice,
                  ),
                ],
                if (state.entries.isNotEmpty && !isBusy) ...[
                  const SizedBox(width: EaSpace.s2),
                  EaIconTile(
                    icon: Symbols.delete_sweep_rounded,
                    semanticLabel: l10n.actionClearConversation,
                    onTap: controller.clearConversation,
                  ),
                ],
              ],
            );

            final voiceControls = Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                EaVoiceOrb(
                  phase: state.phase,
                  provenance: state.activeProvenance,
                  reduceMotion: config.reduceMotion,
                  diameter: isDenseHeight ? EaSize.orbCompact : EaSize.orb,
                  showLabel: !isShort || isLandscapeSplit,
                  onTap: controller.toggleVoice,
                ),
                if (isBusy) ...[
                  SizedBox(height: isShort ? EaSpace.s1 : EaSpace.s2),
                  EaPillButton(
                    label: l10n.actionCancel,
                    icon: Symbols.close_rounded,
                    variant: EaPillButtonVariant.secondary,
                    onPressed: controller.cancelActive,
                  ),
                ] else if (state.isWakeWordActive &&
                    (!isShort || isLandscapeSplit)) ...[
                  SizedBox(height: isShort ? EaSpace.s1 : EaSpace.s2),
                  Text(
                    l10n.wakeWordListeningHint,
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            );

            final maxFrameWidth = isLandscapeSplit
                ? EaSize.contentMaxWidth + EaSize.landscapeSidePanelWidth
                : EaSize.contentMaxWidth;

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
                                child: Column(
                                  children: [
                                    if (notices.isNotEmpty) ...[
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxHeight:
                                              constraints.maxHeight * 0.28,
                                        ),
                                        child: SingleChildScrollView(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: notices,
                                          ),
                                        ),
                                      ),
                                      SizedBox(height: verticalGap),
                                    ],
                                    Expanded(child: feed),
                                    if (state.liveTranscript.isNotEmpty) ...[
                                      const SizedBox(height: EaSpace.s2),
                                      _LiveTranscriptCard(
                                        transcript: state.liveTranscript,
                                        style: textTheme.bodyLarge,
                                      ),
                                    ],
                                    SizedBox(height: verticalGap),
                                    inputRow,
                                    SizedBox(height: verticalGap),
                                  ],
                                ),
                              ),
                              const SizedBox(width: EaSpace.s4),
                              SizedBox(
                                width: EaSize.landscapeSidePanelWidth,
                                child: Center(
                                  child: SingleChildScrollView(
                                    child: voiceControls,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        if (!compactNotices && notices.isNotEmpty)
                          if (isDenseHeight)
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: constraints.maxHeight * 0.22,
                              ),
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: notices,
                                ),
                              ),
                            )
                          else
                            ...notices,
                        SizedBox(height: verticalGap),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(child: feed),
                              if (compactHeader &&
                                  state.liveTranscript.isNotEmpty) ...[
                                const SizedBox(height: EaSpace.s2),
                                _LiveTranscriptCard(
                                  transcript: state.liveTranscript,
                                  style: textTheme.bodyLarge,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (!compactHeader &&
                            state.liveTranscript.isNotEmpty) ...[
                          const SizedBox(height: EaSpace.s2),
                          _LiveTranscriptCard(
                            transcript: state.liveTranscript,
                            style: textTheme.bodyLarge,
                          ),
                        ],
                        SizedBox(height: verticalGap),
                        inputRow,
                        if (!isKeyboardOpen) ...[
                          SizedBox(height: verticalGap),
                          voiceControls,
                        ],
                        SizedBox(height: verticalGap),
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

  List<Widget> _buildNotices({
    required BuildContext context,
    required EaLocalizations l10n,
    required ColorScheme colors,
    required TextTheme textTheme,
    required AssistantState state,
    required AssistantController controller,
    required DeviceState deviceState,
  }) {
    return [
      if (!state.isModelLoaded) ...[
        const SizedBox(height: EaSpace.s2),
        EaGlassCard(
          padding: const EdgeInsets.symmetric(
            horizontal: EaSpace.s3,
            vertical: EaSpace.s2,
          ),
          child: Row(
            children: [
              Expanded(
                child: EaStatusBadge(
                  kind: state.modelLoadError != null && !state.isPreloadingModel
                      ? EaStatusKind.error
                      : EaStatusKind.warning,
                  label: state.modelLoadError != null &&
                          !state.isPreloadingModel
                      ? state.modelLoadError!
                      : l10n.statusModelLoading,
                ),
              ),
              if (state.modelLoadError != null && !state.isPreloadingModel) ...[
                const SizedBox(width: EaSpace.s2),
                Semantics(
                  button: true,
                  label: l10n.actionRetry,
                  child: InkWell(
                    onTap: () => unawaited(controller.preloadModel()),
                    borderRadius: BorderRadius.circular(EaRadius.pill),
                    splashFactory: InkRipple.splashFactory,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: EaSize.touch,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: EaSpace.s2,
                        ),
                        child: Center(
                          child: Text(
                            l10n.actionRetry,
                            style: textTheme.labelLarge?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
      if (deviceState.network == NetworkType.offline) ...[
        const SizedBox(height: EaSpace.s2),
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
                  l10n.statusOfflineNotice,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      if (state.statusBanner != null) ...[
        const SizedBox(height: EaSpace.s2),
        EaGlassCard(
          padding: const EdgeInsets.symmetric(
            horizontal: EaSpace.s3,
            vertical: EaSpace.s2,
          ),
          child: Row(
            children: [
              Expanded(
                child: EaStatusBadge(
                  kind: EaStatusKind.success,
                  label: state.statusBanner!.resolve(l10n),
                ),
              ),
            ],
          ),
        ),
      ],
    ];
  }
}

class _LiveTranscriptCard extends StatelessWidget {
  const new({
    required this.transcript,
    required this.style,
  });

  final String transcript;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return EaGlassCard(
      padding: const EdgeInsets.symmetric(
        horizontal: EaSpace.s3,
        vertical: EaSpace.s2,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          transcript,
          style: style,
        ),
      ),
    );
  }
}

class _EmptyAssistantView extends StatelessWidget {
  const new({
    required this.onQuickPrompt,
    this.compact = false,
    this.hideIllustration = false,
    this.headerNotices,
  });

  final ValueChanged<String> onQuickPrompt;
  final bool compact;
  final bool hideIllustration;
  final List<Widget>? headerNotices;

  @override
  Widget build(BuildContext context) {
    final l10n = EaLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final prompts = [
      l10n.quickPromptEdge,
      l10n.quickPromptCommand,
      l10n.quickPromptPrivacy,
    ];

    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (headerNotices != null && headerNotices!.isNotEmpty) ...[
              ...headerNotices!,
              SizedBox(height: compact ? EaSpace.s2 : EaSpace.s3),
            ],
            if (hideIllustration) ...[
              Text(
                l10n.assistantEmptyTitle,
                style: textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: EaSpace.s1),
              Text(
                l10n.assistantEmptySubtitle,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ] else
              EaIllustration(
                asset: EaIllustrationAsset.profilMateriel,
                title: l10n.assistantEmptyTitle,
                subtitle: l10n.assistantEmptySubtitle,
                size: EaSize.illustrationS,
              ),
            SizedBox(height: compact ? EaSpace.s2 : EaSpace.s4),
            Wrap(
              spacing: EaSpace.s2,
              runSpacing: EaSpace.s2,
              alignment: WrapAlignment.center,
              children: [
                for (final prompt in prompts)
                  Semantics(
                    button: true,
                    label: prompt,
                    child: InkWell(
                      onTap: () => onQuickPrompt(prompt),
                      borderRadius: BorderRadius.circular(EaRadius.pill),
                      splashFactory: InkRipple.splashFactory,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: EaSize.touch,
                        ),
                        child: Center(
                          widthFactor: 1,
                          child: Container(
                            constraints: const BoxConstraints(
                              minHeight: EaSize.tagHeight,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: EaSpace.s3,
                              vertical: EaSpace.s1,
                            ),
                            decoration: BoxDecoration(
                              borderRadius:
                                  BorderRadius.circular(EaRadius.pill),
                              border: Border.all(color: colors.outline),
                            ),
                            child: Center(
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Text(
                                prompt,
                                style: textTheme.labelMedium,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryBubble extends StatelessWidget {
  const new({
    required this.entry,
    super.key,
  });

  final ConversationEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = EaLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    switch (entry.kind) {
      case AssistantEntryKind.userUtterance:
        return Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: EaSize.userBubbleMaxWidth,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: EaSpace.s4,
                vertical: EaSpace.s3,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(EaRadius.m),
              ),
              child: Text(entry.text, style: textTheme.bodyMedium),
            ),
          ),
        );
      case AssistantEntryKind.assistantAnswer:
        final answer = entry.answer;
        final isPrivacy = entry.routeDecision?.isPrivacyProtected ?? false;
        return EaGlassCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.text.isEmpty ? '…' : entry.text,
                style: textTheme.bodyLarge,
              ),
              const SizedBox(height: EaSpace.s3),
              Wrap(
                spacing: EaSpace.s2,
                runSpacing: EaSpace.s2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (entry.provenance != null)
                    EaProvenanceBadge(
                      provenance: entry.provenance!,
                      latencyMs: answer?.firstTokenMs,
                    ),
                  if (isPrivacy) const EaPrivacyBadge(),
                  if (answer != null)
                    Semantics(
                      button: true,
                      label: l10n.actionWhyLocal,
                      child: InkWell(
                        onTap: () => unawaited(
                          showWhyLocalSheet(context, answer: answer),
                        ),
                        borderRadius: BorderRadius.circular(EaRadius.pill),
                        splashFactory: InkRipple.splashFactory,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: EaSize.touch,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: EaSpace.s2,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Symbols.info_rounded,
                                  size: EaSize.iconS,
                                  color: colors.onSurfaceVariant,
                                  weight: 300,
                                  grade: -25,
                                  fill: 0,
                                ),
                                const SizedBox(width: EaSpace.s1),
                                Flexible(
                                  child: Text(
                                    l10n.actionWhyLocal,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      case AssistantEntryKind.commandResult:
        return EaGlassCard(
          child: Row(
            children: [
              const EaIconTile(icon: Symbols.tune_rounded),
              const SizedBox(width: EaSpace.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EaStatusBadge(
                      kind: EaStatusKind.success,
                      label: l10n.commandExecutedLabel,
                    ),
                    const SizedBox(height: EaSpace.s1),
                    Text(entry.text, style: textTheme.bodyMedium),
                  ],
                ),
              ),
            ],
          ),
        );
      case AssistantEntryKind.errorNotice:
        return EaGlassCard(
          child: Row(
            children: [
              Expanded(
                child: EaStatusBadge(
                  kind: EaStatusKind.error,
                  label: switch (entry.failure) {
                    final Failure failure => localizeFailure(l10n, failure),
                    null => entry.text,
                  },
                ),
              ),
            ],
          ),
        );
    }
  }
}
