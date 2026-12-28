import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../chat/agent/agent_mark.dart';
import '../../common/list_page_row.dart';
import '../../features/feature_widgets.dart';
import '../../theme/app_icons.dart';
import '../agent_sign_in_page.dart' show AgentRowSpinner;
import 'channel_draft.dart';

class ChannelUsersSection extends StatelessWidget {
  const ChannelUsersSection({
    super.key,
    required this.draft,
    required this.targets,
    required this.channel,
    required this.staged,
    required this.busy,
    required this.enabled,
    required this.onToggle,
  });

  final ChannelDraft draft;
  final List<ModelChannelTarget> targets;

  final ModelChannel? channel;
  final Set<String> staged;
  final String? busy;
  final bool enabled;
  final void Function(String backend, bool on) onToggle;

  bool fits(ModelChannelTarget target) =>
      channel?.fits.contains(target.backend) ??
      channelCouldServe(
        target,
        endpoints: draft.endpointMap,
        transport: draft.transport,
        models: draft.models,
        modelSlots: draft.slotMap,
        modelProvider: draft.modelProvider,
      );

  bool _on(String backend) => (channel?.uses ?? staged).contains(backend);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget row(String backend, String label, Widget mark, {String? note, bool installed = true}) => ListPageRow(
      key: ValueKey('channel-user-$backend'),
      leading: mark,
      title: label,
      subtitle: note,
      subtitleMaxLines: 2,
      chevron: false,
      trailing: busy == backend
          ? const AgentRowSpinner()
          : Switch.adaptive(
              value: _on(backend),
              onChanged: !installed || !enabled || busy != null ? null : (value) => onToggle(backend, value),
            ),
    );

    String? noteOf(ModelChannelTarget target) {
      if (!target.installed) return l10n.agentBackendNotInstalled;
      final translated =
          draft.transport == 'gateway' &&
          target.nativeProtocol != 'multi' &&
          !draft.endpointMap.containsKey(target.nativeProtocol);
      return [if (!target.many) l10n.modelChannelSwitches, if (translated) l10n.channelTranslatedNote].join(' · ');
    }

    final rows = [
      for (final target in targets)
        if (fits(target))
          row(
            target.backend,
            target.label,
            AgentMark(id: target.backend, label: target.label),
            note: noteOf(target),
            installed: target.installed,
          ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListPageCard(
            title: l10n.channelUsers,
            children: rows.isEmpty
                ? [ListPageRow(icon: AppIcons.info, title: l10n.modelChannelNoUsers, titleMaxLines: 3)]
                : rows,
          ),
          FeatureNote(l10n.channelUsersNote),
        ],
      ),
    );
  }
}
