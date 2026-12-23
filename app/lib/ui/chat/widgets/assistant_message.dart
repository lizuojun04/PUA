// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../desktop/platform.dart';
import '../../../l10n/l10n.dart';
import '../../../performance/refresh_rate.dart';
import '../../../speech/read_aloud.dart';
import '../../../state/chat_state.dart';
import '../../../ui_config/ui_config.dart' show UiHideItem, uiHiddenProvider;
import '../../speech/speech_ui.dart';
import '../../common/expand_reveal.dart';
import '../../common/typing_indicator.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../dsh_ui/dsh_ui.dart';
import '../../plugins/native/message_plugin_menu.dart';
import '../../share/share_entry.dart' show shareReply;
import '../render/markdown_body.dart';
import 'message_actions.dart';
import 'message_selection.dart';
import 'stream_row.dart';
import 'theme_role_tag.dart';
import 'thinking_pill.dart';

const _handOffOut = Duration(milliseconds: 90);
const _handOffIn = AppMotion.quick;
const _handOffCurve = Cubic(0.23, 1, 0.32, 1);
const _handOffRise = 3.0;

const _firstTextIn = Duration(milliseconds: 200);

class AssistantMessage extends StatefulWidget {
  const AssistantMessage({
    super.key,
    required this.item,
    this.showActions = false,
    this.onBranch,
    this.branching = false,
    this.onRegenerate,
    this.regenerating = false,
    this.onQuote,
    this.footnote,
    this.onTap,
    this.stamp,
  });

  final AssistantChatItem item;

  final bool showActions;

  final VoidCallback? onBranch;

  final bool branching;

  final VoidCallback? onRegenerate;

  final bool regenerating;

  final ValueChanged<String>? onQuote;


  final Widget? footnote;

  final VoidCallback? onTap;

  final Widget? stamp;

  @override
  State<AssistantMessage> createState() => _AssistantMessageState();
}

class _AssistantMessageState extends State<AssistantMessage> {
  ThinkingPill? _thinking;
  Widget? _body;
  String? _bodyText;
  bool? _bodyStreaming;
  bool? _bodyReveal;

  bool _waited = false;

  bool _textAfterThinking = false;

  static bool _waiting(AssistantChatItem item) =>
      item.streaming && item.text.trimRight().isEmpty && item.reasoning.trim().isEmpty;

  bool _startedEmpty = false;

  bool _reveal = false;

  @override
  void initState() {
    super.initState();
    _waited = _waiting(widget.item);
    _startedEmpty = widget.item.text.trimRight().isEmpty;
  }

  @override
  void didUpdateWidget(AssistantMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.item;
    final item = widget.item;
    _waited = _waited || _waiting(item);
    if (!_textAfterThinking &&
        old.streaming &&
        old.text.trimRight().isEmpty &&
        old.reasoning.trim().isNotEmpty &&
        item.text.trimRight().isNotEmpty) {
      _textAfterThinking = true;
    }
  }

  ThinkingPill _thinkingPill(String reasoning, bool active, bool streaming) {
    final pill = _thinking;
    if (pill != null &&
        pill.reasoning == reasoning &&
        pill.active == active &&
        pill.streaming == streaming &&
        pill.growIn == _waited) {
      return pill;
    }
    return _thinking = ThinkingPill(reasoning: reasoning, active: active, streaming: streaming, growIn: _waited);
  }

  Widget _markdown(String text, bool streaming) {
    final reveal = _reveal = _reveal || (streaming && _startedEmpty && AppMotion.fluid(context));
    if (_body == null || _bodyText != text || _bodyStreaming != streaming || _bodyReveal != reveal) {
      _body = MarkdownBody(
        text: text,
        streaming: streaming,
        reveal: reveal,
        selectable: false,
        repairBareViews: true,
        replyTypography: true,
      );
      _bodyText = text;
      _bodyStreaming = streaming;
      _bodyReveal = reveal;
    }
    if (!reveal) return _body!;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _body!,
        if (streaming)
          PositionedDirectional(
            start: 1,
            bottom: -_StallDot.size - 6,
            child: _StallDot(text: text),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasProviderScope(context)) return _buildContent(context, hideReasoning: false);
    return Consumer(
      builder: (context, ref, _) =>
          _buildContent(context, hideReasoning: ref.watch(uiHiddenProvider(UiHideItem.reasoningDetails))),
    );
  }

  Widget _buildContent(BuildContext context, {required bool hideReasoning}) {
    final l10n = context.l10n;
    final item = widget.item;
    final text = item.text.trimRight();
    final reasoning = hideReasoning ? '' : item.reasoning.trim();
    final streaming = item.streaming;

    if (text.isEmpty && reasoning.isEmpty) {
      if (streaming) {
        _waited = true;
        return _HandOff(
          waiting: true,
          child: Align(
            key: const ValueKey('dots'),
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: Semantics(label: l10n.chatReplying, child: const TypingIndicator()),
          ),
        );
      }
      if (!item.interrupted) return const SizedBox.shrink();
    }

    final textAfterThinking = _textAfterThinking && reasoning.isNotEmpty;
    final actions = widget.showActions && !streaming && text.isNotEmpty;
    final reply = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (reasoning.isNotEmpty) ...[
          _thinkingPill(reasoning, streaming && text.isEmpty, streaming),
          if (text.isNotEmpty && !textAfterThinking) const SizedBox(height: 8),
        ],
        if (text.isNotEmpty)
          _wrapAssistantBody(
            context,
            MessageSelection(
              text: text,
              onQuote: widget.onQuote,
              onMore: () => _menu(text),
              onTap: widget.onTap,
              live: streaming,
              extraActions: (selected, clearSelection) => nativeSelectionToolbarItems(
                context,
                resolveMessageId: (ref, sessionId) =>
                    ref.read(chatProvider(sessionId).notifier).replyMessageId(widget.item),
                selected: selected,
                clearSelection: clearSelection,
              ),
              child: textAfterThinking ? _FirstTextIn(child: _markdown(text, streaming)) : _markdown(text, streaming),
            ),
          ),
        if (item.interrupted) const _InterruptedMark(),
        ?widget.stamp,
        ExpandReveal(
          open: actions,
          duration: AppMotion.standard,
          curve: AppMotion.std,
          child: actions
              ? Consumer(
                  builder: (context, ref, _) => ReplyActionRow(
                    text: () => dshUiPlainText(text),
                    onBranch: widget.onBranch,
                    branching: widget.branching,
                    onShare: () => shareReply(context, widget.item),
                    onReadAloud: isDesktop
                        ? null
                        : () => readAloudReply(context, widget.item.key, dshUiPlainText(text)),
                    reading: ref.watch(readAloudProvider.select((s) => s.phaseOf(widget.item.key))),
                    onRegenerate: widget.onRegenerate,
                    regenerating: widget.regenerating,
                    onMore: () => _menu(text),
                    trailing: widget.footnote,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
    final message = Semantics(
      key: const ValueKey('reply'),
      container: true,
      explicitChildNodes: true,
      onLongPress: streaming || text.isEmpty ? null : () => _menu(text),
      child: reply,
    );
    return _waited ? _HandOff(waiting: false, child: message) : message;
  }

  Widget _wrapAssistantBody(BuildContext context, Widget child) {
    final themeStyle = DshThemeStyle.of(context);
    if (themeStyle.pack == null) return child;
    final scheme = Theme.of(context).colorScheme;
    final rule = themeStyle.rule ?? scheme.primary.withValues(alpha: 0.65);
    final Widget body = switch (themeStyle.components.assistantStyle) {
      ThemeAssistantStyle.plain => child,
      ThemeAssistantStyle.card => SizedBox(
        width: double.infinity,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: themeStyle.assistantBubble ?? DshSurfaces.of(context).card.fill,
            shape: themeStyle.cardShape(themeStyle.assistantBorder ?? scheme.outlineVariant, themeStyle.borderWidth),
          ),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), child: child),
        ),
      ),
      ThemeAssistantStyle.leftRule => DecoratedBox(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: rule, width: 2.5)),
        ),
        child: Padding(padding: const EdgeInsets.only(left: 12), child: child),
      ),
      ThemeAssistantStyle.quote => SizedBox(
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: themeStyle.clipFor(
                themeStyle.cardRadius,
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.06),
                    border: Border(left: BorderSide(color: rule, width: 3)),
                  ),
                ),
              ),
            ),
            if (themeStyle.assistantBorder case final border?)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: ShapeDecoration(shape: themeStyle.cardShape(border, themeStyle.borderWidth)),
                ),
              ),
            Padding(padding: const EdgeInsets.fromLTRB(15, 10, 12, 10), child: child),
          ],
        ),
      ),
      ThemeAssistantStyle.glass => SizedBox(
        width: double.infinity,
        child: Builder(
          builder: (context) {
            final card = DshSurfaces.of(context).card;
            final customFill = themeStyle.assistantBubble;
            final fallbackFill = customFill == null
                ? card.fallbackFill
                : Color.alphaBlend(customFill, card.fallbackFill);
            return GlassSurface(
              tier: GlassTier.card,
              borderRadius: BorderRadius.all(Radius.circular(themeStyle.cardRadius)),
              style: card.copyWith(
                fill: customFill ?? card.fill,
                fallbackFill: fallbackFill,
                hairline: themeStyle.assistantBorder ?? card.hairline,
                hairlineWidth: themeStyle.borderWidth,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: child,
            );
          },
        ),
      ),
    };
    final tag = themeRoleTag(context, themeStyle, user: false);
    if (tag == null) return body;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [tag, body]);
  }

  Future<void> _menu(String markdown) async {
    final text = dshUiPlainText(markdown);
    final onBranch = widget.onBranch;
    final onRegenerate = widget.onRegenerate;
    final onQuote = widget.onQuote;
    final action = await showMessageMenu(
      context,
      text: text,
      extra: nativeMessageMenuGroups(context, widget.item, text: markdown),
      actions: [
        MessageAction.copy,
        MessageAction.selectText,
        if (onQuote != null) MessageAction.quote,
        MessageAction.share,
        if (!isDesktop) MessageAction.readAloud,
        if (onRegenerate != null && !widget.regenerating) MessageAction.regenerate,
        if (onBranch != null && !widget.branching) MessageAction.branch,
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case MessageAction.copy:
        await copyMessage(context, text);
      case MessageAction.selectText:
        await showSelectTextSheet(context, text, markdown: true, onQuote: onQuote);
      case MessageAction.quote:
        onQuote?.call(text);
      case MessageAction.share:
        await shareReply(context, widget.item);
      case MessageAction.readAloud:
        readAloudReply(context, widget.item.key, text);
      case MessageAction.regenerate:
        onRegenerate?.call();
      case MessageAction.branch:
        onBranch?.call();
      case MessageAction.edit:
        break;
    }
  }
}

bool _hasProviderScope(BuildContext context) {
  try {
    ProviderScope.containerOf(context, listen: false);
    return true;
  } on StateError {
    return false;
  }
}

class _HandOff extends StatelessWidget {
  const _HandOff({required this.waiting, required this.child});

  final bool waiting;
  final Widget child;

  static Widget _transition(Widget child, Animation<double> animation) => FadeTransition(
    opacity: animation,
    child: AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, animation.status == AnimationStatus.reverse ? 0 : _handOffRise * (1 - animation.value)),
        child: child,
      ),
    ),
  );

  static Widget _layout(Widget? current, List<Widget> previous) => Stack(
    fit: StackFit.passthrough,
    alignment: AlignmentDirectional.topStart,
    clipBehavior: Clip.none,
    children: [...previous, ?current],
  );

  @override
  Widget build(BuildContext context) {
    final body = AppType.chatBody(context);
    final line = MediaQuery.textScalerOf(context).scale(body.fontSize ?? 16) * (body.height ?? 1.65);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: waiting ? StreamRow.minHeight : line),
      duration: AppMotion.of(context, _handOffIn),
      curve: AppMotion.std,
      builder: (context, height, child) => ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: child,
      ),
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, _handOffIn),
        reverseDuration: AppMotion.of(context, _handOffOut),
        switchInCurve: _handOffCurve,
        switchOutCurve: Curves.linear,
        transitionBuilder: _transition,
        layoutBuilder: _layout,
        child: child,
      ),
    );
  }
}

class _FirstTextIn extends StatelessWidget {
  const _FirstTextIn({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: AppMotion.of(context, _firstTextIn),
    curve: AppMotion.collapseCurve,
    builder: (context, t, child) => ClipRect(
      clipBehavior: t < 1 ? Clip.hardEdge : Clip.none,
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: t,
        child: SizedBox(
          width: double.infinity,
          child: Opacity(opacity: t, child: child),
        ),
      ),
    ),
    child: Padding(padding: const EdgeInsets.only(top: 8), child: child),
  );
}

class _InterruptedMark extends StatelessWidget {
  const _InterruptedMark();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final danger = DshColors.of(context).danger;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.stopped, size: 16, color: danger),
          const SizedBox(width: 4),
          Text(
            l10n.chatInterrupted,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: danger, height: 1.3),
          ),
        ],
      ),
    );
  }
}

class _StallDot extends StatefulWidget {
  const _StallDot({required this.text});

  final String text;

  static const size = 5.0;
  static const _after = Duration(milliseconds: 900);

  @override
  State<_StallDot> createState() => _StallDotState();
}

class _StallDotState extends State<_StallDot> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath ~/ 2);
  late final Animation<double> _level = Tween(
    begin: 0.25,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _breath, curve: Curves.easeInOut));
  Timer? _wait;
  bool _shown = false;
  final _passive = PassiveMotionHandle();

  @override
  void initState() {
    super.initState();
    _arm();
  }

  void _syncBreath() {
    final tickersEnabled = TickerMode.valuesOf(context).enabled;
    if (!_shown) {
      _passive.setActive(false);
      return;
    }
    if (AppMotion.reduced(context)) {
      _breath.stop();
      _breath.value = 1;
      _passive.setActive(false);
    } else {
      if (!_breath.isAnimating) unawaited(_breath.repeat(reverse: true));
      _passive.setActive(tickersEnabled);
    }
  }

  void _arm() {
    _wait?.cancel();
    _wait = Timer(_StallDot._after, () {
      if (!mounted) return;
      setState(() => _shown = true);
      _syncBreath();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBreath();
  }

  @override
  void didUpdateWidget(_StallDot old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    _breath.stop();
    _passive.setActive(false);
    if (_shown) setState(() => _shown = false);
    _arm();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _passive.dispose();
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = DshColors.of(context).textTertiary;
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: AppMotion.of(context, AppMotion.standard),
        child: RepaintBoundary(
          child: FadeTransition(
            opacity: _level,
            child: Container(
              width: _StallDot.size,
              height: _StallDot.size,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
        ),
      ),
    );
  }
}
