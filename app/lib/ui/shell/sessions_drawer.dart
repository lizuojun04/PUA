// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/agent_engine_bar.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../plugins/native/native_model.dart' show NativeAction;
import '../../plugins/native/native_state.dart' show nativePluginTitleProvider, nativeSessionActionsProvider;
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../runtime/local_footprint.dart';
import '../../state/agent_backend_state.dart';
import '../../state/bots_state.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../../state/primary_agent.dart';
import '../../state/drawer_view_state.dart';
import '../../state/session_attention_state.dart';
import '../../state/session_deletion_state.dart';
import '../../state/session_list_refresh.dart';
import '../../state/sessions_state.dart';
import '../../state/read_list_cache.dart';
import '../../state/read_list_identity.dart';
import '../../state/workspaces_state.dart';
import '../bots/bots_page.dart' show BotsPage, UnreadBadge;
import '../chat/media/media_format.dart' show chatTitleShown;
import '../common/app_sheet.dart';
import '../common/empty_view.dart';
import '../common/pressable.dart';
import '../common/scroll_edge_fade.dart';
import '../common/smooth_size.dart';
import '../common/read_list_status.dart';
import '../common/status_dot.dart';
import '../engine/file_sharing_actions.dart';
import '../engine/root_maintenance_banner.dart';
import '../onboarding/local_install.dart';
import '../plugins/native/native_taps.dart' show nativeControlKey, nativeWorkOfProvider, runNativeAction;
import '../remote/host_status.dart';
import '../remote/host_switcher.dart' show showHostSheet;
import '../remote/network_details_sheet.dart' show showRemoteNetworkDetails;
import '../safe_mode/engine_failure_card.dart';
import '../safe_mode/safe_mode_banner.dart';
import '../share/share_entry.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../workspace/text_prompt.dart';
import '../workspace/workspace_switcher.dart';
import '../workspace/workspaces_page.dart';
import 'adaptive/adaptive_layout.dart' show WindowClass;
import 'account_notice_card.dart';
import 'auto_resume_banner.dart';
import 'drawer_top_line.dart';
import 'drawer/agent_session_list.dart';
import 'drawer/drawer_actions.dart';
import 'drawer/drawer_destination.dart';
import 'drawer/archive_notice.dart';
import 'drawer/drawer_filter_bar.dart';
import 'drawer/drawer_list.dart';
import 'drawer/selection_bars.dart';
import 'drawer/session_deletion.dart';
import 'session_search_page.dart';

export '../../state/drawer_view_state.dart' show SessionDay, sessionDayOf;
export 'drawer/drawer_destination.dart';
export 'drawer/session_tile.dart' show SessionTile;

String sessionTitle(SessionSummary s) {
  final t = s.title?.trim();
  return t == null || t.isEmpty ? appL10n.commonUntitledChat : chatTitleShown(t);
}

Color sessionSelectionColor(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return scheme.primary.withValues(alpha: scheme.brightness == Brightness.dark ? 0.18 : 0.09);
}

class SessionsDrawer extends ConsumerWidget {
  const SessionsDrawer({
    super.key,
    required this.onClose,
    required this.onOpen,
    this.now,
    this.identityBarHeight,
    this.drawerMotion,
  });

  final VoidCallback onClose;
  final ValueChanged<DrawerDestination> onOpen;

  final DateTime? now;

  final ValueNotifier<double>? identityBarHeight;

  final Animation<double>? drawerMotion;

  static const contentEdge = 10.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(primaryAgentProvider);
    void newChat() {
      startPrimaryChat(ref);
      onClose();
    }

    void manageWorkspaces() {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage()));
      Future<void>.delayed(AppMotion.slow, onClose);
    }

    final selecting =
        ref.watch(drawerSelectionProvider.select((s) => s != null)) && ref.watch(drawerScopeProvider)?.readOnly != true;
    ref.listen(drawerSeenProvider, (_, _) {});
    ref.listen(sessionsProvider, (_, next) {
      if (!next.hasValue || next.isLoading) return;
      final known = {for (final s in ref.read(sessionsProvider.notifier).allSessions) s.sessionId};
      if (known.isNotEmpty) unawaited(ref.read(drawerViewProvider.notifier).forgetMissing(known));
    });
    if (selecting && !TickerMode.valuesOf(context).enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) ref.read(drawerSelectionProvider.notifier).end();
      });
    }
    final quick = AppMotion.of(context, AppMotion.quick);
    final short = MediaQuery.sizeOf(context).height < WindowClass.compactHeight;
    final switcher =
        ref.watch(workspacesProvider.select((s) => s.ready)) || ref.watch(drawerScopeProvider)?.readOnly == true;
    final top = <Widget>[
      AnimatedSwitcher(
        duration: quick,
        child: selecting
            ? DrawerSelectionHeader(key: const ValueKey('selecting'), now: now)
            : Padding(
                key: const ValueKey('brand'),
                padding: const EdgeInsets.fromLTRB(20, 14, 10, 10),
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    children: [
                      const Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FittedBox(fit: BoxFit.scaleDown, child: DrawerTopLine()),
                        ),
                      ),
                      NewChatButton(onTap: newChat, compact: NewChatButton.widthOf(context) > box.maxWidth),
                    ],
                  ),
                ),
              ),
      ),
      SafeModeBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onDetails: () => onOpen(DrawerDestination.engine),
      ),
      RootMaintenanceBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onDetails: () => onOpen(DrawerDestination.engine),
      ),
      AutoResumeBanner(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        onOpen: (id) {
          ref.read(currentSessionProvider.notifier).select(id);
          onClose();
        },
      ),
      AccountNoticeCard(padding: const EdgeInsets.fromLTRB(10, 0, 10, 8), onLeave: onClose),
      SessionSearchBar(
        onClose: onClose,
        trailing: switcher ? null : _ViewOptionsKey(onClose: onClose, besideSearch: true),
      ),
      AgentEngineBar(onLeave: onClose),
      if (switcher)
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: Row(
            children: [
              Expanded(child: WorkspaceSwitcher(onManage: manageWorkspaces)),
              _ViewOptionsKey(onClose: onClose),
            ],
          ),
        ),
      if (ref.watch(activeAgentBackendProvider) == null)
        SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.topCenter,
          child: const DrawerFilterBar(),
        ),
    ];
    final list = ScrollEdgeFade(
      child: DrawerSessionList(onClose: onClose, now: now),
    );

    const radius = BorderRadius.only(topRight: Radius.circular(AppShape.xl), bottomRight: Radius.circular(AppShape.xl));
    final content = Material(
      type: MaterialType.transparency,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (short)
              Expanded(
                child: NestedScrollView(
                  headerSliverBuilder: (context, _) => [
                    SliverToBoxAdapter(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top),
                    ),
                  ],
                  body: list,
                ),
              )
            else ...[
              ...top,
              Expanded(child: list),
            ],
            _ReportHeight(
              height: identityBarHeight,
              child: Stack(
                children: [
                  AnimatedOpacity(
                    opacity: selecting ? 0 : 1,
                    duration: quick,
                    child: IgnorePointer(
                      ignoring: selecting,
                      child: ExcludeSemantics(
                        excluding: selecting,
                        child: IdentityBar(
                          onHost: () => showHostSheet(context, onManage: () => onOpen(DrawerDestination.remote)),
                          onLocalDetails: () => onOpen(DrawerDestination.engine),
                          onFeatures: () => onOpen(DrawerDestination.features),
                          onSettings: () => onOpen(DrawerDestination.settings),
                          onSettingsHold: () => onOpen(DrawerDestination.settingsSearch),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: AnimatedSwitcher(
                      duration: quick,
                      child: selecting
                          ? SelectionActionBar(
                              key: const ValueKey('selecting'),
                              onMove: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  moveToFolderFlow(
                                    context,
                                    ref,
                                    ref.read(drawerSelectionProvider)?.toList() ?? const [],
                                  );
                                }
                              },
                              onPin: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) pinSelectionFlow(context, ref);
                              },
                              onArchive: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  archiveSelectionFlow(context, ref);
                                }
                              },
                              onDelete: () {
                                if (ref.read(drawerScopeProvider)?.readOnly == false) {
                                  unawaited(deleteSelectionFlow(context, ref));
                                }
                              },
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final motion = drawerMotion;
    if (motion == null) {
      return GlassSurface(tier: GlassTier.sheet, borderRadius: radius, child: content);
    }
    return SlidingGlass(motion: motion, tier: GlassTier.sheet, borderRadius: radius, child: content);
  }
}

class _ReportHeight extends SingleChildRenderObjectWidget {
  const _ReportHeight({required this.height, required super.child});

  final ValueNotifier<double>? height;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderReportHeight(height);

  @override
  void updateRenderObject(BuildContext context, _RenderReportHeight renderObject) => renderObject.height = height;
}

class _RenderReportHeight extends RenderProxyBox {
  _RenderReportHeight(this.height);

  ValueNotifier<double>? height;

  @override
  void performLayout() {
    super.performLayout();
    final target = height;
    final value = size.height;
    if (target == null || target.value == value) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (attached && identical(height, target)) target.value = value;
    });
  }
}

class NewChatButton extends StatelessWidget {
  const NewChatButton({super.key, required this.onTap, this.compact = false});

  final VoidCallback onTap;

  final bool compact;

  static double widthOf(BuildContext context) {
    final label = TextPainter(
      text: TextSpan(text: context.l10n.commonNewChat, style: Theme.of(context).textTheme.labelLarge),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    final width = 12 + 20 + 4 + label.width + 15;
    label.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      label: l10n.commonNewChat,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        child: Material(
          color: scheme.primary,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
              child: compact
                  ? Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Icon(AppIcons.newChat, size: 20, color: scheme.onPrimary),
                    )
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 15, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.newChat, size: 20, color: scheme.onPrimary),
                          const SizedBox(width: 4),
                          Text(
                            l10n.commonNewChat,
                            style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimary),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ViewOptionsKey extends ConsumerWidget {
  const _ViewOptionsKey({required this.onClose, this.besideSearch = false});

  final VoidCallback onClose;

  final bool besideSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeAgentBackendProvider) != null) return const SizedBox.shrink();
    final scope = ref.watch(drawerScopeProvider);
    final filtered = ref.watch(drawerFilterProvider) != DrawerFilter.all;
    ref.watch(sessionsProvider);
    late final hasArchived = ref.read(sessionsProvider.notifier).archivedSessions.isNotEmpty;
    if (scope == null || (scope.sessions.isEmpty && !filtered && !hasArchived)) return const SizedBox.shrink();
    return Padding(
      padding: besideSearch ? const EdgeInsets.only(left: 6) : const EdgeInsets.only(right: 10),
      child: DrawerViewButton(onTap: () => openDrawerViewOptions(context, ref, onClose: onClose)),
    );
  }
}

class DrawerSessionList extends ConsumerWidget {
  const DrawerSessionList({super.key, required this.onClose, this.now});

  final VoidCallback onClose;
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (ref.watch(activeAgentBackendProvider) != null) return AgentSessionDrawerList(onClose: onClose);
    if (ref.watch(activeConnectionProvider.select((c) => c.value?.hasDsh == false))) {
      final scanning = ref.watch(agentBackendsScanProvider.select((s) => s.loading || s.isRescanning));
      return _Centered(
        child: EmptyView(compact: true, title: scanning ? l10n.agentBackendDetecting : l10n.agentBackendHistoryEmpty),
      );
    }
    final sessions = ref.watch(sessionsProvider);
    if (TickerMode.valuesOf(context).enabled && ModalRoute.isCurrentOf(context) != false) {
      ref.watch(sessionListRefreshProvider(SessionArchiveFilter.active));
    }
    final identity = ref.watch(readListIdentityProvider);
    final workspace = ref.watch(selectedWorkspaceProvider);
    final scope = ref.watch(drawerScopeProvider);
    if (scope == null) {
      final liveConn = ref.watch(readListLiveConnectionProvider);
      if (liveConn == null && !sessions.isLoading) return const _EmptyState();
      if (sessions.hasError) {
        return _Centered(
          child: EmptyView(
            compact: true,
            icon: AppIcons.offline,
            title: l10n.shellChatsLoadFailed,
            actionLabel: l10n.commonRetry,
            onAction: () => ref.read(sessionsProvider.notifier).refresh(),
          ),
        );
      }
      if (liveConn != null && liveConn.hasDsh && !sessions.isLoading && sessions.hasValue) {
        final prefs = ref.watch(workspacePrefsProvider);
        final registry = ref.watch(workspacesProvider);
        final cache = ref.read(readListCacheProvider);
        final registryCurrent = cache.current(registry, identity, liveConn.client);
        final staleWorkspace =
            prefs.loaded &&
            prefs.selected != null &&
            (registry.status == WorkspacesStatus.failed || (registryCurrent && registry.ready && workspace == null));
        if (staleWorkspace) {
          final staleId = prefs.selected;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted) return;
            if (ref.read(workspacePrefsProvider).selected == staleId) {
              unawaited(ref.read(workspacePrefsProvider.notifier).select(null));
            }
          });
        }
        if (sessions.value!.isEmpty && cache.current(sessions.value!, identity, liveConn.client)) {
          return const _EmptyState();
        }
      }
      return const _SkeletonList();
    }
    final botReady = ref.watch(dsBotProvider.select((s) => s.ready));
    final showBots = scope.bots.isNotEmpty || (workspace == null && botReady);
    if (scope.sessions.isEmpty && !showBots && ref.watch(drawerViewProvider).folders.isEmpty) {
      if (scope.readOnly) return _Centered(child: Text(readListStatusText(scope.status)));
      return workspace == null ? const _EmptyState() : const _WorkspaceEmptyState();
    }
    return DrawerConversationList(
      now: now,
      onNewChat: onClose,
      readOnly: scope.readOnly,
      leading: showBots
          ? DsBotDrawerRow(
              running: scope.bots.any((s) => s.running),
              onTap: () {
                Navigator.of(context).push(BotsPage.route());
                Future<void>.delayed(AppMotion.slow, onClose);
              },
            )
          : null,
      onOpen: (id) {
        if (ref.read(readListIdentityProvider) != identity ||
            ref.read(drawerScopeProvider)?.sessions.any((s) => s.sessionId == id) != true) {
          return;
        }
        ref.read(currentSessionProvider.notifier).select(id);
        onClose();
      },
      onLongPress: (s) {
        final current = ref.read(drawerScopeProvider);
        if (ref.read(readListIdentityProvider) == identity &&
            current?.readOnly == false &&
            current!.sessions.any((row) => identical(row, s))) {
          _showActions(context, ref, s);
        }
      },
    );
  }

  Future<void> _showActions(BuildContext context, WidgetRef ref, SessionSummary s) async {
    final owner = captureSessionDeletionOwner(ref);
    try {
      await _showOwnedActions(context, ref, s, owner);
    } finally {
      owner?.close();
    }
  }

  Future<void> _showOwnedActions(
    BuildContext context,
    WidgetRef ref,
    SessionSummary s,
    SessionDeletionOwner? deletionOwner,
  ) async {
    final title = sessionTitle(s);
    final workspaces = ref.read(workspacesProvider);
    final organization = ref.read(drawerOrganizationProvider);
    final pinned = organization.isPinned(s.sessionId);
    final inFolder = organization.folderIdFor(s.sessionId) != null;
    final action = await showAppSheet<Object>(
      context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SheetHeader(title),
                SheetGroup(
                  children: [
                    if (workspaces.ready)
                      ListTile(
                        leading: Icon(pinned ? AppIcons.pinActive : AppIcons.pin),
                        title: Text(pinned ? context.l10n.shellUnpin : context.l10n.commonPin),
                        onTap: () => Navigator.pop(sheet, pinned ? 'unpin' : 'pin'),
                      ),
                    ListTile(
                      leading: const Icon(AppIcons.rename),
                      title: Text(context.l10n.commonRename),
                      onTap: () => Navigator.pop(sheet, 'rename'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.moveToFolder),
                      title: Text(inFolder ? context.l10n.shellMoveToOtherFolder : context.l10n.shellMoveToFolder),
                      onTap: () => Navigator.pop(sheet, 'folder'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.share),
                      title: Text(context.l10n.commonShare),
                      onTap: () => Navigator.pop(sheet, 'share'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.multiSelect),
                      title: Text(context.l10n.shellMultiSelect),
                      onTap: () => Navigator.pop(sheet, 'select'),
                    ),
                    ListTile(
                      leading: const Icon(AppIcons.archive),
                      title: Text(context.l10n.shellArchive),
                      subtitle: Text(context.l10n.shellArchiveStopsTurn),
                      onTap: () => Navigator.pop(sheet, 'archive'),
                    ),
                    SessionDeleteTile(
                      ids: [s.sessionId],
                      owner: deletionOwner,
                      onTap: () {
                        if (deletionOwner?.isCurrent(ref) == true) Navigator.pop(sheet, 'delete');
                      },
                    ),
                  ],
                ),
                _SessionPluginActionGroups(
                  sessionId: s.sessionId,
                  owner: deletionOwner,
                  onPick: (picked) => Navigator.pop(sheet, picked),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action is NativeAction) {
      if (deletionOwner?.isCurrent(ref) != false) {
        unawaited(
          runNativeAction(
            context,
            ref,
            action,
            scope: DshGoScope(sessionId: s.sessionId),
            onReveal: onClose,
          ),
        );
      }
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (action) {
      case 'pin' || 'unpin':
        try {
          final notifier = ref.read(workspacesProvider.notifier);
          for (final id in organization.pinTargets(s.sessionId)) {
            if (!context.mounted || deletionOwner?.isCurrent(ref) != true) return;
            await (action == 'pin' ? notifier.pinSession(id) : notifier.unpinSession(id));
          }
        } catch (_) {
          messenger?.showSnackBar(
            SnackBar(content: Text(action == 'pin' ? appL10n.shellPinFailed : appL10n.shellUnpinFailed)),
          );
        }
      case 'share':
        await shareConversation(context, s.sessionId);
      case 'folder':
        await moveToFolderFlow(context, ref, [s.sessionId]);
      case 'select':
        ref.read(drawerSelectionProvider.notifier).start(s.sessionId);
      case 'rename':
        final next = await _askTitle(context, s.title?.trim() ?? '');
        if (next == null || next.isEmpty || next == s.title) return;
        try {
          await ref.read(sessionsProvider.notifier).rename(s.sessionId, next);
        } catch (_) {
          messenger?.showSnackBar(SnackBar(content: Text(appL10n.shellRenameFailed)));
        }
      case 'delete':
        if (deletionOwner != null && deletionOwner.isCurrent(ref)) {
          await deleteSessionsFlow(context, ref, [s.sessionId], owner: deletionOwner);
        }
      case 'archive':
        unawaited(
          scheduleArchiveNotice(context, ref, [
            s.sessionId,
          ], s.running ? appL10n.shellChatStoppedArchived(title) : appL10n.shellChatArchived(title)),
        );
    }
  }

  Future<String?> _askTitle(BuildContext context, String initial) {
    return showTextPrompt(
      context,
      title: context.l10n.shellRenameChat,
      initial: initial,
      hint: context.l10n.shellChatTitle,
      maxLength: 80,
    );
  }
}

class _SessionPluginActionGroups extends ConsumerWidget {
  const _SessionPluginActionGroups({required this.sessionId, required this.owner, required this.onPick});

  final String sessionId;
  final SessionDeletionOwner? owner;
  final ValueChanged<NativeAction> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pluginActions = ref.watch(nativeSessionActionsProvider);
    if (pluginActions.isEmpty) return const SizedBox.shrink();
    final grouped = <String, List<NativeAction>>{};
    for (final action in pluginActions) {
      (grouped[action.package] ??= []).add(action);
    }
    final current = owner?.isCurrent(ref) != false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final MapEntry(key: pkg, value: actions) in grouped.entries)
          SheetGroup(
            title: ref.watch(nativePluginTitleProvider(pkg)),
            children: [for (final action in actions) _tile(context, ref, action, current: current)],
          ),
      ],
    );
  }

  Widget _tile(BuildContext context, WidgetRef ref, NativeAction action, {required bool current}) {
    final work = action.effects.isEmpty
        ? ref.watch(
            nativeWorkOfProvider(nativeControlKey(action.package, action.surface, action.id, sessionId: sessionId)),
          )
        : null;
    final busy = work != null;
    final enabled = current && !busy;
    return ListTile(
      key: ValueKey('drawer-session-action|${action.package}|${action.id}'),
      enabled: enabled,
      leading: Icon(action.icon ?? AppIcons.plugin),
      title: Text(action.label),
      subtitle: busy ? Text(work.label ?? context.l10n.plugslotsWorking) : null,
      trailing: busy ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8)) : null,
      onTap: enabled
          ? () {
              if (owner?.isCurrent(ref) != false) onPick(action);
            }
          : null,
    );
  }
}

class DsBotDrawerRow extends ConsumerWidget {
  const DsBotDrawerRow({super.key, required this.running, required this.onTap});

  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final unread = ref.watch(dsBotInboxProvider.select((i) => i.total));
    final shape = Squircle.border(AppShape.md);
    return Semantics(
      button: true,
      label: [
        'DS Bot',
        if (running) l10n.shellCurrentlyRunning,
        if (unread > 0) l10n.shellUnreadCount(unread),
      ].join(l10n.shellSemanticsSeparator),
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            splashFactory: rowSplash(context),
            customBorder: shape,
            child: SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Icon(AppIcons.bot, size: 20, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'DS Bot',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: 15,
                          height: 1.4,
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (running) ...[const SizedBox(width: 10), const StatusDot(tone: StatusTone.busy, size: 7)],
                    if (unread > 0) ...[const SizedBox(width: 10), UnreadBadge(unread)],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkeletonList extends StatefulWidget {
  const _SkeletonList();

  @override
  State<_SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<_SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: AppMotion.breath);
  late final Animation<double> _opacity = _breath.drive(
    Tween(begin: 0.55, end: 1.0).chain(CurveTween(curve: AppMotion.std)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _breath
        ..stop()
        ..value = 1;
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fill = scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.09 : 0.07);
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: ShapeDecoration(color: fill, shape: const StadiumBorder()),
    );
    const widths = [0.72, 0.5, 0.64, 0.42, 0.58];
    return Semantics(
      label: l10n.shellLoadingChats,
      child: FadeTransition(
        opacity: _opacity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final row = constraints.maxWidth - 40;
            return ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 19, bottom: 9),
                  child: Align(alignment: Alignment.centerLeft, child: bar(28, 8)),
                ),
                for (final w in widths)
                  SizedBox(
                    height: 44,
                    child: Align(alignment: Alignment.centerLeft, child: bar(row * w, 10)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Centered extends StatelessWidget {
  const _Centered({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Align(
            alignment: const Alignment(0, -0.4),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: child),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceEmptyState extends ConsumerWidget {
  const _WorkspaceEmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return _Centered(
      child: EmptyView(
        compact: true,
        icon: AppIcons.folderOpen,
        title: l10n.shellWorkspaceNoChats,
        message: l10n.shellWorkspaceNewChatsHint,
        actionLabel: l10n.remoteWorkspaceAllChats,
        onAction: () => ref.read(workspacePrefsProvider.notifier).select(null),
      ),
    );
  }
}

class _EmptyState extends ConsumerWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final host = ref.watch(activeHostProvider);
    if (!host.isLocal) return _RemoteEmptyState(host: host);
    final status = ref.watch(localRuntimeProvider.select((s) => s.status));
    if (status.rootMaintenanceEnabled) {
      return _Centered(
        child: EmptyView(
          compact: true,
          icon: AppIcons.tool,
          title: l10n.fileSharingBannerTitle,
          message: l10n.fileSharingBannerBody,
          actionLabel: l10n.fileSharingBannerExitAndStart,
          onAction: () => unawaited(FileSharingActions.disableRootMaintenance(context, restart: true)),
        ),
      );
    }
    if (EngineFailureCard.visibleFor(status)) {
      return const SingleChildScrollView(padding: EdgeInsets.fromLTRB(10, 8, 10, 16), child: EngineFailureCard());
    }
    final view = switch (status.phase) {
      RuntimePhase.running => EmptyView(
        compact: true,
        icon: AppIcons.chat,
        title: l10n.shellNoChatsYet,
        message: l10n.shellNewChatsHint,
      ),
      RuntimePhase.starting => EmptyView(
        compact: true,
        icon: AppIcons.loading,
        title: l10n.shellEngineStarting,
        message: l10n.shellChatsAfterStarting,
      ),
      RuntimePhase.installed || RuntimePhase.error => EmptyView(
        compact: true,
        icon: AppIcons.power,
        title: l10n.shellEngineNotRunning,
        message: l10n.shellChatsAfterStarting,
        actionLabel: l10n.shellStartEngine,
        onAction: () => unawaited(EngineControl.ensureStarted(ProviderScope.containerOf(context))),
      ),
      RuntimePhase.notInstalled when status.runtimeMissing => switch (localMissingCopy(
        l10n,
        available: ref.watch(localRuntimeProvider.select((s) => s.available)),
      )) {
        final copy => EmptyView(
          compact: true,
          icon: AppIcons.thisPhone,
          title: copy.title,
          actionLabel: copy.action,
          onAction: () => unawaited(openLocalInstall(context)),
        ),
      },
      _ => EmptyView(
        compact: true,
        icon: AppIcons.power,
        title: l10n.shellEngineNotRunning,
        message: l10n.shellEngineStatusHint,
      ),
    };
    return _Centered(child: view);
  }
}

class _RemoteEmptyState extends ConsumerWidget {
  const _RemoteEmptyState({required this.host});

  final HostRef host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = ref.watch(hostNameProvider(host)) ?? l10n.commonRemoteHost;
    final status = ref.watch(hostLinkStatusProvider(host)).value ?? HostLinkStatus.idle;
    final liveConnected = ref.watch(
      activeConnectionProvider.select(
        (c) =>
            !c.isLoading &&
            !c.hasError &&
            c.value != null &&
            c.value!.hasDsh &&
            c.value!.kind == host.kind &&
            c.value!.hostId == host.id,
      ),
    );
    void retry() => ref.read(remoteConnectionProvider(host).notifier).retry();
    final effectivePhase = status.phase == HostLinkPhase.idle && liveConnected ? HostLinkPhase.connected : status.phase;
    final view = switch (effectivePhase) {
      HostLinkPhase.connected => EmptyView(
        compact: true,
        icon: AppIcons.chat,
        title: l10n.shellNoChatsYet,
        message: l10n.shellNewChatsHint,
      ),
      HostLinkPhase.failed => EmptyView(
        compact: true,
        icon: AppIcons.disconnected,
        title: l10n.shellHostUnreachable(name),
        message: status.error?.message ?? l10n.commonConnectionFailed,
        actionLabel: status.error?.retryable ?? true ? l10n.commonRetry : null,
        onAction: retry,
      ),
      HostLinkPhase.reconnecting => EmptyView(
        compact: true,
        icon: AppIcons.reconnecting,
        title: l10n.shellHostReconnecting(name),
        message: status.error?.message,
        actionLabel: l10n.shellRetryNow,
        onAction: retry,
      ),
      _ => EmptyView(
        compact: true,
        icon: AppIcons.reconnecting,
        title: l10n.shellHostConnecting(name),
        message: status.step == null ? l10n.shellHostChatsAfterConnecting : '${status.step!.label}…',
      ),
    };
    return _Centered(child: view);
  }
}

class IdentityBar extends ConsumerWidget {
  const IdentityBar({
    super.key,
    required this.onHost,
    required this.onFeatures,
    required this.onSettings,
    this.onSettingsHold,
    this.onLocalDetails,
  });

  final VoidCallback onHost;

  final VoidCallback? onLocalDetails;

  final VoidCallback onFeatures;
  final VoidCallback onSettings;

  final VoidCallback? onSettingsHold;

  static const keySize = 44.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? (host.isLocal ? l10n.commonThisPhone : l10n.commonRemoteHost);
    final view = watchHostStatus(ref, host, showRelayPath: true);
    final statusLabel = view.label;
    final tint = hostKindTint(host.kind);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 13),
      child: Row(
        children: [
          Expanded(
            child: Row(
              key: const ValueKey('identity-host-controls'),
              children: [
                const SizedBox(width: 6),
                IconButton(
                  key: const ValueKey('identity-host-details'),
                  tooltip: host.isLocal ? l10n.phoneEngineTitle : l10n.remoteNetworkDetails,
                  onPressed: host.isLocal ? onLocalDetails : () => showRemoteNetworkDetails(context, host),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints.tightFor(width: keySize, height: keySize),
                  style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  icon: DecoratedBox(
                    decoration: ShapeDecoration(color: colors.identity[tint], shape: const CircleBorder()),
                    child: SizedBox.square(
                      dimension: 36,
                      child: Icon(hostKindIcon(host.kind), size: 19, color: colors.onIdentity[tint]),
                    ),
                  ),
                ),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: l10n.shellCurrentHostLabel(name, statusLabel),
                    onTap: onHost,
                    excludeSemantics: true,
                    child: InkWell(
                      key: const ValueKey('identity-host-switcher'),
                      onTap: onHost,
                      customBorder: Squircle.border(AppShape.md),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: IdentityBar.keySize),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            children: [
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        StatusDot(tone: view.tone, size: 6),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: AnimatedSwitcher(
                                            duration: AppMotion.of(context, AppMotion.quick),
                                            layoutBuilder: (current, previous) => Stack(
                                              alignment: Alignment.centerLeft,
                                              children: [...previous, ?current],
                                            ),
                                            child: Text(
                                              statusLabel,
                                              key: ValueKey(statusLabel),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: AppType.tabular(
                                                theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(AppIcons.dropdown, size: 18, color: colors.textTertiary),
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
          const SizedBox(width: 8),
          _RoundButton(icon: AppIcons.allFeatures, tooltip: l10n.hubSettingsAllFeatures, onTap: onFeatures),
          const SizedBox(width: 8),
          _RoundButton(
            icon: AppIcons.settings,
            tooltip: l10n.commonSettings,
            onTap: onSettings,
            onLongPress: onSettingsHold,
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap, this.onLongPress});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hold = onLongPress;
    Widget button = SizedBox.square(
      dimension: IdentityBar.keySize,
      child: GlassSurface(
        tier: GlassTier.pill,
        circle: true,
        onTap: onTap,
        child: Center(child: Icon(icon, size: 22, color: Theme.of(context).colorScheme.onSurface)),
      ),
    );
    if (hold != null) {
      button = GestureDetector(
        onLongPress: () {
          Feel.press();
          hold();
        },
        child: button,
      );
    }
    return Tooltip(
      message: tooltip,
      triggerMode: hold == null ? null : TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        label: tooltip,
        onTap: onTap,
        onLongPress: hold,
        excludeSemantics: true,
        child: button,
      ),
    );
  }
}
