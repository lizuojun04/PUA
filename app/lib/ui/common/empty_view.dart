import 'package:flutter/material.dart';

import '../theme/theme.dart';

class EmptyView extends StatelessWidget {
  const EmptyView({
    super.key,
    this.icon,
    this.art,
    required this.title,
    this.message,
    this.action,
    this.actionLabel,
    this.onAction,
    this.compact = false,
    this.padding,
  }) : assert(action == null || actionLabel == null, 'Pass either action or actionLabel, not both');

  final IconData? icon;
  final Widget? art;
  final String title;
  final String? message;
  final Widget? action;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final badge = compact ? 48.0 : 64.0;
    Widget? graphic = art;
    if (graphic == null && icon != null) {
      graphic = SizedBox.square(
        dimension: badge,
        child: GlassSurface(
          tier: GlassTier.card,
          circle: true,
          child: Center(
            child: Icon(icon, size: compact ? 22 : 28, color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      );
    }
    final button =
        action ??
        (actionLabel == null
            ? null
            : OutlinedButton(
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                  minimumSize: Size(0, compact ? 38 : 44),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                ),
                child: Text(actionLabel!),
              ));
    return Padding(
      padding: padding ?? EdgeInsets.symmetric(horizontal: compact ? 24 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (graphic != null) ...[graphic, SizedBox(height: compact ? 14 : 18)],
          Text(
            title,
            textAlign: TextAlign.center,
            style: compact ? theme.textTheme.titleSmall : theme.textTheme.titleMedium,
          ),
          if (message case final message?) ...[
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: (compact ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)?.copyWith(
                  color: colors.textTertiary,
                ),
              ),
            ),
          ],
          if (button != null) ...[SizedBox(height: compact ? 14 : 20), button],
        ],
      ),
    );
  }
}
