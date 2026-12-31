import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/host_projection.dart';
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../theme/app_icons.dart';

class McpGrantControls extends ConsumerStatefulWidget {
  const McpGrantControls({super.key, required this.overview, required this.labels});

  final AgentMcpOverview overview;
  final Map<String, String> labels;

  @override
  ConsumerState<McpGrantControls> createState() => _McpGrantControlsState();
}

class _McpGrantControlsState extends ConsumerState<McpGrantControls> {
  bool _saving = false;

  Future<bool> _confirm(String title, String message) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonConfirm)),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _change({McpReload? session}) async {
    final l10n = context.l10n;
    final client = ref.read(chatConnectionProvider)!.client;
    String? mode;
    if (session == null) {
      mode = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(l10n.mcpAgentPolicy),
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 12), child: Text(l10n.mcpPolicyScope)),
            for (final entry in _policies(l10n).entries)
              ListTile(
                title: Text(entry.value),
                selected: entry.key == widget.overview.policy,
                onTap: () => Navigator.pop(ctx, entry.key),
              ),
          ],
        ),
      );
      if (!mounted || mode == null || mode == widget.overview.policy) return;
      if (mode == 'allow' && !await _confirm(l10n.mcpPolicyAllow, l10n.mcpPolicyWarning)) return;
    } else if (!await _confirm(session.title, l10n.mcpReloadHint)) {
      return;
    }
    if (!mounted || ref.read(chatConnectionProvider)?.client != client) return;
    setState(() => _saving = true);
    try {
      if (session == null) {
        await setAgentMcpPolicy(client, mode!);
      } else {
        await reloadAgentMcp(client, session);
      }
      if (mounted) ScaffoldMessenger.of(context).showBriefNotice(l10n.commonSaved);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showBriefNotice(l10n.commonFailedTryAgain);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        ref.invalidate(agentMcpAccessProvider);
      }
    }
  }

  Map<String, String> _policies(L10n l10n) => {
    'off': l10n.mcpPolicyOff,
    'ask': l10n.mcpPolicyAsk,
    'allow': l10n.mcpPolicyAllow,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    if (widget.overview.reloads.isNotEmpty) {
      ref.listen(
        hostProjectionProvider.select(
          (snapshot) => snapshot.value?.live
              .where((row) => widget.overview.reloads.any((s) => s.key == row.key))
              .map((row) => '${row.key}:${row.status}')
              .join(),
        ),
        (_, _) => ref.invalidate(agentMcpAccessProvider),
      );
    }
    return Column(
      children: [
        ListPageRow(
          icon: AppIcons.permissions,
          title: l10n.mcpAgentPolicy,
          subtitle: _policies(l10n)[widget.overview.policy],
          onTap: _saving ? null : () => _change(),
        ),
        for (final session in widget.overview.reloads)
          ListPageRow(
            icon: AppIcons.refresh,
            title: '${l10n.mcpNativeReload} · ${session.title}',
            subtitle: [
              widget.labels[session.backendId] ?? session.backendId,
              if (!session.idle) l10n.mcpReloadBusy,
            ].join(' · '),
            onTap: _saving || !session.idle ? null : () => _change(session: session),
          ),
        if (_saving) const LinearProgressIndicator(),
      ],
    );
  }
}
