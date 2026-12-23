import 'package:flutter/material.dart';

import '../theme/theme.dart';

class PageHero extends StatelessWidget {
  const PageHero({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.stats = const [],
    this.trailing,
    this.titleMaxLines = 2,
    this.padding = const EdgeInsets.fromLTRB(24, 4, 24, 20),
  });

  final Widget? leading;
  final String title;

  final Widget? subtitle;

  final List<(String value, String label)> stats;

  final Widget? trailing;
  final int titleMaxLines;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (leading case final leading?) ...[leading, const SizedBox(width: 16)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        maxLines: titleMaxLines,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                    if (subtitle case final subtitle?) ...[
                      const SizedBox(height: 2),
                      DefaultTextStyle.merge(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                        child: subtitle,
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing case final trailing?) ...[const SizedBox(width: 12), trailing],
            ],
          ),
          if (stats.isNotEmpty) ...[
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, (value, label)) in stats.indexed) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(
                    child: HeroStat(value: value, label: label),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class HeroStat extends StatelessWidget {
  const HeroStat({super.key, required this.value, required this.label});

  final String value;
  final String label;

  static final _numberThenUnit = RegExp(r'^([0-9][0-9.,:]*)(\s*)([^0-9\s.,:+\-].*)$');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final numberStyle = AppType.tabular(theme.textTheme.titleLarge!);
    final unitStyle = theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary, fontWeight: FontWeight.w400);
    final match = _numberThenUnit.firstMatch(value.trim());
    final Widget figure = match == null
        ? Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: numberStyle)
        : Text.rich(
            TextSpan(
              children: [
                TextSpan(text: match.group(1), style: numberStyle),
                TextSpan(text: '${match.group(2)}${match.group(3)}', style: unitStyle),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
    return Semantics(
      label: '$label $value',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          figure,
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
          ),
        ],
      ),
    );
  }
}
