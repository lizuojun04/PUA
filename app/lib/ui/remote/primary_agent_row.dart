import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/primary_agent.dart';
import '../chat/agent/agent_mark.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';

class PrimaryAgentRow extends ConsumerWidget {
  const PrimaryAgentRow({super.key, required this.options});

  final List<AgentEngineOption> options;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (options.isEmpty) return const SizedBox.shrink();
    final l10n = context.l10n;
    final selected = ref.watch(primaryAgentProvider).value;
    final labels = {'': l10n.agentsKeepCurrent, for (final option in options) option.iconId: option.label};
    final current = labels.containsKey(selected) ? selected! : '';
    final active = ref.watch(activeAgentBackendProvider);
    final following = options.where((option) => option.backendId == active).firstOrNull?.label;
    final effective = current.isEmpty ? following : labels[current];
    Widget mark(String id) => id.isEmpty
        ? const AgentMark.icon(AppIcons.chat)
        : id == 'dsh'
        ? const AgentMark.dsh()
        : AgentMark(id: id, label: labels[id]!);
    return ListPageRow(
      leading: const AgentMark.icon(AppIcons.pin),
      title: l10n.agentsPrimary,
      value: effective ?? l10n.agentsKeepCurrent,
      subtitle: current.isEmpty && following != null ? l10n.agentsKeepCurrent : null,
      onTap: () async {
        final next = await showAppSheet<String>(
          context,
          isScrollControlled: true,
          builder: (sheet) => SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SheetTitleBar(l10n.agentsPrimary),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                    child: Text(
                      effective == null ? l10n.agentsPrimaryHint : l10n.agentsPrimaryUsing(effective),
                      style: Theme.of(sheet).textTheme.bodyMedium
                          ?.copyWith(color: Theme.of(sheet).colorScheme.onSurfaceVariant),
                    ),
                  ),
                  for (final item in labels.entries)
                    ListPageRow(
                      leading: mark(item.key),
                      title: item.value,
                      chevron: false,
                      trailing: item.key == current
                          ? Icon(AppIcons.done, color: Theme.of(sheet).colorScheme.primary)
                          : null,
                      onTap: () => Navigator.pop(sheet, item.key),
                    ),
                ],
              ),
            ),
          ),
        );
        if (!context.mounted || next == null) return;
        final saved = await ref.read(primaryAgentProvider.notifier).select(next.isEmpty ? null : next);
        if (!saved && context.mounted) ScaffoldMessenger.of(context).showBriefNotice(l10n.commonSaveFailed);
      },
    );
  }
}
