import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_known_state.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/mobile_runtime.dart';
import '../../chat/agent/agent_mark.dart';
import '../../chat/agent/agent_name.dart' show mcpAgentName;
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../theme/app_icons.dart';

final _discovery = FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final runtime = ref.watch(applicationRuntimeProvider)!;
  final cwd = ref.watch(agentChatProvider.select((view) => view.cwd)) ?? ref.watch(agentNewChatCwdProvider);
  return {
    ...await runtime.request('mcp-import', {'cwd': ?cwd}),
    'cwd': cwd,
  };
}, retry: (_, _) => null);

class McpDiscoveryCard extends ConsumerStatefulWidget {
  const McpDiscoveryCard({super.key});

  @override
  ConsumerState<McpDiscoveryCard> createState() => _McpDiscoveryCardState();
}

class _McpDiscoveryCardState extends ConsumerState<McpDiscoveryCard> {
  late final AppLifecycleListener _lifecycle;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    ref.invalidate(_discovery);
    ref.invalidate(agentMcpAccessProvider);
  }

  Future<void> _move(Map row, Map<String, String> labels, String? cwd) async {
    final l10n = context.l10n;
    final runtime = ref.read(applicationRuntimeProvider);
    final merge = row['merge'] as String?;
    final action = merge == null ? l10n.mcpTakeOver : l10n.mcpMergeAccess;
    final agent = row['agent'] as String;
    final others = (row['sharedWith'] as List?)?.cast<String>() ?? const <String>[];
    final grant = others.isEmpty
        ? agent
        : await showDialog<String>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text(l10n.mcpSharedConfig),
              children: [
                for (final id in [agent, ...others])
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, id),
                    child: Text(labels[id] ?? mcpAgentName(id)),
                  ),
              ],
            ),
          );
    if (!mounted || grant == null) return;
    final label = labels[grant] ?? mcpAgentName(grant);
    final fields = [
      (l10n.stateConfigFile, row['file'] as String),
      if (row['target'] case final String target)
        (row['transport'] == 'streamable-http' ? l10n.mcpServerHost : l10n.mcpProgram, target),
      if (row['project'] case final String project) (l10n.mcpSourceProject, project),
      if (merge != null) (l10n.mcpMergeInto, merge),
      (l10n.mcpGrantTo, label),
      (l10n.mcpGrantScope, l10n.mcpAllWorkspaces),
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("$action · ${row['name']}"),
        content: SingleChildScrollView(
          child: SizedBox(
            width: 540,
            child: SelectionArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Table(
                    border: TableBorder.symmetric(inside: Divider.createBorderSide(ctx)),
                    columnWidths: const {0: FractionColumnWidth(0.32)},
                    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                    children: [
                      for (final (key, value) in fields)
                        TableRow(
                          children: [
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8, top: 8, bottom: 8),
                              child: Text(key, style: Theme.of(ctx).textTheme.labelLarge),
                            ),
                            Padding(
                              padding: const EdgeInsetsDirectional.only(start: 8, top: 8, bottom: 8),
                              child: Text(value),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(merge == null ? l10n.mcpMoveHint : l10n.mcpMergeHint),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    if (!mounted || ok != true || runtime == null || runtime != ref.read(applicationRuntimeProvider)) return;
    setState(() => _busy = true);
    var message = l10n.commonSaved;
    try {
      await runtime.request('mcp-import', {'pick': row['id'], 'grant': grant, 'cwd': ?cwd});
    } catch (error) {
      message = switch (error) {
        StateError(message: 'mcp-conflict') => l10n.mcpConflict,
        StateError(message: 'mcp-duplicate') => l10n.mcpDuplicateService,
        _ => l10n.commonSaveFailedRetry,
      };
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _refresh();
    ScaffoldMessenger.of(context).showBriefNotice(message);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(_discovery);
    final rows = (state.value?['found'] as List? ?? []).cast<Map>();
    final files = (state.value?['sources'] as List? ?? []).cast<Map>();
    String status(Map row) => switch (row['reason'] ?? row['status']) {
      'disabled' => l10n.mcpDisabled,
      'symlink' => l10n.mcpSymlink,
      'conflict' => l10n.mcpNativeConflict,
      'unreadable' => l10n.mcpUnreadable,
      _ => l10n.mcpNativeUnsupported,
    };
    final labels = {for (final agent in ref.watch(knownAgentsProvider)) agent.id: agent.label};
    Widget item(Map row) {
      final agent = row['agent'] as String;
      final label = labels[agent] ?? mcpAgentName(agent);
      final ready = row['status'] == 'ready';
      return ListPageRow(
        leading: AgentMark(id: agent, label: label),
        title: row['name'] as String? ?? label,
        subtitle: [
          label,
          for (final id in (row['sharedWith'] as List? ?? []).cast<String>()) labels[id] ?? mcpAgentName(id),
          if (ready) row['target'] else status(row),
          row['file'],
        ].whereType<String>().join(' · '),
        subtitleMaxLines: 4,
        meta: ready ? (row['merge'] == null ? l10n.mcpTakeOver : l10n.mcpMergeAccess) : null,
        onTap: ready && !_busy && !state.isLoading ? () => _move(row, labels, state.value?['cwd'] as String?) : null,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: ListPageCard(
        title: l10n.mcpNativeFound,
        children: [
          for (final row in rows) item(row),
          if (_busy || state.isLoading)
            const LinearProgressIndicator()
          else
            ListPageRow(
              icon: AppIcons.refresh,
              title: state.hasError ? l10n.commonFailedTryAgain : l10n.mcpRescan,
              subtitle: rows.isEmpty && !state.hasError ? l10n.mcpScanEmpty : l10n.mcpNativeSource,
              onTap: _refresh,
            ),
          if (files.isNotEmpty)
            ListPageRow(
              title: l10n.mcpScanDetails,
              meta: files.length.toString(),
              onTap: () => showDialog<void>(
                context: context,
                builder: (_) => _ScanDetails(files: files, labels: labels),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScanDetails extends StatelessWidget {
  const _ScanDetails({required this.files, required this.labels});

  final List<Map> files;
  final Map<String, String> labels;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pathWidth = (MediaQuery.sizeOf(context).width - 440).clamp(220.0, 640.0);
    DataRow source(Map file) {
      final agent = file['agent'] as String;
      final (status, count) = switch (file['status']) {
        'found' => (l10n.mcpScanFound, file['count'].toString()),
        'empty' => (l10n.mcpNoServers, '0'),
        'missing' => (l10n.mcpFileMissing, '—'),
        _ => (l10n.mcpScanReadError, '—'),
      };
      return DataRow(
        cells: [
          DataCell(Text(labels[agent] ?? mcpAgentName(agent))),
          DataCell(Text(status)),
          DataCell(Text(count)),
          DataCell(
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: pathWidth),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(file['file'] as String)),
            ),
          ),
        ],
      );
    }

    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 1040),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(l10n.mcpScanDetails),
      content: SelectionArea(
        child: SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 8,
              headingRowHeight: 40,
              dataRowMinHeight: 40,
              dataRowMaxHeight: double.infinity,
              columns: [
                DataColumn(label: Text(l10n.pluginsNamespaceAgent)),
                DataColumn(label: Text(l10n.commonStatus)),
                DataColumn(label: Text(l10n.engineFieldQuantity), numeric: true),
                DataColumn(label: Text(l10n.stateConfigFile)),
              ],
              rows: files.map(source).toList(),
            ),
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonClose))],
    );
  }
}
