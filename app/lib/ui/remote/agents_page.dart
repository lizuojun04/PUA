// Agent: every agent the active Host can run, on one page, laid out like
// 模型渠道. A row opens that agent's own page (sign-in, API keys, new-chat
// defaults, permissions, extensions); one the Host can install itself carries
// 「安装」.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_bits.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_host_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_live_state.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/mobile_runtime.dart';
import '../../state/primary_agent.dart';
import '../../state/model_channels_state.dart';
import '../bots/bots_page.dart' show BotTag;
import '../chat/agent/agent_mark.dart';
import '../common/list_page_row.dart';
import '../common/status_chip.dart';
import '../features/feature_widgets.dart';
import '../hive/hive_entry.dart';
import '../plugins/connectors_page.dart';
import '../providers/provider_widgets.dart' show FormSmallButton, ProviderDot;
import '../providers/providers_page.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_custom_page.dart';
import 'agent_host_card.dart';
import 'agent_live_card.dart';
import 'agent_scan_widgets.dart';
import 'agent_settings_page.dart';
import 'model_channels_page.dart';
import 'primary_agent_row.dart';
import 'agent_sign_in_page.dart' show AgentRowSpinner, agentSignInSummary;

class AgentsPage extends ConsumerStatefulWidget {
  const AgentsPage({super.key, this.onSelected});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const AgentsPage());

  /// Called after switching to an agent (or DSH) in one click; desktop jumps straight to chat.
  final VoidCallback? onSelected;

  @override
  ConsumerState<AgentsPage> createState() => _AgentsPageState();
}

class _AgentsPageState extends ConsumerState<AgentsPage> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) unawaited(ref.read(agentBackendsScanProvider.notifier).maybeRefresh());
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final connection = ref.watch(activeConnectionProvider).value;
    final snapshot = ref.watch(agentBackendsProvider);
    final backends = snapshot.value?.backends;
    final host = ref.watch(activeHostProvider);
    final hostView = ref.watch(agentHostProvider(host));
    // A computer where agents are off, being set up, or could not be: the switch says it.
    if (connection != null &&
        hostView.supported &&
        (!hostView.on && backends == null || hostView.service == null && hostView.on)) {
      return AppPage.list(
        title: l10n.agentsTitle,
        subtitle: Text(connection.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        children: [AgentHostCard(host: host)],
      );
    }
    if (connection == null || backends == null) {
      return AppPage.list(
        title: l10n.agentsTitle,
        actions: [if (connection != null) const AgentRescanAction(buttonKey: ValueKey('agents-rescan'))],
        children: [
          if (connection == null)
            const FeatureOffline()
          else if (snapshot.isLoading)
            const FeatureLoading()
          else if (snapshot.hasError)
            FeatureMessage.error(
              title: l10n.agentBackendDetectFailed,
              error: snapshot.error!,
              onRetry: () => unawaited(ref.read(agentBackendsScanProvider.notifier).rescan()),
            )
          else
            FeatureMessage(icon: AppIcons.unsupported, title: l10n.agentSettingsUnavailable),
        ],
      );
    }

    final mobile = connection.isLocal ? ref.watch(mobileRuntimeProvider) : null;
    final choice = ref.watch(agentBackendChoiceProvider);
    final installs = ref.watch(agentInstallsProvider);
    final hasNativeDsh = mobile != null || hostHasNativeDsh(connectionHasDsh: connection.hasDsh);
    final acpDshInstalled = backends.any((b) => b.id == acpDshBackendId && b.installed);
    final showNativeDsh = mobile == null && (hasNativeDsh || !acpDshInstalled) && !backends.any((b) => b.id == 'dsh');
    final visibleBackends = [
      for (final b in backends)
        if (!showNativeDsh || b.id != acpDshBackendId) b,
    ];
    final ordered = [
      if (showNativeDsh) AgentBackendInfo(id: 'dsh', label: l10n.agentBackendDsh, acp: false, installed: true),
      ...visibleBackends,
    ];
    final preferred = ref.watch(primaryAgentProvider).value ?? choice;
    final first = ordered.indexWhere((b) => b.id == preferred);
    if (first > 0) ordered.insert(0, ordered.removeAt(first));
    final ready = ordered.where((b) => agentBackendStatus(l10n, b).$1 == StatusTone.ok).length;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    Future<void> useEngine(String? backendId) async {
      final navigator = Navigator.of(context);
      Feel.tick();
      await ref.read(agentBackendChoiceProvider.notifier).select(backendId);
      if (widget.onSelected != null) {
        widget.onSelected!();
      } else if (navigator.mounted && navigator.canPop()) {
        navigator.popUntil((route) => route.isFirst);
      }
    }

    Widget row(AgentBackendInfo backend) {
      final builtin = backend.id == 'dsh';
      final id = builtin && showNativeDsh ? null : backend.id;
      final job = installs[backend.id];
      final progress = job?.line;
      final installing = progress != null;
      final (tone, state) = agentBackendStatus(l10n, backend, job: job);
      final signIn = agentSignInSummary(l10n, backend);
      final source = agentSourceLabel(l10n, backend.source);
      final path = backend.executablePath;
      final canQuickUse =
          !installing &&
          backend.installed &&
          choice != id &&
          !backend.stale &&
          !backend.isBroken &&
          !backend.isNeedsComponent;
      final String about;
      final showBroken = backend.isBroken && !backend.stale;
      if (builtin) {
        about = l10n.agentBackendDshSubtitle;
      } else if (installing) {
        about = progress.isEmpty ? state : progress;
      } else if (backend.isChecking) {
        about = [state, if (path != null) truncateCliPath(path, maxChars: 34)].join(' · ');
      } else if (backend.stale) {
        final primary = [
          ?backend.version,
          state,
          if (source != null && source != 'PATH') source,
          if (backend.offPath) l10n.agentScanOffPathTag,
        ].join(' · ');
        about = path == null ? primary : '$primary\n${truncateCliPath(path)}';
      } else if (showBroken) {
        final primary = [?backend.version, state, ?(backend.diagnostic ?? backend.hint)].join(' · ');
        about = path == null ? primary : '$primary\n${truncateCliPath(path)}';
      } else if (backend.isNeedsComponent) {
        final primary = [
          ?backend.version,
          state,
          if (source != null && source != 'PATH') source,
          if (backend.offPath) l10n.agentScanOffPathTag,
        ].join(' · ');
        about = path == null ? primary : '$primary\n${truncateCliPath(path)}';
      } else if (!backend.installed) {
        about = state;
      } else {
        final primary = [
          ?backend.version,
          // What it runs on once that is known; else what is in its way.
          if (signIn.tone != StatusTone.idle) signIn.text else if (tone != StatusTone.ok) state,
          if (source != null && source != 'PATH') source,
          if (backend.offPath) l10n.agentScanOffPathTag,
        ].join(' · ');
        about = path == null ? primary : '$primary\n${truncateCliPath(path)}';
      }
      Widget actionPill({Key? key, required String label, required bool primary, required VoidCallback onPressed}) =>
          isDesktop
          ? _DesktopAgentPillButton(key: key, label: label, primary: primary, onPressed: onPressed)
          : FormSmallButton(key: key, label: label, onPressed: onPressed);
      Widget inUseBadge() => isDesktop ? _DesktopInUseBadge(l10n.agentsInUse) : BotTag(l10n.agentsInUse);
      Widget? badge;
      final isCurrent = choice == id;
      if (isCurrent && backend.hasWslMatches) {
        badge = Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [inUseBadge(), AgentWslTag(backend.wslMatches)],
        );
      } else if (isCurrent) {
        badge = inUseBadge();
      } else if (backend.hasWslMatches) {
        badge = AgentWslTag(backend.wslMatches);
      }

      final showUpdatePill = !installing && !backend.isChecking && backend.stale && agentBackendCanInstall(backend);
      final showInstallPill =
          !installing &&
          !backend.isChecking &&
          !showBroken &&
          !backend.stale &&
          !backend.installed &&
          backend.installVersion != null;

      final tile = ListPageRow(
        leading: builtin ? const AgentMark.dsh() : AgentMark(id: backend.id, label: backend.label),
        title: backend.label,
        subtitle: about,
        subtitleColor: showBroken ? colors.danger : null,
        subtitleMaxLines: about.contains('\n') || showBroken ? 2 : 1,
        badge: badge,
        trailing: installing || backend.isChecking
            ? const AgentRowSpinner()
            : showUpdatePill
            ? actionPill(
                key: ValueKey('agent-update-${backend.id}'),
                label: l10n.agentSettingsUpdate,
                primary: false,
                onPressed: () => unawaited(installAgentWithNotice(context, ref, backend)),
              )
            : showInstallPill
            ? actionPill(
                label: l10n.agentSettingsInstall,
                primary: false,
                onPressed: () => unawaited(installAgentWithNotice(context, ref, backend)),
              )
            : canQuickUse
            ? Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ProviderDot(tone),
                  SizedBox(width: isDesktop ? 8 : 6),
                  actionPill(
                    key: ValueKey('agent-use-${backend.id}'),
                    label: l10n.agentsUse,
                    primary: true,
                    onPressed: () => unawaited(useEngine(id)),
                  ),
                ],
              )
            : ProviderDot(tone),
        chevron:
            !installing &&
            !backend.isChecking &&
            !showUpdatePill &&
            (backend.installed || backend.installVersion == null || showBroken),
        onTap: () async {
          if (backend.settingsPage != 'providers' && !(builtin && showNativeDsh)) {
            push(AgentSettingsPage.route(backend.id));
            return;
          }
          if (mobile != null && !connection.hasDsh) {
            try {
              await mobile.request('focus', {'agent': backend.id});
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.commonFailedTryAgain)));
              }
              return;
            }
          }
          if (context.mounted) push(MaterialPageRoute<void>(builder: (_) => const ProvidersPage()));
        },
      );
      return path == null ? tile : Tooltip(message: path, child: tile);
    }

    final page = AppPage.list(
      title: l10n.agentsTitle,
      subtitle: Text(
        [connection.label, if (ready > 0) l10n.agentsReady(ready)].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: const [AgentRescanAction(buttonKey: ValueKey('agents-rescan'))],
      children: [
        // A computer's window has 蜂巢 beside this page already.
        if (!isDesktop) const HiveEntry(),
        AgentLiveCard(
          live: ref.watch(agentLiveProvider).value ?? snapshot.value?.live ?? const [],
          labelOf: (id) => backends.where((b) => b.id == id).firstOrNull?.label ?? id,
        ),
        // Always here: where any agent's route is changed, even while it loads.
        ListPageCard(
          children: [
            PrimaryAgentRow(
              options: showNativeDsh && !backends.any((backend) => backend.installed)
                  ? [AgentEngineOption(backendId: null, iconId: 'dsh', label: l10n.agentBackendDsh)]
                  : resolveAgentEngineOptions(
                      known: knownAgentsFromBackends(backends),
                      dshLabel: l10n.agentBackendDsh,
                      hasNativeDsh: hasNativeDsh,
                    ),
            ),
            if (hasNativeDsh)
              ListPageRow(
                leading: const AgentMark.icon(AppIcons.plugin),
                title: l10n.connectorsTitle,
                subtitle: l10n.connectorsEntrySubtitle,
                onTap: () => push(MaterialPageRoute<void>(builder: (_) => const ConnectorsPage())),
              ),
            ListPageRow(
              key: const ValueKey('agents-channels'),
              leading: const AgentMark.icon(AppIcons.apiKey),
              title: l10n.modelChannelsTitle,
              subtitle: switch (ref.watch(modelChannelsProvider)) {
                AsyncData(value: final all?) when all.channels.isNotEmpty =>
                  all.channels.map((channel) => channel.name).join('、'),
                AsyncData(value: null) => l10n.modelChannelsUnsupported,
                AsyncError() => l10n.modelChannelsLoadFailed,
                _ => l10n.modelChannelsSubtitle,
              },
              onTap: () => push(ModelChannelsPage.route()),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ListPageCard(
          children: [
            for (final backend in ordered) row(backend),
            ListPageRow(
              leading: const AgentMark.icon(AppIcons.configure),
              title: l10n.agentCustomTitle,
              subtitle: l10n.agentCustomEntryHint,
              onTap: () => push(AgentCustomAgentsPage.route()),
            ),
          ],
        ),
        if (snapshot.value?.wsl case final wsl? when wsl.available) AgentWslCard(wsl: wsl),
        FeatureNote(l10n.agentsNote),
        const AgentHostLimitsCard(),
        if (hostView.on) AgentHostCard(host: host),
      ],
    );
    if (!isDesktop) return page;
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        hoverColor: desktopHoverFill(context),
        highlightColor: desktopHoverFill(context, pressed: true),
      ),
      child: page,
    );
  }
}

/// Restrained primary-tinted badge marking the active agent on desktop.
class _DesktopInUseBadge extends StatelessWidget {
  const _DesktopInUseBadge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.primary.withValues(alpha: dark ? 0.18 : 0.10),
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusXs,
          side: BorderSide(color: scheme.primary.withValues(alpha: dark ? 0.32 : 0.18), width: 0.5),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          text,
          textScaler: TextScaler.noScaling,
          style: theme.textTheme.labelSmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w500, height: 1.2),
        ),
      ),
    );
  }
}

/// Compact desktop action pill (`用它聊天` / `安装`) with subtle hover fill,
/// hairline border, focus ring, and click cursor isolated in a [RepaintBoundary].
class _DesktopAgentPillButton extends StatefulWidget {
  const _DesktopAgentPillButton({super.key, required this.label, required this.primary, required this.onPressed});

  final String label;
  final bool primary;
  final VoidCallback onPressed;

  @override
  State<_DesktopAgentPillButton> createState() => _DesktopAgentPillButtonState();
}

class _DesktopAgentPillButtonState extends State<_DesktopAgentPillButton> {
  bool _hover = false;
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final Color fill;
    final Color border;
    final Color foreground;
    if (widget.primary) {
      fill = scheme.primary.withValues(
        alpha: _down
            ? (dark ? 0.30 : 0.20)
            : _hover
            ? (dark ? 0.24 : 0.15)
            : (dark ? 0.15 : 0.09),
      );
      border = _focus
          ? desktopFocusRing(context)
          : scheme.primary.withValues(alpha: _hover ? (dark ? 0.42 : 0.28) : (dark ? 0.28 : 0.18));
      foreground = scheme.primary;
    } else {
      final base = desktopWell(context);
      fill = _down
          ? Color.alphaBlend(desktopHoverFill(context, pressed: true), base)
          : _hover
          ? Color.alphaBlend(desktopHoverFill(context), base)
          : base;
      border = _focus ? desktopFocusRing(context) : DshSurfaces.of(context).card.hairline;
      foreground = scheme.onSurface;
    }
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onPressed,
      excludeSemantics: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowFocusHighlight: (value) => setState(() => _focus = value),
          actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _down = true),
            onTapCancel: () => setState(() => _down = false),
            onTap: () {
              setState(() => _down = false);
              widget.onPressed();
            },
            child: RepaintBoundary(
              child: AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.quick),
                curve: AppMotion.std,
                constraints: const BoxConstraints(minHeight: 28),
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                decoration: ShapeDecoration(
                  color: fill,
                  shape: StadiumBorder(
                    side: BorderSide(color: border, width: _focus ? 1.5 : 0.5),
                  ),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w500,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
