import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_install_state.dart';
import '../../state/host_projection.dart';
import '../../state/agent_backend_state.dart';
import '../common/app_dialog.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import 'agent_sign_in_page.dart' show AgentRowSpinner;

Future<void> confirmAgentMaintenance(
  BuildContext context,
  WidgetRef ref,
  AgentBackendInfo backend, {
  AgentUpdateInfo? update,
  String? version,
  String? current,
  bool verified = false,
}) async {
  final connection = ref.read(chatConnectionProvider);
  if (connection == null) return;
  final l10n = context.l10n;
  final title = verified
      ? l10n.harnessInstallVerified
      : version != null
      ? l10n.harnessVersion
      : update == null
      ? l10n.harnessReload
      : l10n.agentSettingsUpdate;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('$title · ${backend.label}'),
      content: Text(
        [
          if (version != null) current == null ? version : '$current → $version',
          if (update != null) '${update.current} → ${update.latest}',
          if ((version != null || update != null) && backend.features.installNotice == 'thirdParty')
            l10n.agentZcodeInstall,
          if (backend.enabled == false) l10n.agentExternalDisabled else l10n.harnessConfirm,
        ].join('\n\n'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonConfirm)),
      ],
    ),
  );
  if (confirmed != true || !context.mounted || !identical(connection, ref.read(chatConnectionProvider))) return;
  final jobs = ref.read(agentInstallsProvider.notifier);
  final failure = await (version != null
      ? jobs.update(backend, version, exact: !verified, verified: verified)
      : update == null
      ? jobs.reload(backend)
      : jobs.update(backend, update.latest!));
  if (!context.mounted || !identical(connection, ref.read(chatConnectionProvider))) return;
  if (failure == null) Feel.finished();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        failure == null
            ? l10n.harnessDone
            : failure.isEmpty
            ? l10n.harnessFailed
            : failure,
      ),
    ),
  );
}

class AgentUpdateCard extends ConsumerStatefulWidget {
  const AgentUpdateCard({super.key, required this.backend});
  final AgentBackendInfo backend;

  @override
  ConsumerState<AgentUpdateCard> createState() => _AgentUpdateCardState();
}

class _AgentUpdateCardState extends ConsumerState<AgentUpdateCard> {
  bool checking = false;

  Future<void> _check({bool versions = false}) async {
    final connection = ref.read(chatConnectionProvider);
    if (connection == null) return;
    setState(() => checking = true);
    final channel = connection.client.openAgentChannel();
    try {
      if (versions) {
        final backend = widget.backend;
        final releases = await channel.backendVersions(backend.id);
        if (!mounted || !identical(connection, ref.read(chatConnectionProvider))) return;
        var matches = releases.versions;
        final picked = await showAppDialog<String>(
          context: context,
          builder: (dialog) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: Text(context.l10n.harnessVersion),
              content: SizedBox(
                width: 420,
                height: 420,
                child: Column(
                  children: [
                    TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(AppIcons.search),
                        hintText: context.l10n.commonVersion,
                      ),
                      onChanged: (text) => update(() {
                        matches = releases.versions.where((v) => v.contains(text.trim())).toList();
                      }),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (_, i) {
                          final version = matches[i];
                          return ListTile(
                            title: Text(version),
                            selected: version == releases.current,
                            trailing: version == releases.current ? const Icon(AppIcons.selected) : null,
                            onTap: () => Navigator.pop(dialog, version),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(context.l10n.commonCancel))],
            ),
          ),
        );
        if (mounted &&
            picked != null &&
            picked != releases.current &&
            identical(connection, ref.read(chatConnectionProvider))) {
          await confirmAgentMaintenance(context, ref, backend, version: picked, current: releases.current);
        }
        return;
      }
      await channel.backendUpdates(backend: widget.backend.id, refresh: true);
      if (mounted && identical(connection, ref.read(chatConnectionProvider))) {
        ref.invalidate(agentUpdatesProvider);
      }
    } on DshException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      unawaited(channel.dispose());
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final backend = widget.backend;
    final releases = ref.watch(agentUpdatesProvider);
    final info = releases.value?[backend.id];
    final job = ref.watch(agentInstallsProvider)[backend.id];
    final jobs = ref.watch(hostProjectionProvider).value?.data['jobs'] as List?;
    final remote = jobs?.whereType<Map>().where((j) => j['backend'] == backend.id).firstOrNull;
    final running = job != null || remote != null || info?.maintenance != null;
    final busy = running || checking || releases.isLoading;
    final origin = info?.source;
    final failed = releases.hasError || info?.error != null;
    final manual = info != null && (info.latest == null || info.current == null || (info.available && !info.canUpdate));
    return ListPageCard(
      children: [
        ListPageRow(
          icon: AppIcons.info,
          title: l10n.commonVersion,
          value: info != null && info.available && !info.canUpdate && info.latest != null && info.current != null
              ? '${info.current} → ${info.latest}'
              : info?.current ?? backend.version ?? '—',
          subtitle: origin == null
              ? null
              : origin == 'managed'
              ? l10n.harnessManaged
              : l10n.harnessExternal,
        ),
        if (backend.verifiedVersion case final verified?)
          ListPageRow(
            key: const ValueKey('agent-install-verified'),
            icon: AppIcons.download,
            title: l10n.harnessInstallVerified,
            value: verified,
            onTap: busy
                ? null
                : () => unawaited(
                    confirmAgentMaintenance(
                      context,
                      ref,
                      backend,
                      version: verified,
                      current: info?.current ?? backend.version,
                      verified: true,
                    ),
                  ),
          ),
        if (backend.versioned)
          ListPageRow(
            key: const ValueKey('agent-install-version'),
            icon: AppIcons.terminal,
            title: l10n.harnessVersion,
            trailing: checking ? const AgentRowSpinner() : null,
            onTap: busy ? null : () => unawaited(_check(versions: true)),
          ),
        if (backend.available)
          ListPageRow(
            key: const ValueKey('agent-check-updates'),
            icon: AppIcons.refresh,
            title: running ? l10n.harnessRunning : l10n.harnessCheck,
            subtitle: running
                ? job?.line ??
                      (remote == null
                          ? null
                          : [
                              remote['kind'],
                              remote['stage'],
                              if (remote['percent'] != null) '${remote['percent']}%',
                            ].whereType<String>().join(' · '))
                : failed
                ? l10n.harnessFailed
                : manual
                ? l10n.harnessManual
                : info?.available == false
                ? l10n.harnessCurrent
                : null,
            subtitleMaxLines: 3,
            trailing: busy ? const AgentRowSpinner() : null,
            chevron: false,
            onTap: busy ? null : () => unawaited(_check()),
          ),
        if (info != null && info.available && info.canUpdate)
          ListPageRow(
            key: const ValueKey('agent-update-runtime'),
            icon: AppIcons.download,
            title: l10n.agentSettingsUpdate,
            value: info.latest,
            onTap: busy ? null : () => unawaited(confirmAgentMaintenance(context, ref, backend, update: info)),
          ),
        if (backend.available)
          ListPageRow(
            key: const ValueKey('agent-reload-runtime'),
            icon: AppIcons.refresh,
            title: l10n.harnessReload,
            subtitle: l10n.harnessReloadHint,
            subtitleMaxLines: 2,
            onTap: busy ? null : () => unawaited(confirmAgentMaintenance(context, ref, backend)),
          ),
      ],
    );
  }
}
