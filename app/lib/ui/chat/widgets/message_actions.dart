import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../speech/read_aloud.dart';
import '../../common/bleed.dart';
import '../../common/fluid_bits.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'message_menu.dart';
import '../../common/brief_notice.dart';

export 'message_menu.dart';

Future<void> copyMessage(BuildContext context, String text, {bool toast = true}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  Feel.tap();
  await Clipboard.setData(ClipboardData(text: text));
  if (toast) {
    messenger?.showBriefNotice(l10n.commonCopied);
  }
}

class ReplyActionRow extends StatefulWidget {
  const ReplyActionRow({
    super.key,
    required this.text,
    this.onShare,
    this.onReadAloud,
    this.reading = ReadAloudPhase.idle,
    this.onBranch,
    this.branching = false,
    this.onRegenerate,
    this.regenerating = false,
    this.onMore,
    this.trailing,
  });

  final String Function() text;

  final VoidCallback? onShare;

  final VoidCallback? onReadAloud;

  final ReadAloudPhase reading;
  final VoidCallback? onBranch;

  final bool branching;

  final VoidCallback? onRegenerate;

  final bool regenerating;

  final VoidCallback? onMore;
  final Widget? trailing;

  @override
  State<ReplyActionRow> createState() => _ReplyActionRowState();
}

class _ReplyActionRowState extends State<ReplyActionRow> {
  bool _copied = false;
  Timer? _copiedReset;

  @override
  void dispose() {
    _copiedReset?.cancel();
    super.dispose();
  }

  void _copy() {
    copyMessage(context, widget.text(), toast: false);
    setState(() => _copied = true);
    _copiedReset?.cancel();
    _copiedReset = Timer(const Duration(milliseconds: 1400), () {
      _copiedReset = null;
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final muted = DshColors.of(context).textTertiary;
    final fluid = AppMotion.fluid(context);
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(_button),
      maximumSize: const Size.square(_button),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: muted,
      iconSize: 20,
    );
    Widget swap(Widget child) => AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.quick),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: Tween(begin: 0.7, end: 1.0).animate(animation), child: child),
      ),
      child: child,
    );
    Widget busyKey(MessageAction action, VoidCallback onTap, bool busy) => IconButton(
      tooltip: action.label,
      onPressed: busy
          ? null
          : () {
              Feel.tap();
              onTap();
            },
      style: style,
      icon: swap(
        busy
            ? fluid
                  ? QuietArc(key: ValueKey('${action.name}-busy'), size: 16, color: muted)
                  : SizedBox.square(
                      key: ValueKey('${action.name}-busy'),
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: muted),
                    )
            : Icon(action.icon, key: ValueKey(action.name)),
      ),
    );
    final onShare = widget.onShare;
    final onBranch = widget.onBranch;
    final onReadAloud = widget.onReadAloud;
    final reading = widget.reading;
    final onRegenerate = widget.onRegenerate;
    final onMore = widget.onMore;
    final icons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: _copied ? l10n.commonCopied : l10n.commonCopy,
          onPressed: _copy,
          style: style.copyWith(foregroundColor: WidgetStatePropertyAll(_copied ? colors.primary : muted)),
          icon: swap(
            _copied && AppMotion.fluid(context)
                ? const DrawnCheck(key: ValueKey(true))
                : Icon(_copied ? AppIcons.done : AppIcons.copy, key: ValueKey(_copied)),
          ),
        ),
        if (onShare != null)
          IconButton(
            key: const ValueKey('reply-share'),
            tooltip: l10n.commonShare,
            onPressed: () {
              Feel.tap();
              onShare();
            },
            style: style,
            icon: const Icon(AppIcons.share),
          ),
        if (onReadAloud != null)
          IconButton(
            key: const ValueKey('reply-read-aloud'),
            tooltip: reading == ReadAloudPhase.idle ? l10n.speechReadAloud : l10n.speechReadAloudStop,
            onPressed: () {
              Feel.tap();
              onReadAloud();
            },
            style: style.copyWith(
              foregroundColor: WidgetStatePropertyAll(reading == ReadAloudPhase.idle ? muted : colors.primary),
            ),
            icon: swap(switch (reading) {
              ReadAloudPhase.idle => const Icon(AppIcons.readAloud, key: ValueKey('read-idle')),
              ReadAloudPhase.loading => fluid
                  ? QuietArc(key: const ValueKey('read-loading'), size: 16, color: colors.primary)
                  : SizedBox.square(
                      key: const ValueKey('read-loading'),
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                    ),
              ReadAloudPhase.playing => const Icon(AppIcons.stop, key: ValueKey('read-playing')),
            }),
          ),
        if (onBranch != null) busyKey(MessageAction.branch, onBranch, widget.branching),
        if (onRegenerate != null) busyKey(MessageAction.regenerate, onRegenerate, widget.regenerating),
        if (onMore != null)
          IconButton(tooltip: l10n.commonMore, onPressed: onMore, style: style, icon: const Icon(AppIcons.more)),
      ],
    );
    final trailing = widget.trailing;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Bleed(
        horizontal: 8,
        child: Row(
          children: [
            icons,
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Expanded(
                child: Align(alignment: Alignment.centerRight, child: trailing),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static const _button = 36.0;
}
