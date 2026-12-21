import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_install_state.dart';
import '../../state/connection_state.dart';
import '../common/app_dialog.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import 'agent_sign_in_page.dart' show AgentRowSpinner;

Future<void> confirmAgentMaintenance(
  BuildContext context,
  WidgetRef ref,
  AgentBackendInfo backend, {
  AgentUpdateInfo? update,
}) async {
  final connection = ref.read(activeConnectionProvider).value;
  if (connection == null) return;
  final l10n = context.l10n;
  final title = update == null ? l10n.harnessReload : l10n.agentSettingsUpdate;
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('$title · ${backend.label}'),
      content: Text([if (update != null) '${update.current} → ${update.latest}', l10n.harnessConfirm].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonConfirm)),
      ],
    ),
  );
  if (confirmed != true || !context.mounted || !identical(connection, ref.read(activeConnectionProvider).value)) return;
  final jobs = ref.read(agentInstallsProvider.notifier);
  final failure = await (update == null ? jobs.reload(backend) : jobs.update(backend, update.latest!));
  if (!context.mounted || !identical(connection, ref.read(activeConnectionProvider).value)) return;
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

  Future<void> _check() async {
    final connection = ref.read(activeConnectionProvider).value;
    if (connection == null) return;
    setState(() => checking = true);
    final channel = connection.client.openAgentChannel();
    try {
      await channel.backendUpdates(backend: widget.backend.id, refresh: true);
      if (mounted && identical(connection, ref.read(activeConnectionProvider).value)) {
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
    final running = job != null || info?.maintenance != null;
    final busy = running || checking || releases.isLoading;
    final origin = info?.source ?? (backend.externalEnabled != null ? 'external' : null);
    final failed = releases.hasError || info?.error != null;
    final manual = info?.latest == null || info?.current == null || (info?.available == true && !info!.canUpdate);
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
        if (info != null || failed || busy)
          ListPageRow(
            key: const ValueKey('agent-check-updates'),
            icon: AppIcons.refresh,
            title: running ? l10n.harnessRunning : l10n.harnessCheck,
            subtitle: running
                ? job?.line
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
        if (info != null)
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
