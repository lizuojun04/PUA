import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../settings/index/spot_anchor.dart' show anchorSpot;
import '../settings/index/spots.dart' show SettingSpot;
import '../theme/theme.dart';
import 'app_sheet.dart' show groupTitleStyle;
import 'option_grid.dart';
import 'overview_card.dart' show OverviewChevron;

class ListPageRow extends StatelessWidget {
  const ListPageRow({
    super.key,
    this.icon,
    this.leading,
    this.leadingWidth = glyphSlot,
    this.title,
    this.spot,
    this.titleStyle,
    this.titleNote,
    this.titleMaxLines = 1,
    this.subtitle,
    this.entries = const [],
    this.subtitleColor,
    this.subtitleMaxLines = 1,
    this.badge,
    this.value,
    this.meta,
    this.metaColor,
    this.trailing,
    this.trailingSemanticLabel,
    this.onTap,
    this.chevron,
    this.danger = false,
    this.iconColor,
  }) : assert(title != null || spot != null);

  final IconData? icon;

  final Widget? leading;

  final double leadingWidth;

  final String? title;

  final SettingSpot? spot;

  final TextStyle? titleStyle;

  final String? titleNote;
  final int titleMaxLines;
  final String? subtitle;
  final List<String> entries;
  final Color? subtitleColor;
  final int subtitleMaxLines;

  final Widget? badge;

  final String? value;

  final String? meta;
  final Color? metaColor;
  final Widget? trailing;

  final String? trailingSemanticLabel;
  final VoidCallback? onTap;

  final bool? chevron;
  final bool danger;
  final Color? iconColor;

  static const glyphSlot = 32.0;
  static const gap = 12.0;
  static const horizontal = 16.0;

  static const trailingPad = 12.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final showChevron = chevron ?? (onTap != null && trailing == null);
    final two = subtitle != null && subtitle!.isNotEmpty;
    final glyph =
        leading ??
        (icon == null
            ? null
            : Icon(icon, size: 20, color: iconColor ?? (danger ? colors.danger : scheme.onSurfaceVariant)));
    final resolvedTitle = title ?? spot!.title(context.l10n);
    final resolvedTitleStyle =
        titleStyle ??
        theme.textTheme.bodyLarge?.copyWith(
          fontSize: 15,
          height: 1.4,
          color: danger ? colors.danger : scheme.onSurface,
        );
    final note = titleNote;
    final titleText = note == null || note.isEmpty
        ? Text(resolvedTitle, maxLines: titleMaxLines, overflow: TextOverflow.ellipsis, style: resolvedTitleStyle)
        : Text.rich(
            TextSpan(
              text: resolvedTitle,
              children: [
                TextSpan(
                  text: ' · $note',
                  style: TextStyle(color: colors.textTertiary),
                ),
              ],
            ),
            maxLines: titleMaxLines,
            overflow: TextOverflow.ellipsis,
            style: resolvedTitleStyle,
          );
    Widget row(double maxValueWidth) => InkWell(
      hoverDuration: isDesktop ? Duration.zero : null,
      onTap: feelTap(onTap),
      splashFactory: rowSplash(context),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: two || entries.isNotEmpty ? 64 : 52),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            10,
            showChevron || trailing is Switch ? trailingPad : horizontal,
            10,
          ),
          child: Row(
            children: [
              if (glyph != null) ...[
                SizedBox(
                  width: leadingWidth,
                  child: Center(child: glyph),
                ),
                const SizedBox(width: gap),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (badge case final badge?)
                      Row(
                        children: [
                          Flexible(child: titleText),
                          const SizedBox(width: 8),
                          badge,
                        ],
                      )
                    else
                      titleText,
                    if (two) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: subtitleMaxLines,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: subtitleColor ?? colors.textTertiary),
                      ),
                    ],
                    if (entries.isNotEmpty)
                      OptionGrid(
                        minWidth: 116,
                        children: [
                          for (final entry in entries)
                            Text(entry, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                        ],
                      ),
                  ],
                ),
              ),
              if (value case final value? when value.isNotEmpty) ...[
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxValueWidth),
                  child: Text(
                    value,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: AppType.tabular(theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ),
              ],
              if (meta case final meta? when meta.isNotEmpty) ...[
                const SizedBox(width: 12),
                Text(
                  meta,
                  style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: metaColor ?? colors.textTertiary)),
                ),
              ],
              if (trailing case final trailing?) ...[
                const SizedBox(width: 12),
                SwitchTheme(
                  data: SwitchTheme.of(context).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: trailingSemanticLabel == null
                      ? trailing
                      : Semantics(label: trailingSemanticLabel, child: trailing),
                ),
              ],
              if (showChevron) ...[const SizedBox(width: 4), const OverviewChevron()],
            ],
          ),
        ),
      ),
    );
    final content = value == null || value!.isEmpty
        ? row(double.infinity)
        : LayoutBuilder(builder: (context, c) => row(c.maxWidth * 0.45));
    return anchorSpot(spot, isDesktop ? RepaintBoundary(child: content) : content);
  }
}

class ListPageCard extends StatelessWidget {
  const ListPageCard({
    super.key,
    required this.children,
    this.title,
    this.spot,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 0),
  });

  final List<Widget> children;

  final SettingSpot? spot;

  final String? title;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final themeStyle = DshThemeStyle.of(context);
    final radius = themeStyle.pack == null ? AppShape.radiusLg : themeStyle.scaledBorderRadius(AppShape.lg);
    final shape = themeStyle.pack == null
        ? const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg)
        : themeStyle.shapeFor(radius);
    return Padding(
      padding: margin,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case final title?)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Semantics(header: true, child: Text(title, style: groupTitleStyle(context))),
            ),
          GlassSurface(
            tier: GlassTier.card,
            borderRadius: radius,
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.antiAlias,
              shape: shape,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: anchorSpot(
                  spot,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
