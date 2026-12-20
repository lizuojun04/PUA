// The desktop window's left column: where to go, the conversations, and this computer.
// Folded to 68 it keeps the icons where they were and lets the words go.
//
// ```
//   ▢ 对话                          ▢
//   ⬡ 蜂巢               1          ⬡
//   ▭ 设备               2          ▭
//   ◎ Agent                         ◎
//
//   最近                  ⋯  ✎      ✎
//   [全部] [运行中] [待确认]
//   今天
//     修复登录重复提交      ●
//     给设置页加深色模式
//   …
//   ● 书房电脑               ⚙      ●
//     2 台设备在线                   ⚙
// ```

import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:dsh_client/dsh_client.dart' show AgentBackendInfo, AgentLiveSession;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/drawer_view_state.dart';
import '../../state/hive_state.dart';
import '../../state/workspaces_state.dart';
import '../../ui/chat/agent/agent_mark.dart';
import '../../ui/common/scroll_edge_fade.dart';
import '../../ui/common/status_dot.dart';
import '../../state/hosts_state.dart';
import '../../ui/remote/host_jobs.dart';
import '../../ui/remote/host_switcher.dart';
import '../../ui/remote/remote_screen.dart';
import '../../ui/remote/host_key_dialog.dart';
import '../../ui/remote/ssh_host_form.dart';
import '../../ui/remote/agent_sign_in_page.dart' show AgentSignInPage;
import '../../ui/remote/channels/agent_channel_sheet.dart';
import '../../ui/remote/channels/channel_bits.dart' show agentHasChannels, agentRouteLabel;
import '../../ui/shell/drawer/drawer_actions.dart' show openDrawerViewOptions;
import '../../ui/shell/drawer/drawer_filter_bar.dart';
import '../../ui/shell/sessions_drawer.dart';
import '../../ui/theme/app_icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/workspace/workspace_switcher.dart';
import '../this_computer.dart';
import 'desktop_bits.dart';
import 'agent_order.dart';
import 'desktop_layout_state.dart';
import 'desktop_title_bar.dart';

class DesktopSidebar extends ConsumerWidget {
  const DesktopSidebar({
    super.key,
    this.fold = 0,
    this.foldListenable,
    required this.openWidth,
    required this.section,
    required this.onSection,
    required this.onNewChat,
    required this.onChatShown,
    required this.onFeatures,
    required this.onSettings,
    required this.onManageWorkspaces,
    this.onAgentSignIn,
  });

  /// 0 open, 1 folded; anything between while it moves (used when [foldListenable] is omitted).
  final double fold;

  /// Live fold progress animation (0 open, 1 folded), avoiding per-tick sidebar subtree rebuilds.
  final Animation<double>? foldListenable;

  /// Its width unfolded: what the list is laid out for while it folds.
  final double openWidth;
  final DesktopSection section;
  final ValueChanged<DesktopSection> onSection;
  final VoidCallback onNewChat;

  /// A conversation was picked in the list, or an agent row was clicked.
  final VoidCallback onChatShown;
  final VoidCallback onFeatures;
  final VoidCallback onSettings;
  final VoidCallback onManageWorkspaces;

  /// Opens sign-in beside the sidebar when an agent needs an account before use.
  final ValueChanged<String>? onAgentSignIn;

  /// Every icon in the column stands on this line, folded or not.
  static const iconCentre = DesktopTitleBar.foldKeyCentre;

  /// Rows and highlights keep this far from either side.
  static const edge = 10.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final foldAnim = foldListenable ?? AlwaysStoppedAnimation<double>(fold);
    // Keep _Chats isolated and mounted across fold/unfold so toggling the sidebar
    // neither rebuilds nor tears down the session list and filters.
    final chats = RepaintBoundary(
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: openWidth,
          maxWidth: openWidth,
          child: _Chats(
            onNewChat: onNewChat,
            onChatShown: onChatShown,
            onManageWorkspaces: onManageWorkspaces,
            onAgentSignIn: onAgentSignIn,
          ),
        ),
      ),
    );
    final collapsedNewChat = DesktopKey(icon: AppIcons.newChat, tooltip: l10n.commonNewChat, onPressed: onNewChat);
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        _Nav(section: section, onSection: onSection, fold: foldAnim),
        const SizedBox(height: 10),
        const _SidebarDivider(key: ValueKey('desktop-sidebar-nav-divider')),
        const SizedBox(height: 10),
        Expanded(
          child: AnimatedBuilder(
            animation: foldAnim,
            child: chats,
            builder: (context, child) {
              final f = foldAnim.value;
              final words = (1 - f * 1.8).clamp(0.0, 1.0);
              final showChats = words > 0;
              return Stack(
                children: [
                  Positioned.fill(
                    child: Offstage(
                      offstage: !showChats,
                      child: TickerMode(
                        enabled: showChats,
                        child: IgnorePointer(
                          ignoring: f > 0,
                          child: Opacity(opacity: words, child: child),
                        ),
                      ),
                    ),
                  ),
                  if (f > 0.5)
                    Positioned(
                      top: 0,
                      left: iconCentre - DesktopKey.defaultSize / 2,
                      child: Opacity(opacity: ((f - 0.5) * 2).clamp(0.0, 1.0), child: collapsedNewChat),
                    ),
                ],
              );
            },
          ),
        ),
        const _SidebarDivider(key: ValueKey('desktop-sidebar-footer-divider')),
        _Foot(
          fold: foldAnim,
          onDevices: () => onSection(DesktopSection.devices),
          onFeatures: onFeatures,
          onSettings: onSettings,
        ),
      ],
    );
    // High zoom leaves less height than the navigation, filters and footer combined.
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxHeight >= 520) return column;
        return SingleChildScrollView(child: SizedBox(height: 520, child: column));
      },
    );
  }
}

/// The four places, the highlight gliding to the one in front.
class _Nav extends ConsumerWidget {
  const _Nav({required this.section, required this.onSection, required this.fold});

  final DesktopSection section;
  final ValueChanged<DesktopSection> onSection;
  final Animation<double> fold;

  static const _row = 36.0;
  static const _gap = 2.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final waiting = ref.watch(hiveProvider.select((h) => h.rooms.where((room) => room.question != null).length));
    final online = ref.watch(thisComputerProvider.select((c) => c.gateway?.devices.where((d) => d.online).length)) ?? 0;
    final items = [
      (DesktopSection.chat, AppIcons.conversations, l10n.desktopChats, null),
      (DesktopSection.hive, AppIcons.hive, l10n.hiveTitle, waiting > 0 ? '$waiting' : null),
      (DesktopSection.devices, AppIcons.computer, l10n.desktopDevices, online > 0 ? '$online' : null),
      (DesktopSection.agents, AppIcons.subagents, l10n.desktopAgents, null),
    ];
    final index = items.indexWhere((item) => item.$1 == section);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return SizedBox(
      height: items.length * (_row + _gap) - _gap,
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: AppMotion.of(context, AppMotion.emphasized),
            curve: AppMotion.glide,
            top: index * (_row + _gap),
            left: DesktopSidebar.edge,
            right: DesktopSidebar.edge,
            height: _row,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: sessionSelectionColor(context),
                borderRadius: AppShape.radiusSm,
                border: Border.all(color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.14), width: 0.5),
              ),
            ),
          ),
          for (final (i, (place, icon, label, count)) in items.indexed)
            Positioned(
              top: i * (_row + _gap),
              left: DesktopSidebar.edge,
              right: DesktopSidebar.edge,
              height: _row,
              child: _NavRow(
                icon: icon,
                label: label,
                count: count,
                keys: commandKeys('${i + 1}'),
                selected: place == section,
                fold: fold,
                onTap: () => onSection(place),
              ),
            ),
        ],
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.label,
    required this.count,
    required this.keys,
    required this.selected,
    required this.fold,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String? count;
  final String keys;
  final bool selected;
  final Animation<double> fold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = DshColors.of(context);
    final iconLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - 9;
    final labelRow = Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            softWrap: false,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        if (count case final count?)
          Text(count, style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary))),
      ],
    );
    final row = DesktopHover(
      onTap: onTap,
      selected: selected,
      semanticLabel: label,
      child: Stack(
        children: [
          Positioned(
            left: iconLeft,
            top: 0,
            bottom: 0,
            child: Icon(icon, size: 18, color: selected ? theme.colorScheme.onSurface : colors.textTertiary),
          ),
          Positioned(
            left: iconLeft + 18 + 12,
            right: 10,
            top: 0,
            bottom: 0,
            child: AnimatedBuilder(
              animation: fold,
              child: labelRow,
              builder: (context, child) {
                final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
                return Offstage(
                  offstage: words <= 0,
                  child: Opacity(opacity: words, child: child),
                );
              },
            ),
          ),
        ],
      ),
    );
    return AnimatedBuilder(
      animation: fold,
      child: row,
      builder: (context, child) {
        final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
        return Tooltip(
          message: words < 0.5 ? '$label  $keys' : '',
          waitDuration: const Duration(milliseconds: 400),
          preferBelow: false,
          child: child,
        );
      },
    );
  }
}

/// The drawer's list and filters, under the agent engine switcher and the workspace row.
class _Chats extends ConsumerWidget {
  const _Chats({
    required this.onNewChat,
    required this.onChatShown,
    required this.onManageWorkspaces,
    this.onAgentSignIn,
  });

  final VoidCallback onNewChat;
  final VoidCallback onChatShown;
  final VoidCallback onManageWorkspaces;
  final ValueChanged<String>? onAgentSignIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final external = ref.watch(activeAgentBackendProvider) != null;
    final switcher =
        ref.watch(workspacesProvider.select((s) => s.ready)) || ref.watch(drawerScopeProvider)?.readOnly == true;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: HostChip(
                      onTap: () => showHostSheet(
                        context,
                        onManage: () =>
                            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RemoteScreen())),
                      ),
                    ),
                  ),
                  DesktopKey(
                    icon: AppIcons.sshHost,
                    tooltip: l10n.remoteAddSshHost,
                    onPressed: () async {
                      final ssh = await Navigator.of(context)
                          .push<SshHostConfig>(MaterialPageRoute(builder: (_) => const SshHostFormPage()));
                      if (ssh != null && context.mounted) await activateHost(context, ref, HostRef.ssh(ssh.id));
                    },
                  ),
                  if (ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh == false)))
                    DesktopKey(icon: AppIcons.jobs, tooltip: l10n.puaJobs, onPressed: () => showHostJobs(context, ref)),
                ],
              ),
            ),
            // Keep history reachable even with many agents or a short window.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.5),
              child: RepaintBoundary(
                child: DesktopAgentSwitcher(onChatShown: onChatShown, onSignIn: onAgentSignIn),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: DesktopSidebar.edge),
              child: Row(
                children: [
                  Expanded(
                    child: switcher
                        ? WorkspaceSwitcher(onManage: onManageWorkspaces)
                        : Padding(
                            padding: const EdgeInsets.only(left: 20),
                            child: Text(
                              l10n.desktopRecent,
                              style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                            ),
                          ),
                  ),
                  if (!external) ...[
                    DesktopKey(
                      icon: AppIcons.more,
                      tooltip: l10n.shellChatList,
                      onPressed: () => openDrawerViewOptions(context, ref),
                    ),
                    const SizedBox(width: 2),
                  ],
                  DesktopKey(
                    icon: AppIcons.newChat,
                    tooltip: '${l10n.commonNewChat}  ${commandKeys('N')}',
                    onPressed: onNewChat,
                  ),
                ],
              ),
            ),
            if (!external) ...[const SizedBox(height: 6), const DrawerFilterBar()],
            const SizedBox(height: 4),
            Expanded(
              child: ScrollEdgeFade(child: DrawerSessionList(onClose: onChatShown)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact mouse-friendly agent switcher above the desktop sidebar's conversation list.
class DesktopAgentSwitcher extends ConsumerWidget {
  const DesktopAgentSwitcher({super.key, required this.onChatShown, this.onSignIn});

  final VoidCallback onChatShown;
  final ValueChanged<String>? onSignIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    // Trigger cached agent detection promptly on desktop startup so the switcher
    // populates without requiring a visit to AgentsPage first.
    final backends = ref.watch(agentBackendsProvider.select((s) => s.value?.backends));
    final known = ref.watch(knownAgentsProvider);
    final effectiveKnown = known.isNotEmpty ? known : knownAgentsFromBackends(backends ?? const <AgentBackendInfo>[]);
    final hasNativeDsh = hostHasNativeDsh(
      connectionHasDsh: ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh)),
    );
    final detected = resolveAgentEngineOptions(
      known: effectiveKnown,
      dshLabel: l10n.agentBackendDsh,
      hasNativeDsh: hasNativeDsh,
    );
    if (detected.isEmpty) return const SizedBox.shrink();
    final order = ref.watch(desktopAgentOrder);
    final remaining = {for (final option in detected) option.iconId: option};
    final options = [for (final id in order) ?remaining.remove(id), ...remaining.values];

    final choice = ref.watch(activeAgentBackendProvider);
    final byId = {for (final b in backends ?? const <AgentBackendInfo>[]) b.id: b};
    final live = TickerMode.valuesOf(context).enabled
        ? ref.watch(agentLiveProvider).value ?? const <AgentLiveSession>[]
        : const <AgentLiveSession>[];
    StatusTone? toneOf(String id) {
      final mine = live.where((s) => s.backendId == id);
      if (mine.any((s) => s.status == 'requires-action')) return StatusTone.warn;
      return mine.any((s) => s.status == 'running') ? StatusTone.busy : null;
    }

    void pick(AgentEngineOption option) {
      if (option.signInMissing && option.backendId != null) {
        onSignIn?.call(option.backendId!);
        return;
      }
      if (choice != option.backendId) {
        unawaited(ref.read(agentBackendChoiceProvider.notifier).select(option.backendId));
      }
      onChatShown();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ReorderableListView.builder(
            primary: false,
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: DesktopSidebar.edge),
            buildDefaultDragHandles: false,
            itemExtent: 36,
            itemCount: options.length,
            onReorderItem: (from, to) => unawaited(ref.read(desktopAgentOrder.notifier).move(options, from, to)),
            proxyDecorator: (child, _, _) => Material(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: AppShape.radiusSm,
              child: child,
            ),
            itemBuilder: (context, i) {
              final option = options[i];
              final id = option.iconId;
              final backend = byId[id];
              return ReorderableDragStartListener(
                key: ValueKey('agent-slot-$id'),
                index: i,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: _DesktopAgentRow(
                    key: ValueKey('desktop-agent-row-$id'),
                    option: option,
                    backend: backend,
                    selected: choice == option.backendId,
                    tone: toneOf(id),
                    onTap: () => pick(option),
                    onRoute: agentHasChannels(backend)
                        ? () => unawaited(showAgentChannelSheet(context, ref, id))
                        : backend != null
                        ? () => unawaited(Navigator.of(context).push(AgentSignInPage.route(id)))
                        : null,
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        const _SidebarDivider(key: ValueKey('desktop-sidebar-switcher-divider')),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// Whisper-thin 0.5px hairline separating sidebar zones cleanly in Light and Dark themes.
class _SidebarDivider extends StatelessWidget {
  const _SidebarDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final hairline =
        DshSurfaces.maybeOf(context)?.card.hairline ??
        Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.45);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DesktopSidebar.edge),
      child: SizedBox(height: 0.5, child: ColoredBox(color: hairline)),
    );
  }
}

class _DesktopAgentRow extends StatelessWidget {
  const _DesktopAgentRow({
    super.key,
    required this.option,
    required this.backend,
    required this.selected,
    required this.onTap,
    required this.onRoute,
    this.tone,
  });

  final AgentEngineOption option;
  final AgentBackendInfo? backend;
  final bool selected;
  final StatusTone? tone;
  final VoidCallback onTap;
  final VoidCallback? onRoute;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final l10n = context.l10n;
    final ink = selected ? scheme.onSurface : scheme.onSurfaceVariant;
    final route = switch (backend) {
      AgentBackendInfo(activeChannel: != null) => agentRouteLabel(l10n, backend),
      AgentBackendInfo(apiKey: final key?) =>
        key.name.isEmpty ? l10n.agentAccountViaKey : l10n.agentAccountViaKeyNamed(key.name),
      AgentBackendInfo(auth: 'missing') => l10n.agentSignInMissing,
      AgentBackendInfo(auth: 'ok') => l10n.channelOfficial,
      AgentBackendInfo(oauth: 'missing') => l10n.agentSignInMissing,
      _ when agentHasChannels(backend) => l10n.channelOfficial,
      _ => onRoute == null ? '—' : l10n.agentSettingsSignIn,
    };
    final accent = scheme.primary.withValues(alpha: scheme.brightness == Brightness.dark ? 0.22 : 0.14);
    return DesktopHover(
      onTap: onTap,
      selected: selected,
      semanticLabel: option.label,
      rest: selected ? sessionSelectionColor(context) : null,
      border: selected ? BorderSide(color: accent, width: 0.5) : null,
      cursor: SystemMouseCursors.click,
      child: Padding(
        padding: const EdgeInsets.only(left: 10, right: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Row(
                children: [
                  AgentGlyph(id: option.iconId, label: option.label, size: 16, color: ink),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Tooltip(
                      message: option.label,
                      child: Text(
                        option.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontSize: 13,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: ink,
                        ),
                      ),
                    ),
                  ),
                  if (tone case final tone?) ...[const SizedBox(width: 5), StatusDot(tone: tone, size: 6)],
                ],
              ),
            ),
            Flexible(
              child: Tooltip(
                message: route,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('agent-route-${option.iconId}'),
                    borderRadius: AppShape.radiusSm,
                    onTap: onRoute,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              route,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: backend?.activeChannel != null
                                    ? scheme.primary
                                    : DshColors.of(context).textTertiary,
                              ),
                            ),
                          ),
                          if (onRoute != null) ...[
                            const SizedBox(width: 2),
                            Icon(AppIcons.disclosure, size: 12, color: DshColors.of(context).textTertiary),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// This computer: whether its host runs and who is connected; opens 设备.
class _Foot extends ConsumerWidget {
  const _Foot({required this.fold, required this.onDevices, required this.onFeatures, required this.onSettings});

  final Animation<double> fold;
  final VoidCallback onDevices;
  final VoidCallback onFeatures;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context), colors = DshColors.of(context);
    final (phase, hostName, online) = ref.watch(
      thisComputerProvider.select(
        (c) => (c.phase, c.gateway?.name ?? '', c.gateway?.devices.where((d) => d.online).length ?? 0),
      ),
    );
    final (tone, line) = switch (phase) {
      ThisComputerPhase.starting => (StatusTone.busy, l10n.desktopStarting),
      ThisComputerPhase.failed => (StatusTone.error, l10n.desktopFailed),
      ThisComputerPhase.ready => (
        online > 0 ? StatusTone.ok : StatusTone.idle,
        online > 0 ? l10n.desktopDevicesOnline(online) : l10n.desktopNoDeviceOnline,
      ),
    };
    final name = hostName.isNotEmpty ? hostName : l10n.desktopThisComputer;
    final dotLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - 4;
    final dot = StatusDot(tone: tone);
    final labels = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
        Text(
          line,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary)),
        ),
      ],
    );
    final featuresKey = DesktopKey(
      key: const ValueKey('desktop-sidebar-features'),
      icon: AppIcons.allFeatures,
      tooltip: l10n.hubSettingsAllFeatures,
      onPressed: onFeatures,
    );
    final settingsKey = DesktopKey(
      icon: AppIcons.settings,
      tooltip: '${l10n.commonSettings}  ${commandKeys(',')}',
      onPressed: onSettings,
    );
    final foldedKeyLeft = DesktopSidebar.iconCentre - DesktopSidebar.edge - DesktopKey.defaultSize / 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(DesktopSidebar.edge, 8, DesktopSidebar.edge, 10),
      child: AnimatedBuilder(
        animation: fold,
        builder: (context, _) {
          final words = (1 - fold.value * 1.8).clamp(0.0, 1.0);
          final open = words > 0;
          return SizedBox(
            height: lerpDouble(44, 44 + 2 * (4 + DesktopKey.defaultSize), 1 - words)!,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: open ? DesktopKey.defaultSize * 2 + 8 : 0,
                  top: 0,
                  height: 44,
                  child: Tooltip(
                    message: open ? '' : '$name · $line',
                    child: DesktopHover(
                      onTap: onDevices,
                      semanticLabel: '$name，$line',
                      child: Stack(
                        children: [
                          Positioned(left: dotLeft, top: 18, child: dot),
                          Positioned(
                            left: dotLeft + 8 + 15,
                            right: 8,
                            top: 0,
                            bottom: 0,
                            child: Offstage(
                              offstage: !open,
                              child: Opacity(opacity: words, child: labels),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // Beside the name unfolded, stacked under the dot folded.
                Positioned(
                  left: open ? null : foldedKeyLeft,
                  right: open ? DesktopKey.defaultSize + 4 : null,
                  top: open ? (44 - DesktopKey.defaultSize) / 2 : 44 + 4,
                  child: featuresKey,
                ),
                Positioned(
                  left: open ? null : foldedKeyLeft,
                  right: open ? 0 : null,
                  top: open ? (44 - DesktopKey.defaultSize) / 2 : 44 + 4 + DesktopKey.defaultSize + 4,
                  child: settingsKey,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
