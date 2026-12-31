import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_install_state.dart';
import '../../state/agent_settings_state.dart';
import '../../state/model_channels_state.dart';
import '../../state/connection_state.dart';
import '../bots/bots_page.dart' show BotTag;
import '../chat/agent/agent_mark.dart';
import '../chat/agent/agent_mode_sheet.dart' show agentModeSubtitle;
import '../chat/agent/agent_model_sheet.dart' show agentShortModel;
import '../chat/model_sheet.dart' show effortLabel;
import '../common/app_dialog.dart';
import '../common/list_page_row.dart';
import '../common/page_hero.dart';
import '../common/risk_notice.dart';
import '../common/status_chip.dart';
import '../common/think_glyph.dart';
import '../features/feature_widgets.dart';
import '../features/schedule_editor/schedule_pickers.dart';
import '../providers/provider_widgets.dart' show ProviderDot;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agent_api_keys_page.dart';
import 'agent_update_card.dart';
import 'agent_logout.dart';
import 'agent_launch_args_sheet.dart';
import 'native_plugins.dart';
import 'agent_inventory_pages.dart';
import 'agent_scan_widgets.dart';
import 'host_name.dart';
import 'agent_sign_in_page.dart';
import 'channels/channel_bits.dart' show agentRouteLabel;
import 'model_channels_page.dart';

(StatusTone, String) agentBackendStatus(L10n l10n, AgentBackendInfo backend, {AgentMaintenance? job}) {
  if (job != null && !job.removing && backend.enabled != null) return (StatusTone.busy, l10n.agentExternalUpdating);
  if (backend.enabled == false) return (StatusTone.idle, l10n.agentExternalDisabled);
  if (job?.removing == true) return (StatusTone.busy, l10n.agentUninstalling);
  if (job != null) return (StatusTone.busy, l10n.agentBackendInstalling);
  if (backend.isChecking) return (StatusTone.busy, l10n.agentBackendChecking);
  if (backend.isDegraded) return (StatusTone.warn, l10n.agentBackendRetrying);
  if (backend.stale) return (StatusTone.warn, l10n.agentBackendStale);
  if (backend.isBroken) return (StatusTone.error, l10n.agentBackendBroken);
  if (backend.isNeedsComponent) return (StatusTone.warn, l10n.agentBackendNeedsComponent);
  if (!backend.installed) return (StatusTone.idle, l10n.agentBackendNotInstalled);
  if (backend.signInMissing) return (StatusTone.warn, l10n.agentBackendNeedsLogin);
  return (StatusTone.ok, l10n.agentBackendReady);
}

bool agentBackendCanInstall(AgentBackendInfo backend) => backend.features.installable || backend.installVersion != null;

Future<void> installAgentWithNotice(BuildContext context, WidgetRef ref, AgentBackendInfo backend) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l10n = context.l10n;
  if (backend.features.installNotice == 'thirdParty') {
    final connection = ref.read(chatConnectionProvider);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(backend.label),
        content: Text(l10n.agentZcodeInstall),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(backend.installVersion == 'latest' ? l10n.harnessInstallLatest : l10n.commonInstall),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted || !identical(connection, ref.read(chatConnectionProvider))) {
      return;
    }
  }
  final failure = await ref.read(agentInstallsProvider.notifier).install(backend);
  if (!context.mounted) return;
  if (failure == null) Feel.finished();
  messenger?.showSnackBar(
    SnackBar(
      content: Text(
        failure == null ? l10n.agentBackendInstalled(backend.label) : l10n.agentBackendInstallFailed(failure),
      ),
    ),
  );
}

class AgentSettingsPage extends ConsumerStatefulWidget {
  const AgentSettingsPage({super.key, required this.backendId});

  static Route<void> route(String backendId) =>
      MaterialPageRoute<void>(builder: (_) => AgentSettingsPage(backendId: backendId));

  final String backendId;

  @override
  ConsumerState<AgentSettingsPage> createState() => _AgentSettingsPageState();
}

class _AgentSettingsPageState extends ConsumerState<AgentSettingsPage> {
  String get _id => widget.backendId;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) unawaited(ref.read(agentBackendsScanProvider.notifier).maybeRefresh());
    });
  }

  Future<void> _uninstall(AgentBackendInfo backend, String target, HostConnection connection) async {
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.pluginsUninstallNamed(backend.label)),
        content: Text(l10n.agentUninstallBody(ref.read(currentHostNameProvider) ?? connection.label, target)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            key: const ValueKey('agent-uninstall-confirm'),
            style: FilledButton.styleFrom(backgroundColor: DshColors.of(dialog).danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.pluginsUninstall),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !identical(connection, ref.read(chatConnectionProvider))) return;
    final failure = await ref.read(agentInstallsProvider.notifier).uninstall(backend, target);
    if (!mounted || !identical(connection, ref.read(chatConnectionProvider))) return;
    if (failure == null) Feel.finished();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failure == null ? l10n.pluginsUninstalledNamed(backend.label) : '${l10n.pluginsUninstallFailed} · $failure',
        ),
      ),
    );
  }

  Future<void> _use(BuildContext context, AgentBackendInfo backend) async {
    final navigator = Navigator.of(context);
    if (backend.signInMissing) {
      unawaited(navigator.push(AgentSignInPage.route(_id, choose: true)));
      return;
    }
    Feel.tick();
    await ref.read(agentBackendChoiceProvider.notifier).select(_id);
    if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    final connection = ref.watch(chatConnectionProvider);
    final snapshot = ref.watch(agentBackendsProvider);
    final backend = snapshot.value?.backends.where((b) => b.id == _id).firstOrNull;
    if (backend == null) {
      return AppPage.list(
        title: l10n.agentSettingsTitle,
        actions: [if (connection != null) const AgentRescanAction(buttonKey: ValueKey('agent-settings-rescan'))],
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
            FeatureMessage(
              icon: AppIcons.unsupported,
              title: snapshot.value == null ? l10n.agentSettingsUnavailable : l10n.agentSettingsGone,
            ),
        ],
      );
    }

    final providers = backend.settingsPage == 'providers';
    final keys = (backend.features.supportsApiKey && !backend.features.multiple)
        ? ref.watch(agentApiKeysProvider(_id)).value
        : null;
    final signIn = agentSignInSummary(l10n, backend, keys: keys);
    final job = ref.watch(agentInstallsProvider)[_id];
    final progress = job?.line;
    final removing = job?.removing == true;
    final installing = progress != null;
    final (tone, state) = agentBackendStatus(l10n, backend, job: job);
    final keyHint = agentApiKeyHint(l10n, backend.features.apiKeyForm);
    final channels = ref.watch(modelChannelsProvider).value;
    final usedChannels = [
      if (channels != null)
        for (final channel in channels.channels)
          if (channel.uses.contains(_id)) channel.name,
    ];
    final current = ref.watch(activeAgentBackendProvider) == _id;
    final canInstall = agentBackendCanInstall(backend);
    final allowOverride = backend.enabled != false && backend.features.executableOverride;
    final source = agentSourceLabel(l10n, backend.source);
    final isStale = backend.stale;
    final showBrokenCard = backend.isBroken && !isStale;
    const gap = SizedBox(height: 24);

    final accountRows = <Widget>[
      if (backend.features.hostLogin || backend.features.bundled || backend.loginInSession)
        ListPageRow(
          icon: AppIcons.account,
          title: l10n.agentSettingsSignIn,
          subtitle: signIn.text,
          trailing: ProviderDot(signIn.tone),
          chevron: true,
          onTap: () => openAgentSignIn(context, ref, _id),
        )
      else if (backend.features.loginHint case final hint?)
        ListPageRow(
          icon: AppIcons.terminal,
          title: l10n.agentSettingsSignIn,
          subtitle: l10n.agentSignInRunOnHost(hint),
          chevron: false,
        ),
      if (backend.features.logout != null && connection != null) AgentLogoutRow(backend: backend),
      if (channels?.targets.where((target) => target.backend == _id).firstOrNull case final target?)
        ListPageRow(
          key: const ValueKey('agent-settings-channels'),
          icon: AppIcons.apiKey,
          title: l10n.agentSettingsChannels,
          entries: target.many ? usedChannels : const [],
          subtitle: !target.many
              ? agentRouteLabel(l10n, backend)
              : usedChannels.isEmpty
              ? keyHint
              : null,
          onTap: () => push(ModelChannelsPage.route(_id)),
        ),
      if (backend.features.supportsApiKey && !backend.features.multiple)
        ListPageRow(
          icon: AppIcons.apiKey,
          title: l10n.agentSettingsApi,
          subtitle: keys == null || keys.keys.isEmpty ? keyHint : l10n.agentSettingsKeysSaved(keys.keys.length),
          onTap: () => push(AgentApiKeysPage.route(_id)),
        )
      else if (backend.features.multiple)
        ListPageRow(
          icon: AppIcons.link,
          title: l10n.agentProvidersCustom,
          subtitle: l10n.agentProvidersCustomHint,
          subtitleMaxLines: 2,
          onTap: () => push(AgentApiKeysPage.route(_id)),
        ),
    ];

    return AppPage(
      title: backend.label,
      actions: const [AgentRescanAction(buttonKey: ValueKey('agent-settings-rescan'))],
      hero: PageHero(
        leading: AgentMark(id: _id, label: backend.label, size: 56),
        title: backend.label,
        subtitle: Row(
          children: [
            if (backend.isChecking) const AgentRowSpinner() else ProviderDot(tone),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                [
                  state,
                  ?backend.version,
                  if (source != null && source != 'PATH') source,
                  if (backend.offPath) l10n.agentScanOffPathTag,
                  if (backend.acp) l10n.agentBackendAcp,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        trailing: installing || !backend.available || backend.isChecking || showBrokenCard
            ? null
            : current
            ? BotTag(l10n.agentsInUse)
            : FilledButton.tonal(
                style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => unawaited(_use(context, backend)),
                child: Text(l10n.agentsUse),
              ),
      ),
      slivers: [
        SliverList.list(
          children: [
            if (showBrokenCard) ...[
              ListPageCard(
                children: [
                  ListPageRow(
                    key: const ValueKey('agent-broken-diagnostic'),
                    icon: AppIcons.error,
                    iconColor: colors.danger,
                    title: l10n.agentBackendBroken,
                    subtitle: backend.diagnostic ?? backend.hint ?? l10n.agentScanBrokenFallback,
                    subtitleColor: colors.danger,
                    subtitleMaxLines: 4,
                    trailing: TextButton(
                      onPressed: () => unawaited(ref.read(agentBackendsScanProvider.notifier).rescan()),
                      child: Text(l10n.commonRetry),
                    ),
                    chevron: false,
                  ),
                ],
              ),
              gap,
            ],
            if (!backend.installed && !removing) ...[
              if (isStale && canInstall)
                ListPageCard(
                  children: [
                    ListPageRow(
                      key: const ValueKey('agent-update-stale'),
                      icon: AppIcons.refresh,
                      title: installing ? l10n.agentSettingsUpdating : l10n.agentSettingsUpdate,
                      subtitle: installing && progress.isNotEmpty
                          ? progress
                          : (backend.diagnostic ?? l10n.agentSettingsUpdateHint),
                      subtitleMaxLines: 3,
                      trailing: installing ? const AgentRowSpinner() : null,
                      chevron: false,
                      onTap: installing ? null : () => unawaited(installAgentWithNotice(context, ref, backend)),
                    ),
                  ],
                )
              else if (isStale) ...[
                FeatureNote(backend.diagnostic ?? l10n.agentSettingsUpdateHint),
                if (backend.hint case final hint? when hint.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: AgentCommandBox(command: hint),
                  ),
              ] else if (backend.isNeedsComponent && canInstall)
                ListPageCard(
                  children: [
                    ListPageRow(
                      key: const ValueKey('agent-install-component'),
                      icon: AppIcons.download,
                      title: installing
                          ? state
                          : backend.installVersion == 'latest'
                          ? l10n.harnessInstallLatest
                          : l10n.agentScanInstallComponent,
                      subtitle: installing && progress.isNotEmpty
                          ? progress
                          : l10n.agentScanNeedsComponentHint(backend.label),
                      subtitleMaxLines: 2,
                      trailing: installing ? const AgentRowSpinner() : null,
                      chevron: false,
                      onTap: installing ? null : () => unawaited(installAgentWithNotice(context, ref, backend)),
                    ),
                  ],
                )
              else if (canInstall && !showBrokenCard && !backend.isChecking)
                ListPageCard(
                  children: [
                    ListPageRow(
                      icon: AppIcons.download,
                      title: installing
                          ? state
                          : backend.installVersion == 'latest'
                          ? l10n.harnessInstallLatest
                          : l10n.agentSettingsInstall,
                      subtitle: installing && progress.isNotEmpty ? progress : l10n.agentsInstallHint(backend.label),
                      trailing: installing ? const AgentRowSpinner() : null,
                      chevron: false,
                      onTap: installing ? null : () => unawaited(installAgentWithNotice(context, ref, backend)),
                    ),
                  ],
                )
              else if (!showBrokenCard && !backend.isChecking) ...[
                FeatureNote(l10n.agentBackendHowToInstall(backend.label)),
                if (backend.hint case final hint? when hint.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: AgentCommandBox(command: hint),
                  ),
              ],
              if (backend.enabled != false && !showBrokenCard && !backend.isChecking && !isStale)
                FeatureNote(l10n.agentsAfterInstall),
              gap,
              if (!providers) AgentCliDetailsSection(backend: backend, allowOverride: allowOverride),
            ] else if (backend.available && accountRows.isNotEmpty)
              ListPageCard(title: l10n.agentSettingsSignInGroup, children: accountRows),
            if (backend.features.nativePlugins.isNotEmpty &&
                connection != null &&
                connection.client.canReachAgentBackends) ...[
              gap,
              ListPageCard(
                children: [
                  ListPageRow(
                    icon: AppIcons.terminal,
                    title: l10n.agentNativePlugins,
                    onTap: () => showNativePlugins(context, connection.client, backend),
                  ),
                ],
              ),
            ],
            if (backend.enabled != false &&
                !backend.features.bundled &&
                connection != null &&
                connection.client.canReachAgentBackends) ...[
              gap,
              ListPageCard(
                children: [
                  ListPageRow(
                    icon: AppIcons.terminal,
                    title: l10n.agentLaunchArgs,
                    onTap: () => showAgentLaunchArgs(context, connection.client, backend),
                  ),
                ],
              ),
            ],
            if (backend.available) ...[
              gap,
              if (!providers) AgentCliDetailsSection(backend: backend, allowOverride: allowOverride),
              gap,
              _NewChatDefaults(backendId: _id, label: backend.label),
              AgentInventoryCard(backendId: _id),
            ],
            if ((backend.available && !backend.features.bundled) || backend.versioned)
              AgentUpdateCard(backend: backend),
            if (backend.enabled case final enabled? when connection != null) ...[
              gap,
              ListPageCard(
                children: [
                  ListPageRow(
                    key: const ValueKey('agent-external-toggle'),
                    icon: AppIcons.power,
                    title: installing
                        ? state
                        : enabled
                        ? l10n.agentExternalDisable
                        : l10n.agentExternalEnable,
                    subtitle: l10n.agentExternalHint,
                    subtitleMaxLines: 4,
                    chevron: false,
                    trailing: installing ? const AgentRowSpinner() : null,
                    onTap: installing
                        ? null
                        : () async {
                            final failure = await ref.read(agentInstallsProvider.notifier).toggleBackend(backend);
                            if (!context.mounted || !identical(connection, ref.read(chatConnectionProvider))) {
                              return;
                            }
                            if (failure != null) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure)));
                            } else {
                              Feel.finished();
                            }
                          },
                  ),
                ],
              ),
            ],
            if (backend.uninstallTarget case final target? when connection != null && !backend.isChecking) ...[
              gap,
              ListPageCard(
                children: [
                  ListPageRow(
                    key: const ValueKey('agent-uninstall'),
                    icon: AppIcons.delete,
                    iconColor: colors.danger,
                    title: removing ? l10n.agentUninstalling : l10n.pluginsUninstall,
                    subtitle: target,
                    subtitleMaxLines: 2,
                    trailing: removing ? const AgentRowSpinner() : null,
                    chevron: false,
                    onTap: installing ? null : () => unawaited(_uninstall(backend, target, connection)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _NewChatDefaults extends ConsumerWidget {
  const _NewChatDefaults({required this.backendId, required this.label});

  final String backendId;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final defaults = ref.watch(agentChatDefaultsProvider(backendId));
    final controller = ref.read(agentChatDefaultsProvider(backendId).notifier);
    if (defaults.learned && defaults.models.isEmpty && defaults.modes.isEmpty && defaults.efforts.isEmpty) {
      return const SizedBox.shrink();
    }

    Future<void> pick({
      required String title,
      required List<AgentOption> options,
      bool modePicker = false,
      required String? current,
      required String Function(AgentOption option) labelOf,
      String? Function(AgentOption option)? subtitleOf,
      required FutureOr<void> Function(String? picked) onPicked,
    }) async {
      final picked = await showChoiceSheet<String>(
        context,
        title: title,
        selected: current ?? '',
        choices: [
          if (!modePicker || ref.read(agentFeaturesProvider(backendId)).defaultMode == null)
            Choice('', l10n.commonDefault, subtitle: l10n.agentSettingsDefaultChoice(label)),
          for (final option in options)
            Choice(
              option.id,
              labelOf(option),
              divider: modePicker && option.id == 'full-access',
              subtitle: subtitleOf != null
                  ? subtitleOf(option)
                  : switch (option.description) {
                      final description? when description.isNotEmpty => description,
                      _ => null,
                    },
            ),
        ],
      );
      if (picked == null || picked == (current ?? '') || !context.mounted) return;
      Feel.tick();
      await onPicked(picked.isEmpty ? null : picked);
    }

    String valueOf(String? id, List<AgentOption> options, String Function(String id, String? label) name) =>
        id == null ? l10n.commonDefault : name(id, options.where((o) => o.id == id).firstOrNull?.label);

    final iconColor = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListPageCard(
            title: l10n.agentSettingsDefaults,
            children: [
              if (!defaults.learned)
                ListPageRow(
                  icon: AppIcons.model,
                  iconColor: DshColors.of(context).textTertiary,
                  title: defaults.modes.isEmpty
                      ? l10n.agentSettingsDefaultsUnknown
                      : l10n.agentSettingsDefaultsUnknownModels,
                  subtitle: l10n.agentSettingsDefaultsLater,
                ),
              if (defaults.models.isNotEmpty)
                ListPageRow(
                  icon: AppIcons.model,
                  title: l10n.agentControlModel,
                  value: valueOf(defaults.model, defaults.models, (id, name) => name ?? agentShortModel(id) ?? id),
                  onTap: () => pick(
                    title: l10n.agentControlModel,
                    options: defaults.models,
                    current: defaults.model,
                    labelOf: (o) => o.label,
                    onPicked: (model) => unawaited(controller.pick(model: model)),
                  ),
                ),
              if (defaults.efforts.isNotEmpty)
                ListPageRow(
                  leading: ThinkGlyph(size: 20, color: iconColor),
                  title: l10n.engineFieldReasoningEffort,
                  value: valueOf(defaults.effort, defaults.efforts, effortLabel),
                  onTap: () => pick(
                    title: l10n.engineFieldReasoningEffort,
                    options: defaults.efforts,
                    current: defaults.effort,
                    labelOf: (o) => effortLabel(o.id, o.label),
                    onPicked: (effort) => unawaited(controller.pick(effort: effort)),
                  ),
                ),
              if (defaults.modes.isNotEmpty)
                ListPageRow(
                  icon: AppIcons.permissions,
                  title: l10n.agentControlMode,
                  value: valueOf(defaults.mode, defaults.modes, (id, name) => name ?? id),
                  onTap: () => unawaited(
                    pick(
                      title: l10n.agentControlMode,
                      options: defaults.modes,
                      modePicker: true,
                      current: defaults.mode,
                      labelOf: (o) => o.label,
                      subtitleOf: (o) =>
                          agentModeSubtitle(l10n, ref.read(agentFeaturesProvider(backendId)).modeCommand, o),
                      onPicked: (mode) async {
                        if (agentModeIsBypass(mode) && !await confirmRisk(context, RiskNotices.fullAccess)) return;
                        await controller.pick(mode: mode);
                      },
                    ),
                  ),
                ),
            ],
          ),
          FeatureNote(l10n.agentSettingsDefaultsHint(label)),
        ],
      ),
    );
  }
}
