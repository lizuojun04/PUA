import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../pets/pet_signals.dart' show petTakesWhaleProvider;
import '../../state/slim_mode_state.dart' show SlimFeature;
import '../../ui_config/ui_config.dart' show UiHideItem, uiHiddenProvider;
import '../common/expand_reveal.dart';
import '../common/fade_in.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'empty_actions.dart';
import 'widgets/stream_row.dart' show StreamChevron;
import 'widgets/whale_tail.dart';

class ChatSuggestion {
  const ChatSuggestion(this.icon, String label, String prompt, {this._detail, this.tint = SuggestionTint.blue})
    : _label = label,
      _prompt = prompt,
      _defaultIndex = null;

  const ChatSuggestion._default(this.icon, this._defaultIndex, this.tint)
    : _label = null,
      _prompt = null,
      _detail = null;

  final IconData icon;
  final SuggestionTint tint;
  final String? _label;
  final String? _prompt;
  final String? _detail;
  final int? _defaultIndex;

  String get label =>
      _label ??
      switch (_defaultIndex) {
        0 => appL10n.viewSuggestWorkspace,
        1 => appL10n.viewSuggestWordCount,
        2 => appL10n.viewSuggestNode,
        _ => appL10n.viewSuggestGit,
      };

  String? get detail => _defaultIndex == null
      ? _detail
      : switch (_defaultIndex) {
          0 => appL10n.viewSuggestWorkspaceHint,
          1 => appL10n.viewSuggestWordCountHint,
          2 => appL10n.viewSuggestNodeHint,
          _ => appL10n.viewSuggestGitHint,
        };

  String get prompt =>
      _prompt ??
      switch (_defaultIndex) {
        0 => appL10n.viewSuggestWorkspacePrompt,
        1 => appL10n.viewSuggestWordCountPrompt,
        2 => appL10n.viewSuggestNodePrompt,
        _ => appL10n.viewSuggestGitPrompt,
      };
}

const defaultSuggestions = <ChatSuggestion>[
  ChatSuggestion._default(AppIcons.folderOpen, 0, SuggestionTint.teal),
  ChatSuggestion._default(AppIcons.code, 1, SuggestionTint.violet),
  ChatSuggestion._default(AppIcons.terminal, 2, SuggestionTint.amber),
  ChatSuggestion._default(AppIcons.tip, 3, SuggestionTint.blue),
];

List<String> defaultTips({Set<SlimFeature> hidden = const {}}) {
  if (isDesktop) {
    return [
      appL10n.desktopTipSteer,
      appL10n.viewTipMidRun,
      appL10n.viewTipSlash,
      appL10n.viewTipMention,
      appL10n.desktopTipReplyMenu,
      appL10n.desktopTipEditResend,
      appL10n.viewTipQuote,
      appL10n.viewTipTitleDetails,
      appL10n.viewTipContextRing,
      appL10n.desktopTipDrawerMenu,
      appL10n.desktopTipSearch,
      appL10n.viewTipSearch,
      appL10n.viewTipModelHere,
      appL10n.viewTipActivityStrip,
      appL10n.viewTipQueuedRecall,
      appL10n.desktopTipShortcuts,
      appL10n.viewTipChartDrag,
      appL10n.desktopTipCopyPath,
      appL10n.viewTipAnswerInline,
      appL10n.viewTipWallpaper,
    ];
  }
  return [
    appL10n.viewTipSteer,
    appL10n.viewTipMidRun,
    appL10n.viewTipSlash,
    appL10n.viewTipMention,
    appL10n.viewTipReplyMenu,
    appL10n.viewTipEditResend,
    appL10n.viewTipQuote,
    appL10n.viewTipTitleDetails,
    appL10n.viewTipContextRing,
    appL10n.viewTipDrawerMenu,
    appL10n.viewTipSearch,
    appL10n.viewTipSettingsSearch,
    appL10n.viewTipModelHere,
    appL10n.viewTipQuickPanel,
    appL10n.viewTipFolderNewChat,
    appL10n.viewTipSwitchHost,
    appL10n.viewTipPasteImage,
    appL10n.viewTipLauncher,
    if (!hidden.contains(SlimFeature.pets)) ...[appL10n.viewTipPetBubble, appL10n.viewTipPetPlay],
    appL10n.viewTipActivityStrip,
    appL10n.viewTipImageZoom,
    appL10n.viewTipQueuedRecall,
    appL10n.viewTipKeyboard,
    appL10n.viewTipShareIn,
    appL10n.viewTipShareSelect,
    appL10n.viewTipChartDrag,
    appL10n.viewTipCopyPath,
    appL10n.viewTipAnswerInline,
    appL10n.viewTipWallpaper,
  ];
}

@visibleForTesting
DateTime Function() chatClock = DateTime.now;

String greetingFor(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 11) return appL10n.viewGreetingMorning;
  if (h >= 11 && h < 13) return appL10n.viewGreetingNoon;
  if (h >= 13 && h < 18) return appL10n.viewGreetingAfternoon;
  if (h >= 18 && h < 23) return appL10n.viewGreetingEvening;
  return appL10n.viewGreetingNight;
}

class ChatEmptyState extends StatelessWidget {
  const ChatEmptyState({
    super.key,
    required this.connected,
    required this.onSuggestion,
    this.connecting = false,
    this.starting = false,
    this.tidying = false,
    this.onReconnect,
    this.idle,
    this.now,
    this.suggestions = defaultSuggestions,
    this.workspace,
    this.onWorkspace,
    this.options,
    this.tips,
    this.tipStart,
    this.hero,
    this.title,
    this.subtitle,
  });

  final bool connected;
  final bool connecting;

  final bool starting;

  final bool tidying;

  final VoidCallback? onReconnect;

  final ChatIdleAction? idle;
  final ValueChanged<ChatSuggestion> onSuggestion;

  final String? workspace;

  final VoidCallback? onWorkspace;

  final Widget? options;

  final List<String>? tips;

  final int? tipStart;

  final Widget? hero;

  final String? title;

  final String? subtitle;

  final DateTime? now;
  final List<ChatSuggestion> suggestions;

  static const sideMargin = AppSpace.floatInset;

  static const slotGap = 12.0;

  static const optionsGap = 8.0;

  static const suggestionsGap = 28.0;

  static const tipGap = 6.0;

  static const _editorialInset = SuggestionCardMetrics.padH;

  static Widget _startAligned(Widget? current, List<Widget> previous) =>
      Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, ?current]);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final emptySpec = themeStyle.emptyState;
    final editorial = emptySpec.layout == ThemeEmptyLayout.editorial;
    final compact = emptySpec.layout == ThemeEmptyLayout.compact;
    final textAlign = editorial ? TextAlign.start : TextAlign.center;
    final blockAlign = editorial ? Alignment.centerLeft : Alignment.center;
    final baseGreeting = (compact ? theme.textTheme.headlineMedium! : theme.textTheme.displaySmall!).copyWith(
      color: theme.colorScheme.onSurface,
    );
    final greetingStyle = emptySpec.useReadingFontForGreeting
        ? themeStyle
              .readingTextStyle(baseGreeting)
              .copyWith(fontSize: (compact ? 24 : 32) * themeStyle.typography.headingScale)
        : baseGreeting;
    final effectiveSlotGap = compact ? 10.0 : slotGap;
    final effectiveOptionsGap = compact ? 8.0 : optionsGap;
    final effectiveSuggestionsGap = compact ? 14.0 : suggestionsGap;
    final retry = connected ? null : onReconnect;
    final idle = connected || retry != null ? null : this.idle;
    final subtitle =
        this.subtitle ??
        (connected
            ? themeStyle.localized(emptySpec.subtitle) ?? l10n.viewEmptySubtitle
            : retry != null
            ? l10n.commonEngineUnreachable
            : idle != null
            ? idle.message
            : starting
            ? (tidying ? l10n.phoneEngineTidyingFilesEllipsis : l10n.viewEmptyStarting)
            : connecting
            ? l10n.viewEmptyConnecting
            : l10n.viewEmptyDisconnected);

    var order = 0;
    Widget enter(Widget child) => FadeSlideIn(index: order++, child: child);
    Widget onLine(Widget child, {double hang = 0}) => editorial
        ? Padding(
            padding: EdgeInsets.only(left: _editorialInset - hang, right: _editorialInset),
            child: child,
          )
        : child;
    final tipList = tips ?? defaultTips();

    final Widget? slot = retry != null
        ? EmptyPrimaryPill(key: const ValueKey('reconnect'), label: l10n.viewEmptyReconnect, onTap: retry)
        : idle != null
        ? EmptyPrimaryPill(key: ValueKey(idle.label), label: idle.label, onTap: idle.onTap)
        : workspace != null && connected
        ? ConstrainedBox(
            key: const ValueKey('workspace'),
            constraints: const BoxConstraints(maxWidth: 280),
            child: QuietChip(
              icon: AppIcons.workspace,
              label: l10n.viewEmptyWorkspace(workspace!),
              trailing: onWorkspace == null ? null : AppIcons.expand,
              onTap: onWorkspace,
              onTapHint: l10n.viewEmptySwitchWorkspace,
            ),
          )
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: sideMargin),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: AppSpace.chatDockWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hero case final hero?)
                enter(
                  Padding(
                    padding: EdgeInsets.only(bottom: compact ? 8 : 12),
                    child: onLine(Align(alignment: blockAlign, child: hero)),
                  ),
                )
              else if (emptySpec.heroStyle != ThemeHeroStyle.hidden)
                enter(
                  Consumer(
                    builder: (context, ref, _) {
                      final hideWhaleTail = ref.watch(uiHiddenProvider(UiHideItem.whaleTail));
                      final rendersWhaleTail = switch (emptySpec.heroStyle) {
                        ThemeHeroStyle.whale || ThemeHeroStyle.badge => true,
                        ThemeHeroStyle.glyph || ThemeHeroStyle.seal => emptySpec.heroGlyph == null,
                        ThemeHeroStyle.customImage => themeStyle.folderPath == null || emptySpec.heroImage == null,
                        ThemeHeroStyle.hidden => true,
                      };
                      if (hideWhaleTail && rendersWhaleTail) {
                        return const SizedBox.shrink();
                      }
                      return AnimatedOpacity(
                        opacity: ref.watch(petTakesWhaleProvider) ? 0 : 1,
                        duration: AppMotion.of(context, AppMotion.standard),
                        curve: AppMotion.std,
                        child: Padding(
                          padding: EdgeInsets.only(
                            bottom: compact
                                ? 8
                                : switch (emptySpec.heroStyle) {
                                    ThemeHeroStyle.badge || ThemeHeroStyle.seal => 18,
                                    _ => 12,
                                  },
                          ),
                          child: onLine(
                            Align(
                              alignment: blockAlign,
                              child: _buildHero(
                                context,
                                theme,
                                themeStyle,
                                emptySpec,
                                compact: compact,
                                hideWhaleTail: hideWhaleTail,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              enter(
                onLine(
                  Text(
                    title ?? themeStyle.localized(emptySpec.greeting) ?? greetingFor(now ?? chatClock()),
                    textAlign: textAlign,
                    style: greetingStyle,
                  ),
                ),
              ),
              if (subtitle.isNotEmpty && (emptySpec.showConnectedSubtitle || !connected || this.subtitle != null)) ...[
                const SizedBox(height: 4),
                enter(
                  onLine(
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      layoutBuilder: editorial ? _startAligned : AnimatedSwitcher.defaultLayoutBuilder,
                      child: Text(
                        subtitle,
                        key: ValueKey(subtitle),
                        textAlign: textAlign,
                        style: theme.textTheme.bodyLarge?.copyWith(color: dsh.textTertiary),
                      ),
                    ),
                  ),
                ),
              ],
              if (slot != null) ...[
                SizedBox(height: effectiveSlotGap),
                enter(
                  onLine(
                    Align(
                      alignment: blockAlign,
                      child: AnimatedSwitcher(
                        duration: AppMotion.of(context, AppMotion.quick),
                        layoutBuilder: editorial ? _startAligned : AnimatedSwitcher.defaultLayoutBuilder,
                        child: slot,
                      ),
                    ),
                  ),
                ),
              ],
              if (connected && options != null) ...[
                SizedBox(height: effectiveOptionsGap),
                enter(onLine(Align(alignment: blockAlign, child: options!), hang: 8)),
              ],
              if (emptySpec.suggestionsDisplay == ThemeSuggestionsDisplay.collapsible &&
                  connected &&
                  (suggestions.isNotEmpty || tipList.isNotEmpty))
                Padding(
                  padding: EdgeInsets.only(top: compact ? 14 : 24),
                  child: _CollapsibleSuggestions(
                    editorial: editorial,
                    label: AppLocale.usesEnglishFallback ? 'Quick start' : '快速上手',
                    child: _suggestionsBlock(order, tipList, editorial),
                  ),
                )
              else if (suggestions.isNotEmpty || tipList.isNotEmpty)
                ExpandReveal(
                  open: retry == null && idle == null,
                  child: Padding(
                    padding: EdgeInsets.only(top: effectiveSuggestionsGap),
                    child: _suggestionsBlock(order, tipList, editorial),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHero(
    BuildContext context,
    ThemeData theme,
    DshThemeStyle themeStyle,
    ThemeEmptyStateSpec emptySpec, {
    bool compact = false,
    bool hideWhaleTail = false,
  }) {
    final scheme = theme.colorScheme;
    final scale = emptySpec.heroScale;
    Widget badge() => hideWhaleTail
        ? const SizedBox.shrink()
        : DecoratedBox(
            decoration: ShapeDecoration(
              color: scheme.primaryContainer,
              shape: themeStyle.pack == null ? AppShape.card : themeStyle.cardShape(),
            ),
            child: Padding(
              padding: EdgeInsets.all((compact ? 8 : 10) * scale),
              child: WhaleTail(still: true, height: (compact ? 20 : 26) * scale, color: scheme.primary),
            ),
          );
    final glyph = emptySpec.heroGlyph;
    TextStyle glyphStyle(double size, Color color) =>
        theme.textTheme.displaySmall!.copyWith(fontSize: size * scale, height: 1.1, color: color);
    return switch (emptySpec.heroStyle) {
      ThemeHeroStyle.whale => WhaleTail(
        still: true,
        height: (compact ? 30 : 40) * scale,
        color: themeStyle.pack == null
            ? whaleColorFor(theme.brightness).withValues(alpha: 0.4)
            : scheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.6 : 0.45),
      ),
      ThemeHeroStyle.glyph when glyph != null => Text(glyph, style: glyphStyle(compact ? 32 : 40, scheme.primary)),
      ThemeHeroStyle.seal when glyph != null => Transform.rotate(
        angle: -4 * math.pi / 180,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: scheme.primary,
            shape: themeStyle.shapeFor(const BorderRadius.all(Radius.circular(10))),
          ),
          child: SizedBox.square(
            dimension: (compact ? 44 : 56) * scale,
            child: Padding(
              padding: EdgeInsets.all(8 * scale),
              child: FittedBox(
                child: Text(
                  glyph.runes.length == 4
                      ? '${String.fromCharCodes(glyph.runes.take(2))}\n${String.fromCharCodes(glyph.runes.skip(2))}'
                      : glyph,
                  textAlign: TextAlign.center,
                  style: glyphStyle(24, scheme.onPrimary),
                ),
              ),
            ),
          ),
        ),
      ),
      ThemeHeroStyle.badge || ThemeHeroStyle.glyph || ThemeHeroStyle.seal => badge(),
      ThemeHeroStyle.customImage =>
        (themeStyle.folderPath != null && emptySpec.heroImage != null)
            ? ClipRRect(
                borderRadius: themeStyle.scaledBorderRadius(AppShape.md),
                child: Image.file(
                  File('${themeStyle.folderPath}/${emptySpec.heroImage}'),
                  key: ValueKey('${themeStyle.folderPath}/${emptySpec.heroImage}#${themeStyle.assetRevision}'),
                  height: (compact ? 48 : 64) * scale,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => badge(),
                ),
              )
            : badge(),
      ThemeHeroStyle.hidden => const SizedBox.shrink(),
    };
  }

  Widget _suggestionsBlock(int order, List<String> tipList, bool editorial) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (suggestions.isNotEmpty)
        SuggestionCards(suggestions: suggestions, enabled: connected, onSuggestion: onSuggestion, firstIndex: order),
      if (connected && tipList.isNotEmpty) ...[
        SizedBox(height: isDesktop ? 10 : tipGap),
        FadeSlideIn(
          index: order + suggestions.length,
          child: editorial
              ? Padding(
                  padding: const EdgeInsets.only(left: _editorialInset - 10),
                  child: TipLine(tips: tipList, start: tipStart),
                )
              : TipLine(tips: tipList, start: tipStart),
        ),
      ],
    ],
  );
}

class ChatIdleAction {
  const ChatIdleAction({required this.message, required this.label, required this.onTap});

  final String message;
  final String label;
  final VoidCallback onTap;
}

class _CollapsibleSuggestions extends StatefulWidget {
  const _CollapsibleSuggestions({required this.editorial, required this.label, required this.child});

  final bool editorial;
  final String label;
  final Widget child;

  @override
  State<_CollapsibleSuggestions> createState() => _CollapsibleSuggestionsState();
}

class _CollapsibleSuggestionsState extends State<_CollapsibleSuggestions> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = DshColors.of(context).textTertiary;
    void toggle() {
      Feel.tick();
      setState(() => _open = !_open);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: widget.label,
          excludeSemantics: true,
          onTap: toggle,
          child: Pressable(
            behavior: HitTestBehavior.translucent,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: toggle,
                splashFactory: rowSplash(context),
                customBorder: Squircle.border(AppShape.md),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: widget.editorial ? 16 : 8, vertical: 10),
                  child: Row(
                    children: [
                      Icon(AppIcons.tip, size: 17, color: muted),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(widget.label, style: theme.textTheme.titleSmall?.copyWith(color: muted)),
                      ),
                      StreamChevron(open: _open),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        ExpandReveal(
          open: _open,
          child: Padding(padding: const EdgeInsets.only(top: 6), child: widget.child),
        ),
      ],
    );
  }
}
