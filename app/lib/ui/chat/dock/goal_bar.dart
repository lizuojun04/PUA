import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/goal_dock_state.dart';
import '../../common/fluid_bits.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'dock_pill.dart';

class GoalBar extends StatelessWidget {
  const GoalBar({super.key, required this.goal, this.onTap});

  final DockGoal goal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final look = GoalLook.of(goal, colors: colors, dsh: dsh);
    final objective = goalHeadline(goal.goal.objective);
    return Semantics(
      button: onTap != null,
      label: look.state == null
          ? l10n.chatGoalSemantics(objective)
          : l10n.chatGoalStateSemantics(objective, look.state!),
      onTapHint: l10n.chatGoalActions,
      onTap: onTap,
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: onTap,
        child: DockRow(
          leading: DockGlyph.icon(look.icon, color: look.iconColor),
          content: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.quick),
            layoutBuilder: (current, previous) =>
                Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
            child: Row(
              key: ValueKey('$objective\u0000${look.state}'),
              children: [
                Text(l10n.chatGoal, style: DockText.title(context)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    objective,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: DockText.detail(context, color: goal.stopped ? dsh.textTertiary : null),
                  ),
                ),
              ],
            ),
          ),
          accessory: look.state == null
              ? null
              : Text(look.state!, style: DockText.title(context, color: look.stateColor)),
          trailing: DockGlyph(
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              child: goal.busy
                  ? AppMotion.fluid(context)
                        ? QuietArc(key: const ValueKey('busy'), size: 14, color: dsh.textTertiary)
                        : SizedBox.square(
                            key: const ValueKey('busy'),
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 1.6, color: dsh.textTertiary),
                          )
                  : Icon(AppIcons.more, key: const ValueKey('more'), size: DockGlyph.iconSize, color: dsh.textTertiary),
            ),
          ),
        ),
      ),
    );
  }
}

String goalHeadline(String objective) {
  for (final line in objective.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return objective.trim();
}

class GoalLook {
  const GoalLook({required this.icon, required this.iconColor, required this.status, this.state, this.stateColor});

  factory GoalLook.of(DockGoal goal, {required ColorScheme colors, required DshColors dsh}) {
    if (goal.phase == GoalPhase.blocked) {
      return GoalLook(
        icon: AppIcons.error,
        iconColor: dsh.warning,
        status: appL10n.chatGoalBlocked,
        state: appL10n.chatGoalBlocked,
        stateColor: dsh.warning,
      );
    }
    if (goal.stopped) {
      return GoalLook(
        icon: AppIcons.paused,
        iconColor: dsh.textTertiary,
        status: appL10n.commonPaused,
        state: appL10n.commonPaused,
        stateColor: dsh.textTertiary,
      );
    }
    return GoalLook(icon: AppIcons.goal, iconColor: colors.onSurfaceVariant, status: appL10n.commonInProgress);
  }

  final IconData icon;
  final Color iconColor;

  final String status;

  final String? state;
  final Color? stateColor;
}
