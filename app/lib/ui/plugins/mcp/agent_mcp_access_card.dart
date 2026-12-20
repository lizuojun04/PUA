import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_known_state.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/connection_state.dart';
import '../../../state/custom_mcp_state.dart';
import '../../../state/mobile_runtime.dart';
import '../../../state/primary_agent.dart';
import '../../../state/mcp_host_servers_state.dart';
import '../../chat/agent/agent_mark.dart';
import '../../chat/widgets/peer_message.dart' show peerName;
import '../../common/app_sheet.dart';
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../remote/agents_page.dart';
import '../official_connectors.dart';
import 'mcp_host_server_form_page.dart';
import 'mcp_mark.dart';
import 'local_mcp_service_page.dart';

OfficialConnector? _official(AgentMcpAccess row) =>
    row.source == 'official' ? OfficialConnector.values.where((c) => row.name == 'official_${c.id}').firstOrNull : null;

String _toolName(L10n l10n, AgentMcpAccess row) => row.source == 'official'
    ? '${_official(row)?.title(l10n) ?? row.name} · ${l10n.connectorsOfficial}'
    : row.source != 'builtin'
    ? row.name
    : switch (row.name) {
        'peers' => l10n.mcpDelegateTool,
        'phone' => l10n.mcpControlTool,
        'web_search' => l10n.mcpSearchTool,
        _ => row.name,
      };

Future<void> editAccess(BuildContext context, WidgetRef ref, AgentMcpAccess row) async {
  final labels = {for (final a in ref.read(knownAgentsProvider)) a.id: a.label};
  final saved = await showAppSheet<bool>(
    context,
    isScrollControlled: true,
    builder: (sheet) => McpAccessSheet(server: row, labels: labels),
  );
  if (!context.mounted || saved == null) return;
  ref.invalidate(agentMcpAccessProvider);
  ScaffoldMessenger.of(context).showBriefNotice(saved ? context.l10n.commonSaved : context.l10n.commonSaveFailedRetry);
}

Future<void> editNewAccess(BuildContext context, WidgetRef ref, String name) async {
  try {
    final rows = await ref.refresh(agentMcpAccessProvider.future);
    final server = rows.where((s) => s.name == name && s.source == 'mobile').firstOrNull;
    if (context.mounted && server != null) await editAccess(context, ref, server);
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.of(context).showBriefNotice(context.l10n.commonFailedTryAgain);
  }
}

class AgentMcpAccessCard extends ConsumerWidget {
  const AgentMcpAccessCard({super.key, this.includeOfficial = true});
  final bool includeOfficial;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final access = ref.watch(agentMcpAccessProvider);
    final labels = {for (final a in ref.watch(knownAgentsProvider)) a.id: a.label};
    if (access.hasError) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: ListPageCard(
          children: [
            ListPageRow(
              icon: AppIcons.permissions,
              title: l10n.agentMcpAccess,
              subtitle: l10n.commonFailedTryAgain,
              onTap: () => ref.invalidate(agentMcpAccessProvider),
            ),
          ],
        ),
      );
    }
    final servers = access.value?.where((s) => includeOfficial || s.source != 'official');
    if (servers == null || servers.isEmpty) return const SizedBox.shrink();

    String summary(AgentMcpAccess row) {
      if (!row.available) return l10n.agentMcpUnsupported;
      final names = [
        if (row.dsh || row.agents.contains("dsh")) l10n.agentBackendDsh,
        for (final id in row.agents)
          if (id != "dsh") labels[id] ?? peerName(id),
      ];
      return [
        names.isEmpty ? l10n.agentMcpNone : names.join(' · '),
        if (row.supervised) l10n.mcpLocalEnabled,
        if (row.packageVersion != null) 'v${row.packageVersion}',
      ].join('  ·  ');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: l10n.agentMcpAccess,
          children: [
            for (final row in servers)
              ListPageRow(
                icon: switch ((row.source, row.name)) {
                  ('builtin', 'peers') => AppIcons.subagents,
                  ('builtin', 'phone') => AppIcons.phoneStorage,
                  ('builtin', 'web_search') => AppIcons.search,
                  _ => AppIcons.plugin,
                },
                leading: switch (_official(row)) {
                  final connector? => ConnectorMark(asset: connector.mark),
                  null => connectorLogo(row.name, package: row.packageName),
                },
                title: _toolName(l10n, row),
                subtitle: summary(row),
                subtitleMaxLines: 2,
                onTap: row.available ? () => editAccess(context, ref, row) : null,
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Text(
            l10n.agentMcpHint,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class McpAccessSheet extends ConsumerStatefulWidget {
  const McpAccessSheet({super.key, required this.server, required this.labels, this.account, this.footer});
  final Widget? account;
  final Widget? footer;
  final AgentMcpAccess server;
  final Map<String, String> labels;

  @override
  ConsumerState<McpAccessSheet> createState() => McpAccessSheetState();
}

class McpAccessSheetState extends ConsumerState<McpAccessSheet> {
  late final agents = {...widget.server.agents};
  late bool supervised = widget.server.supervised;
  late bool shared = widget.server.shared;
  late bool dsh = widget.server.dsh;

  bool get accessChanged => !setEquals(agents, widget.server.agents) || shared != widget.server.shared;

  Future<void> _setDsh(bool enabled) async {
    final row = widget.server;
    if (row.source == 'host') {
      final error = await ref.read(mcpHostActionsProvider).setEnabled(row.name, enabled);
      if (error != null) throw StateError(error);
    } else {
      await ref.read(customMcpActionsProvider).setEnabled(row.source, enabled);
    }
  }

  bool saving = false;

  Future<void> _update() async {
    final l10n = context.l10n;
    final row = widget.server;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.mcpPackageUpdate),
        content: Text(l10n.mcpPackageUpdateHint),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.commonUpdate)),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    setState(() => saving = true);
    try {
      final data = await ref.read(applicationRuntimeProvider)!.request('mcp-update', {
        'name': row.name,
        'revision': row.revision,
      });
      if (!mounted) return;
      if (data['current'] == true) {
        setState(() => saving = false);
        ScaffoldMessenger.of(context).showBriefNotice(l10n.mcpPackageCurrent);
      } else {
        Navigator.pop(context, true);
      }
    } catch (_) {
      if (mounted) Navigator.pop(context, false);
    }
  }

  Future<void> _save() async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    setState(() => saving = true);
    try {
      // Remove access before granting it elsewhere. The two Host APIs are independent.
      if (!dsh && widget.server.dsh) await _setDsh(false);
      if (accessChanged) await saveAgentMcpAccess(client, widget.server, agents, shared);
      if (!mounted || !identical(client, ref.read(activeConnectionProvider).value?.client)) return;
      if (dsh && !widget.server.dsh) await _setDsh(true);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) Navigator.pop(context, false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final editable =
        ref.watch(activeConnectionProvider).value?.hasDsh == true &&
        (widget.server.source == 'host'
            ? ref.watch(mcpHostWritableProvider)
            : ref
                      .watch(customMcpServersProvider)
                      .value
                      ?.servers
                      .any((s) => s.id == widget.server.source && s.raw != null) ==
                  true);
    final labels = {
      for (final agent in widget.labels.entries)
        if (agent.key != 'dsh' || const {'mobile', 'builtin', 'official'}.contains(widget.server.source))
          agent.key: agent.value,
      for (final id in widget.server.agents)
        if (id != 'dsh') id: widget.labels[id] ?? peerName(id),
    };
    final preferred = ref.watch(primaryAgentProvider).value;
    final ordered = labels.entries.toList();
    final first = ordered.indexWhere((row) => row.key == preferred);
    if (first > 0) ordered.insert(0, ordered.removeAt(first));
    ref.listen(activeConnectionProvider.select((c) => c.value?.client), (prev, next) {
      if (!identical(prev, next)) Navigator.maybePop(context);
    });
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SheetTitleBar(_toolName(l10n, widget.server)),
            ),
            if (widget.server.origin != null || widget.server.packageName != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(
                  [
                    if (widget.server.origin case final origin?)
                      '${l10n.mcpFromAgent} · ${labels[origin] ?? peerName(origin)}',
                    if (widget.server.packageName case final name?) '$name@${widget.server.packageVersion}',
                  ].join('\n'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (widget.server.name == 'peers')
              Padding(padding: const EdgeInsets.all(16), child: Text(l10n.agentDelegateHint)),
            if (widget.account case final account?)
              account
            else if (widget.server.source == 'official')
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(l10n.officialMcpAccount, style: Theme.of(context).textTheme.bodyMedium),
              )
            else if (widget.server.source != 'mobile' && widget.server.source != 'builtin')
              ListPageRow(
                leading: const AgentMark.dsh(),
                title: l10n.agentBackendDsh,
                trailing: Switch.adaptive(
                  value: dsh,
                  onChanged: saving || !editable ? null : (on) => setState(() => dsh = on),
                ),
              ),
            for (final item in ordered)
              ListPageRow(
                leading: item.key == 'dsh' ? const AgentMark.dsh() : AgentMark(id: item.key, label: item.value),
                title: item.value,
                trailing: Switch.adaptive(
                  value: agents.contains(item.key),
                  onChanged: saving
                      ? null
                      : (on) {
                          setState(() {
                            if (on) {
                              agents.add(item.key);
                            } else {
                              agents.remove(item.key);
                            }
                          });
                        },
                ),
              ),
            if (labels.isEmpty)
              ListPageRow(
                icon: AppIcons.engine,
                title: l10n.agentsManage,
                subtitle: l10n.agentsManageHint,
                onTap: () => Navigator.of(context).pushReplacement(AgentsPage.route()),
              ),
            if (widget.server.source == 'mobile') ...[
              if (widget.server.localHttp && ref.watch(applicationRuntimeProvider) != null)
                ListPageRow(
                  icon: AppIcons.power,
                  title: l10n.mcpLocalService,
                  subtitle: supervised ? l10n.mcpLocalEnabled : l10n.mcpLocalManual,
                  onTap: saving
                      ? null
                      : () {
                          final runtime = ref.read(applicationRuntimeProvider);
                          if (runtime == null) {
                            ScaffoldMessenger.of(context).showBriefNotice(l10n.commonFailedTryAgain);
                            return;
                          }
                          Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => LocalMcpServicePage(
                                runtime: runtime,
                                server: widget.server,
                                onSaved: (value) {
                                  if (!mounted) return;
                                  setState(() => supervised = value);
                                  ref.invalidate(agentMcpAccessProvider);
                                },
                              ),
                            ),
                          );
                        },
                ),
              if (widget.server.packageName != null)
                ListPageRow(icon: AppIcons.refresh, title: l10n.mcpPackageUpdate, onTap: saving ? null : _update),
              ListPageRow(
                icon: AppIcons.configure,
                title: l10n.commonEdit,
                onTap: saving
                    ? null
                    : () async {
                        final runtime = ref.read(applicationRuntimeProvider)!;
                        final row = widget.server;
                        try {
                          final data = await runtime.request('mcp-settings', {
                            'name': row.name,
                            'revision': row.revision,
                          });
                          if (!context.mounted) return;
                          final saved = await Navigator.push<bool>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => McpHostServerFormPage(
                                mobile: runtime,
                                revision: row.revision,
                                existing: McpHostServer(row.name, data['settings'] as Map<String, dynamic>, own: false),
                              ),
                            ),
                          );
                          if (context.mounted && saved == true) Navigator.pop(context, true);
                        } catch (_) {
                          if (context.mounted) Navigator.pop(context, false);
                        }
                      },
              ),
              ListPageRow(
                icon: AppIcons.delete,
                title: l10n.commonDelete,
                onTap: saving
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(l10n.mcpDeleteTitle(widget.server.name)),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
                              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.commonDelete)),
                            ],
                          ),
                        );
                        if (!mounted || ok != true) return;
                        try {
                          await ref.read(applicationRuntimeProvider)!.request('mcp', {
                            'name': widget.server.name,
                            'revision': widget.server.revision,
                          });
                          if (context.mounted) Navigator.pop(context, true);
                        } catch (_) {
                          if (context.mounted) Navigator.pop(context, false);
                        }
                      },
              ),
            ],
            if (labels.isNotEmpty && widget.server.source != 'builtin' && widget.server.source != 'official') ...[
              const Divider(indent: 16, endIndent: 16),
              ListPageRow(
                icon: AppIcons.remoteHosts,
                title: l10n.agentMcpShared,
                subtitle: l10n.agentMcpSharedHint,
                subtitleMaxLines: 5,
                trailing: Switch.adaptive(
                  value: shared && agents.isNotEmpty,
                  onChanged: saving || agents.isEmpty ? null : (value) => setState(() => shared = value),
                ),
              ),
            ],
            ?widget.footer,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: FilledButton(
                onPressed: saving || (!accessChanged && dsh == widget.server.dsh) ? null : _save,
                child: Text(l10n.commonSave),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
