import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mcp_mark.dart';
import '../../../state/mobile_runtime.dart';
import '../../common/brief_notice.dart';

import '../../../l10n/l10n.dart';
import '../../../state/agent_mcp_access.dart';
import '../../../state/mcp_registry.dart';
import '../../common/list_page_row.dart';

class ThirdPartyConnectorsCard extends ConsumerWidget {
  const ThirdPartyConnectorsCard({super.key, required this.search, required this.onConnect, required this.onAdd});

  final String search;
  final VoidCallback onConnect;
  final ValueChanged<McpListing> onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final term = search.toLowerCase().replaceAll('_', '-');
    final managed = ref.watch(agentMcpAccessProvider).value?.servers ?? const <AgentMcpAccess>[];
    final rows = [
      if ('小红书 xhs rednote xiaohongshu-mcp'.contains(term) && !managed.any((s) => s.name == 'xiaohongshu-mcp'))
        _row(l10n.mcpXiaohongshu, 'xiaohongshu-mcp', l10n.mcpConnect, onConnect),
      if ('微信公众号 wechat official accounts weixin-search-mcp'.contains(term) &&
          !managed.any((s) => s.packageName == 'weixin-search-mcp' || s.name == 'weixin_search_mcp'))
        _row(l10n.mcpWeixin, 'weixin_search_mcp', l10n.commonAdd, () async {
          final runtime = ref.read(applicationRuntimeProvider)!;
          try {
            final variant = await runtime.request('mcp-variant', const {
              'variant': {
                'kind': 'pypi',
                'spec': {
                  'identifier': 'weixin-search-mcp',
                  'version': '0.2.1',
                  'packageArguments': [
                    {'type': 'named', 'name': '--transport', 'value': 'stdio'},
                  ],
                },
              },
            });
            if (!context.mounted || ref.read(applicationRuntimeProvider) != runtime) return;
            onAdd(McpListing('weixin_search_mcp', l10n.mcpWeixin, l10n.mcpWeixinHint, [McpVariant.fromHost(variant)]));
          } catch (_) {
            if (context.mounted) ScaffoldMessenger.of(context).showBriefNotice(l10n.commonFailedTryAgain);
          }
        }),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: ListPageCard(title: l10n.mcpThirdPartyPopular, children: rows),
    );
  }

  Widget _row(String title, String id, String action, VoidCallback open) {
    return ListPageRow(
      key: ValueKey('connector-$id'),
      leadingWidth: 40,
      leading: connectorLogo(id),
      title: title,
      subtitle: id,
      trailing: OutlinedButton(
        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
        onPressed: open,
        child: Text(action),
      ),
      onTap: open,
    );
  }
}
