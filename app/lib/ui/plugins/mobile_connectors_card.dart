import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/mobile_connectors.dart';
import '../../state/agent_known_state.dart';
import '../../state/agent_mcp_access.dart';
import 'mcp/agent_mcp_access_card.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import 'connector_accounts.dart';
import 'official_connectors.dart';

Future<bool> _change(BuildContext context, WidgetRef ref, String id, String op, {String? operation}) async {
  try {
    await ref.read(mobileConnectorsProvider.notifier).change(id, op, operation: operation);
    return true;
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.of(context).showBriefNotice(context.l10n.connectorsFailed);
    return false;
  }
}

class MobileConnectorsCard extends ConsumerWidget {
  const MobileConnectorsCard({super.key, this.search});
  final String? search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final value = ref.watch(mobileConnectorsProvider);
    final ops = ref.read(mobileConnectorsProvider.notifier);
    final add = search != null;
    final access = add ? null : ref.watch(agentMcpAccessProvider).value?.servers;
    final labels = {for (final a in ref.watch(knownAgentsProvider)) a.id: a.label};
    final rows = OfficialConnector.values
        .where(
          (c) =>
              value.value?.containsKey(c.id) == !add &&
              '${c.id} ${c.title(l10n)}'.toLowerCase().contains(search?.toLowerCase() ?? ''),
        )
        .toList();
    if (rows.isEmpty && !value.hasError && !value.isLoading) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: ListPageCard(
        title: l10n.connectorsOfficial,
        children: [
          if (value.hasError)
            ListPageRow(
              icon: AppIcons.refresh,
              title: l10n.commonFailedTryAgain,
              onTap: () => ref.invalidate(mobileConnectorsProvider),
            )
          else if (value.isLoading)
            const Padding(padding: EdgeInsets.all(18), child: LinearProgressIndicator()),
          for (final c in rows)
            Builder(
              builder: (_) {
                final item = value.value?[c.id];
                final account = item?.account;
                final busy = ops.busy(c.id);
                final grant = access?.where((s) => s.source == 'official' && s.name == 'official_${c.id}').firstOrNull;

                Future<void> open() async {
                  if (add && !await _change(context, ref, c.id, 'install')) return;
                  if (!context.mounted) return;
                  final saved = await showAppSheet<bool>(
                    context,
                    isScrollControlled: true,
                    builder: (_) => _Details(c),
                  );
                  if (!context.mounted || saved == null) return;
                  ref.invalidate(agentMcpAccessProvider);
                  ScaffoldMessenger.of(context).showBriefNotice(saved ? l10n.commonSaved : l10n.commonSaveFailedRetry);
                }

                return ListPageRow(
                  key: ValueKey('connector-${c.id}'),
                  leading: ConnectorMark(asset: c.mark),
                  leadingWidth: 40,
                  title: c.title(l10n),
                  entries: [
                    if (grant != null)
                      for (final id in grant.agents) labels[id] ?? id,
                  ],
                  subtitle: grant != null
                      ? (grant.agents.isEmpty ? l10n.agentMcpNone : null)
                      : account == null
                      ? c.blurb(l10n)
                      : connectorAccountStatus(account),
                  subtitleMaxLines: 2,
                  trailing: busy
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : item == null
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                          onPressed: open,
                          child: Text(l10n.commonInstall),
                        )
                      : grant != null
                      ? null
                      : Switch.adaptive(
                          value: item.enabled,
                          onChanged: (on) => _change(context, ref, c.id, on ? 'enable' : 'disable'),
                        ),
                  onTap: busy ? null : open,
                );
              },
            ),
        ],
      ),
    );
  }
}

class _Details extends ConsumerWidget {
  const _Details(this.connector);
  final OfficialConnector connector;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final id = connector.id;
    final item = ref.watch(mobileConnectorsProvider).value?[id];
    final ops = ref.read(mobileConnectorsProvider.notifier);
    final title = connector.title(l10n);
    final grant = ref
        .watch(agentMcpAccessProvider)
        .value
        ?.servers
        .where((s) => s.source == 'official' && s.name == 'official_$id')
        .firstOrNull;
    final account = item?.account;
    final tile = account == null
        ? null
        : ConnectorAccountTile(
            account: account,
            mine: ops.mine(id),
            operate: (operation) =>
                _change(context, ref, id, operation == null ? 'cancel' : 'start', operation: operation),
          );
    final remove = ListPageRow(
      icon: AppIcons.delete,
      title: l10n.hubPluginUninstall,
      onTap: ops.busy(id)
          ? null
          : () async {
              final ok = await showAppDialog<bool>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: Text(l10n.workshopInstalledRemoveTitle(title)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
                    FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.hubPluginUninstall)),
                  ],
                ),
              );
              if (ok == true && context.mounted && await _change(context, ref, id, 'uninstall') && context.mounted) {
                Navigator.pop(context);
              }
            },
    );
    if (grant != null && tile != null) {
      return McpAccessSheet(
        key: ValueKey(grant.revision),
        server: grant,
        labels: {for (final a in ref.watch(knownAgentsProvider)) a.id: a.label},
        account: tile,
        footer: remove,
      );
    }
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: SheetTitleBar(title)),
            if (tile != null)
              tile
            else if (item != null)
              ListPageRow(
                leading: ConnectorMark(asset: connector.mark),
                title: item.enabled ? l10n.commonFailedTryAgain : title,
                trailing: Switch.adaptive(
                  value: item.enabled,
                  onChanged: (on) => _change(context, ref, id, on ? 'enable' : 'disable'),
                ),
                onTap: item.enabled ? () => ref.invalidate(mobileConnectorsProvider) : null,
              ),
            remove,
          ],
        ),
      ),
    );
  }
}
