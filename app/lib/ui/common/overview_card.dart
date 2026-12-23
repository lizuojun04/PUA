import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'pressable.dart';
import 'status_chip.dart';

class OverviewCard extends StatefulWidget {
  const OverviewCard({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.footer,
    this.onFooterTap,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 24),
    this.semanticLabel,
  });

  final Widget leading;

  final Widget title;

  final Widget? subtitle;

  final Widget? trailing;
  final VoidCallback? onTap;

  final Widget? footer;
  final VoidCallback? onFooterTap;
  final EdgeInsetsGeometry margin;

  final String? semanticLabel;

  static const avatarSize = 52.0;
  static const inset = 16.0;

  static const gap = 14.0;

  static const footerHeight = 44.0;

  static const textStart = inset + avatarSize + gap;

  @override
  State<OverviewCard> createState() => _OverviewCardState();
}

class _OverviewCardState extends State<OverviewCard> {
  final _cardKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    const inset = OverviewCard.inset;
    const avatarSize = OverviewCard.avatarSize;
    const gap = OverviewCard.gap;
    final widget = this.widget;
    final onTap = switch (widget.onTap) {
      final open? => () {
        CardOrigin.remember(_cardKey.currentContext ?? context);
        open();
      },
      null => null,
    };
    final onFooterTap = widget.onFooterTap;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final highlight = scheme.onSurface.withValues(alpha: 0.05);

    Widget tappable(Widget child, VoidCallback? onTap) => onTap == null
        ? child
        : InkWell(onTap: feelTap(onTap), splashFactory: rowSplash(context), highlightColor: highlight, child: child);

    Widget chevron() => const OverviewChevron();

    final head = Padding(
      padding: const EdgeInsets.fromLTRB(inset, inset, 12, inset),
      child: Row(
        children: [
          SizedBox.square(
            dimension: avatarSize,
            child: Center(child: widget.leading),
          ),
          const SizedBox(width: gap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                DefaultTextStyle.merge(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurface),
                  child: widget.title,
                ),
                if (widget.subtitle case final subtitle?) ...[
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.tabular(theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                    child: subtitle,
                  ),
                ],
              ],
            ),
          ),
          if (widget.trailing case final trailing?) ...[
            const SizedBox(width: 8),
            SwitchTheme(
              data: SwitchTheme.of(context).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
              child: trailing,
            ),
          ] else if (onTap != null) ...[
            const SizedBox(width: 4),
            chevron(),
          ],
        ],
      ),
    );
    Widget top = tappable(head, onTap);
    if (widget.semanticLabel case final label?) {
      top = Semantics(button: onTap != null, label: label, excludeSemantics: widget.trailing == null, child: top);
    }

    final footer = widget.footer;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        top,
        if (footer != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: inset),
            child: SizedBox(
              height: 0.5,
              child: ColoredBox(
                color: theme.brightness == Brightness.dark
                    ? Colors.white.withValues(alpha: 0.08)
                    : scheme.onSurface.withValues(alpha: 0.08),
              ),
            ),
          ),
          tappable(
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: OverviewCard.footerHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 12, 8),
                child: DefaultTextStyle.merge(
                  style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: scheme.onSurfaceVariant)),
                  child: Row(
                    children: [
                      Expanded(child: footer),
                      if (onFooterTap != null) ...[const SizedBox(width: 4), chevron()],
                    ],
                  ),
                ),
              ),
            ),
            onFooterTap,
          ),
        ],
      ],
    );

    return Padding(
      padding: widget.margin,
      child: Pressable(
        key: _cardKey,
        enabled: onTap != null || onFooterTap != null,
        child: GlassSurface(
          tier: GlassTier.card,
          borderRadius: AppShape.radiusLg,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: Clip.antiAlias,
            shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg),
            child: content,
          ),
        ),
      ),
    );
  }
}

class OverviewFooter extends StatelessWidget {
  const OverviewFooter({super.key, required this.tone, required this.text, this.leading});

  final StatusTone tone;
  final String text;

  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.standard);
    return Row(
      children: [
        SizedBox(
          width: OverviewCard.inset + OverviewCard.avatarSize,
          child: Padding(
            padding: const EdgeInsets.only(left: OverviewCard.inset),
            child: Center(child: leading ?? AnimatedStatusDot(tone: tone, size: 8)),
          ),
        ),
        const SizedBox(width: OverviewCard.gap),
        Expanded(
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: AppMotion.std,
            switchOutCurve: AppMotion.std,
            layoutBuilder: (current, previous) =>
                Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
            child: Text(text, key: ValueKey(text), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ],
    );
  }
}

class OverviewGlyph extends StatelessWidget {
  const OverviewGlyph(this.icon, {super.key, this.tint = 0, this.size = OverviewCard.avatarSize});

  final IconData icon;
  final int tint;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final i = tint % colors.identity.length;
    return DecoratedBox(
      decoration: ShapeDecoration(color: colors.identity[i], shape: const CircleBorder()),
      child: SizedBox.square(
        dimension: size,
        child: Icon(icon, size: size * 0.46, color: colors.onIdentity[i]),
      ),
    );
  }
}

class OverviewChevron extends StatelessWidget {
  const OverviewChevron({super.key});

  static const nudge = 3.0;

  static const inkRight = 15.58 / 24 * 20;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: const Offset(nudge, 0),
      child: ExcludeSemantics(child: Icon(AppIcons.disclosure, size: 20, color: DshColors.of(context).textTertiary)),
    );
  }
}
