import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_known_state.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/mobile_runtime.dart';
import '../../chat/agent/agent_mark.dart';
import '../../chat/agent/agent_name.dart' show mcpAgentName;
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../theme/app_icons.dart';

final _discovery = FutureProvider.autoDispose<List<Map>>((ref) async {
  final runtime = ref.watch(applicationRuntimeProvider);
  if (runtime == null) return [];
  final data = await runtime.request('mcp-import');
  return (data['found'] as List? ?? []).cast<Map>();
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

  Future<void> _move(Map row, String label) async {
    final l10n = context.l10n;
    final runtime = ref.read(applicationRuntimeProvider);
    final merge = row['merge'] as String?;
    final action = merge == null ? l10n.mcpTakeOver : l10n.mcpMergeAccess;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(action),
        content: SingleChildScrollView(
          child: Text(
            [
              '${row['name']} · $label',
              if (row['target'] case final String target) target,
              row['file'],
              if (row['project'] != null) row['project'],
              '',
              if (merge != null) '→ $merge',
              merge == null ? l10n.mcpMoveHint : l10n.mcpMergeHint,
            ].join('\n'),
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
      await runtime.request('mcp-import', {'pick': row['id']});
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
    final rows = state.value ?? [];
    if (rows.isEmpty && !state.hasError) return const SizedBox.shrink();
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
          if (ready)
            row['target']
          else if (row['status'] == 'conflict')
            l10n.mcpNativeConflict
          else
            l10n.mcpNativeUnsupported,
        ].whereType<String>().join(' · '),
        subtitleMaxLines: 2,
        meta: ready ? (row['merge'] == null ? l10n.mcpTakeOver : l10n.mcpMergeAccess) : null,
        onTap: ready && !_busy ? () => _move(row, label) : null,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: ListPageCard(
        title: l10n.mcpNativeFound,
        children: [
          if (state.hasError) ListPageRow(icon: AppIcons.refresh, title: l10n.commonFailedTryAgain, onTap: _refresh),
          for (final row in rows) item(row),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}
