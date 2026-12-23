import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../common/overview_card.dart' show OverviewChevron;
import '../common/segmented_pill.dart';
import '../settings/settings_widgets.dart' show SettingsLineIcon, SettingsMetrics, settingsTitleStyle;
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class FieldBadge extends StatelessWidget {
  const FieldBadge(this.text, {super.key});

  final String text;

  static const padding = 6.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: dark ? Colors.white.withValues(alpha: 0.09) : scheme.onSurface.withValues(alpha: 0.06),
        shape: Squircle.border(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: padding, vertical: 1),
        child: Text(text, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.4)),
      ),
    );
  }
}

class FieldHeading extends StatelessWidget {
  const FieldHeading({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.subtitleColor,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final Widget? badge;
  final Color? subtitleColor;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final titleText = Text(
      title,
      style: settingsTitleStyle(context)?.copyWith(color: enabled ? scheme.onSurface : colors.textTertiary),
    );
    return Column(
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
        if (subtitle case final sub? when sub.isNotEmpty) ...[
          const SizedBox(height: 1),
          Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: subtitleColor ?? colors.textTertiary)),
        ],
      ],
    );
  }
}

class EngineFieldRow extends StatelessWidget {
  const EngineFieldRow({
    super.key,
    required this.title,
    this.icon,
    this.subtitle,
    this.subtitleColor,
    this.badge,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.chevron,
    this.enabled = true,
    this.semanticsLabel,
    this.expanded,
    this.opensExternally = false,
  });

  final String title;
  final IconData? icon;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? badge;

  final String? value;
  final Color? valueColor;

  final Widget? trailing;
  final VoidCallback? onTap;

  final bool? chevron;
  final bool enabled;
  final String? semanticsLabel;

  final bool? expanded;

  final bool opensExternally;

  static const valueShare = 0.4;
  static const valueGap = 12.0;

  static const valueFloor = 0.25;

  double valueRoom(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textScaler: scaler,
        textDirection: Directionality.of(context),
        maxLines: 1,
      )..layout();
      final measured = painter.width;
      painter.dispose();
      return measured;
    }

    final style = settingsTitleStyle(context);
    final tag = switch (badge) {
      null => 0.0,
      final FieldBadge badge =>
        8 + measure(badge.text, Theme.of(context).textTheme.labelSmall) + 2 * FieldBadge.padding,
      _ => 8 + FieldSegmentRow.badgeRoom,
    };
    final line = (measure(title, style) + tag).ceilToDouble();
    final word = (_latinWord.allMatches(title).map((match) => measure(match[0]!, style)).fold(0.0, math.max) + tag)
        .ceilToDouble();
    final room = math.max(width * valueShare, width - valueGap - line);
    return math.min(room, math.max(width - valueGap - word, width * valueFloor));
  }

  static final _latinWord = RegExp(r'[A-Za-z0-9À-ɏ]+');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final expanded = this.expanded;
    final showChevron = enabled && (chevron ?? (onTap != null && trailing == null));
    final endsInGlyph = showChevron || trailing != null;
    final two = subtitle != null && subtitle!.isNotEmpty;
    final heading = FieldHeading(
      title: title,
      subtitle: subtitle,
      subtitleColor: subtitleColor,
      badge: badge,
      enabled: enabled,
    );
    final row = InkWell(
      onTap: enabled ? feelTap(onTap) : null,
      splashFactory: rowSplash(context),
      highlightColor: scheme.onSurface.withValues(alpha: 0.05),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: two ? SettingsMetrics.rowHeightTwoLine : SettingsMetrics.rowHeight),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            SettingsMetrics.inset,
            6,
            endsInGlyph ? SettingsMetrics.trailingPad : SettingsMetrics.inset,
            6,
          ),
          child: Row(
            children: [
              if (icon case final icon?) ...[SettingsLineIcon(icon), const SizedBox(width: SettingsMetrics.iconGap)],
              Expanded(
                child: switch (value) {
                  final value? when value.isNotEmpty => LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        Expanded(child: heading),
                        const SizedBox(width: valueGap),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: valueRoom(context, constraints.maxWidth)),
                          child: Text(
                            value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: AppType.tabular(
                              theme.textTheme.bodyMedium!.copyWith(
                                color: valueColor ?? (enabled ? scheme.onSurfaceVariant : colors.textTertiary),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _ => heading,
                },
              ),
              if (trailing case final trailing?) ...[
                const SizedBox(width: 8),
                SwitchTheme(
                  data: SwitchTheme.of(context).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: trailing,
                ),
              ],
              if (showChevron) ...[
                const SizedBox(width: 4),
                if (opensExternally)
                  const ExternalGlyph()
                else if (expanded == null)
                  const OverviewChevron()
                else
                  DisclosureChevron(open: expanded),
              ],
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: onTap != null && trailing == null,
      enabled: enabled,
      expanded: expanded,
      label: semanticsLabel,
      child: row,
    );
  }
}

class DisclosureChevron extends StatelessWidget {
  const DisclosureChevron({super.key, required this.open});

  final bool open;

  static const inkCentre = Alignment((84 + 189.6) / 256 - 1, 0);

  static const inkRight = 189.6 / 256;

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: const Offset(OverviewChevron.nudge, 0),
    child: AnimatedRotation(
      turns: open ? .25 : 0,
      alignment: inkCentre,
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      child: ExcludeSemantics(child: Icon(AppIcons.disclosure, size: 20, color: DshColors.of(context).textTertiary)),
    ),
  );
}

class ExternalGlyph extends StatelessWidget {
  const ExternalGlyph({super.key});

  static const size = 18.0;

  static const inkRight = 233.6 / 256;

  static const _shift = OverviewChevron.nudge - 20 + 20 * DisclosureChevron.inkRight + size - size * inkRight;

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: const Offset(_shift, 0),
    child: ExcludeSemantics(
      child: Icon(AppIcons.openExternal, size: size, color: DshColors.of(context).textTertiary),
    ),
  );
}

class FieldSegmentRow<T> extends StatelessWidget {
  const FieldSegmentRow({
    super.key,
    required this.title,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.subtitle,
    this.subtitleColor,
    this.badge,
  });

  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? badge;
  final List<PillSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;

  static const badgeRoom = 56.0;

  static bool fitsInline(
    BuildContext context, {
    required String title,
    required List<String> labels,
    required double width,
    String? subtitle,
  }) {
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w;
    }

    final subtitleWidth = subtitle == null || subtitle.isEmpty
        ? 0.0
        : measure(subtitle, Theme.of(context).textTheme.bodySmall);
    final textWidth = math.max(measure(title, settingsTitleStyle(context)) + badgeRoom, subtitleWidth);
    return textWidth + 16 + SegmentedPill.naturalWidth(context, labels) <= width;
  }

  @override
  Widget build(BuildContext context) {
    final stackedCard = SegmentLayout.stackedOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 8, SettingsMetrics.inset, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inline =
              !stackedCard &&
              fitsInline(
                context,
                title: title,
                subtitle: subtitle,
                labels: [for (final s in segments) s.label],
                width: constraints.maxWidth,
              );
          final heading = FieldHeading(
            title: title,
            subtitle: subtitle,
            subtitleColor: subtitleColor,
            badge: badge,
            enabled: onChanged != null,
          );
          final pill = SegmentedPill<T>(segments: segments, selected: selected, onChanged: onChanged, expand: !inline);
          if (inline) {
            return ConstrainedBox(
              constraints: BoxConstraints(
                minHeight:
                    (subtitle == null || subtitle!.isEmpty
                        ? SettingsMetrics.rowHeight
                        : SettingsMetrics.rowHeightTwoLine) -
                    16,
              ),
              child: Row(
                children: [
                  Expanded(child: heading),
                  const SizedBox(width: 16),
                  pill,
                ],
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: SettingsMetrics.icon),
                child: Align(alignment: Alignment.centerLeft, child: heading),
              ),
              const SizedBox(height: 10),
              pill,
              const SizedBox(height: 4),
            ],
          );
        },
      ),
    );
  }
}

class SegmentLayout extends InheritedWidget {
  const SegmentLayout({super.key, required this.stacked, required super.child});

  final bool stacked;

  static bool stackedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SegmentLayout>()?.stacked ?? false;

  @override
  bool updateShouldNotify(SegmentLayout oldWidget) => stacked != oldWidget.stacked;
}
