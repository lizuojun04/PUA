import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agents_state.dart';
import '../../state/sessions_state.dart';
import '../common/fluid_bits.dart';
import '../common/status_dot.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'lineage_sheet.dart';
import 'team_page.dart';

final _currentAgentsProvider = Provider.autoDispose<(String, HeaderAgents)?>((ref) {
  final sessionId = ref.watch(currentSessionProvider);
  if (sessionId == null) return null;
  return (sessionId, ref.watch(headerAgentsProvider(sessionId)));
});

class HeaderLeadSlot extends ConsumerWidget {
  const HeaderLeadSlot({super.key, required this.menu, this.back});

  final Widget menu;

  final HeaderBack? back;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (back case final back?) {
      return HeaderBackPill(label: back.label, onTap: back.onTap);
    }
    final parent = ref.watch(_currentAgentsProvider)?.$2.parent;
    if (parent == null) return menu;
    return HeaderBackKey(parent: parent);
  }
}

typedef HeaderBack = ({String label, VoidCallback onTap});

class HeaderTitleText extends ConsumerWidget {
  const HeaderTitleText(this.title, {super.key, this.style});

  final String title;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parent = ref.watch(_currentAgentsProvider)?.$2.parent;
    final shown = parent?.label ?? title;
    return FluidTextSwap(
      value: shown,
      child: Text(shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
    );
  }
}

class HeaderTrailingSlot extends ConsumerWidget {
  const HeaderTrailingSlot({super.key, this.trailing});

  final Widget? trailing;

  static const gap = 8.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(_currentAgentsProvider);
    final agents = current?.$2;
    final key = agents == null ? null : HeaderAgentsKey(sessionId: current!.$1, agents: agents);
    final showsKey = agents != null && (agents.hasTeam || agents.children > 0);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showsKey) ...[const SizedBox(width: gap), key!],
        if (trailing case final trailing? when !(agents?.isChild ?? false)) ...[const SizedBox(width: gap), trailing],
      ],
    );
  }
}

class HeaderBackKey extends ConsumerWidget {
  const HeaderBackKey({super.key, required this.parent});

  final SubagentParent parent;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      HeaderBackPill(label: parent.parentTitle, onTap: () => selectConversation(ref, parent.address.parentSessionId));
}

class HeaderBackPill extends StatelessWidget {
  const HeaderBackPill({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  static const height = 44.0;
  static const padding = 12.0;
  static const maxWidth = 132.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: l10n.botsBackToParent(label),
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        style: DshThemeStyle.of(context).headerGlass(Theme.of(context).colorScheme),
        stadium: true,
        grouped: true,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: height, minWidth: height, maxWidth: maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: padding),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.back, size: 20, color: theme.colorScheme.onSurface),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HeaderAgentsKey extends StatelessWidget {
  const HeaderAgentsKey({super.key, required this.sessionId, required this.agents});

  final String sessionId;
  final HeaderAgents agents;

  static const height = 44.0;
  static const padding = 14.0;
  static const glyph = 18.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final team = agents.hasTeam ? agents.team : null;
    final count = agents.children;
    final running = agents.running > 0;
    final label = team != null
        ? (count > 0 ? l10n.botsTeamMemberCount(count) : l10n.botsAgentTeam)
        : running
        ? l10n.botsSubagentRunningCount(count, agents.running)
        : l10n.botsSubagentCount(count);
    final icon = Icon(
      team != null ? AppIcons.team : AppIcons.subagents,
      size: glyph,
      color: theme.colorScheme.onSurface,
    );
    final mark = SizedBox.square(
      dimension: glyph,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(child: icon),
          Positioned(
            top: -2,
            right: -3,
            child: AnimatedOpacity(
              opacity: running ? 1 : 0,
              duration: AppMotion.of(context, AppMotion.quick),
              child: TickerMode(
                enabled: running,
                child: const StatusDot(tone: StatusTone.busy, size: 7),
              ),
            ),
          ),
        ],
      ),
    );
    void open() {
      if (team != null) {
        Navigator.of(context).push(TeamPage.route(sessionId: sessionId));
      } else {
        showLineageSheet(context, sessionId: sessionId);
      }
    }

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: count == 0
            ? SizedBox.square(
                dimension: height,
                child: GlassSurface(
                  tier: GlassTier.chrome,
                  style: DshThemeStyle.of(context).headerGlass(Theme.of(context).colorScheme),
                  circle: true,
                  grouped: true,
                  onTap: open,
                  child: Center(child: mark),
                ),
              )
            : GlassSurface(
                tier: GlassTier.chrome,
                style: DshThemeStyle.of(context).headerGlass(Theme.of(context).colorScheme),
                stadium: true,
                grouped: true,
                onTap: open,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: height, minWidth: height),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: padding),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        mark,
                        const SizedBox(width: 6),
                        Text(
                          MediaQuery.sizeOf(context).width >= 600 && team == null
                              ? l10n.botsSubagentCount(count)
                              : '$count',
                          style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(fontSize: 13, height: 1.2)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
