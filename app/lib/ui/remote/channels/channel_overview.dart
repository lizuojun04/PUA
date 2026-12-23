import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../chat/agent/agent_mark.dart';
import '../../common/fade_in.dart';
import '../../common/list_page_row.dart';
import '../../common/status_chip.dart';
import '../../features/feature_widgets.dart';
import '../../providers/provider_widgets.dart' show Monogram, ProviderDot;
import '../../theme/app_icons.dart';
import '../agent_settings_page.dart';
import 'channel_bits.dart';
import 'channel_gateway.dart';
import 'channel_ops.dart';

class ChannelOverview extends ConsumerWidget {
  const ChannelOverview({super.key, required this.all, required this.onPickAgent});

  final ModelChannels all;

  final ValueChanged<String> onPickAgent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: l10n.modelChannelsKeys,
          children: [
            for (final (index, channel) in all.channels.indexed)
              FadeSlideIn(
                key: ValueKey(channel.id),
                index: index,
                child: ListPageRow(
                  key: ValueKey('channel-all-${channel.id}'),
                  leading: Monogram(channel.name),
                  title: channel.name,
                  badge: ChannelTags([
                    ChannelTag(channelTransportLabel(l10n, channel.transport)),
                    if (channel.endpoints.length > 1) ChannelTag(l10n.channelProtocolCount(channel.endpoints.length)),
                  ]),
                  subtitle: [channelSummary(channel), if (channel.uses.isEmpty) l10n.modelChannelsUnused].join(' · '),
                  entries: [
                    for (final target in all.targets)
                      if (channel.uses.contains(target.backend)) target.label,
                  ],
                  subtitleMaxLines: 2,
                  chevron: true,
                  onTap: () => unawaited(openChannelForm(context, ref, all, channel: channel)),
                ),
              ),
            ListPageRow(
              key: const ValueKey('channel-add'),
              icon: AppIcons.add,
              iconColor: scheme.primary,
              title: l10n.modelChannelsAdd,
              subtitle: all.channels.isEmpty ? l10n.modelChannelsAddHint : null,
              subtitleMaxLines: 2,
              chevron: false,
              onTap: () => unawaited(openChannelForm(context, ref, all)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        ListPageCard(
          title: l10n.modelChannelsAccounts,
          children: [
            for (final target in all.targets)
              ListPageRow(
                key: ValueKey('channel-target-${target.backend}'),
                leading: AgentMark(id: target.backend, label: target.label),
                title: target.label,
                subtitle: _route(l10n, target),
                trailing: ProviderDot(_tone(l10n, target)),
                chevron: true,
                onTap: target.installed
                    ? () => onPickAgent(target.backend)
                    : () => push(AgentSettingsPage.route(target.backend)),
              ),
          ],
        ),
        FeatureNote(l10n.channelAccountsNote),
        GatewayStatusCard(all: all),
      ],
    );
  }

  ModelChannel? _active(ModelChannelTarget target) =>
      all.channels.where((channel) => channel.id == target.active).firstOrNull ?? all.usedBy(target.backend);

  String _route(L10n l10n, ModelChannelTarget target) {
    if (!target.installed) return l10n.agentBackendNotInstalled;
    if (target.many) {
      final used = all.channels.where((channel) => channel.uses.contains(target.backend)).length;
      return [
        if (target.oauth == 'ok') l10n.channelOfficial,
        if (used > 0) l10n.modelChannelsCount(used),
        if (target.oauth != 'ok' && used == 0) l10n.agentSignInMissing,
      ].join(' · ');
    }
    if (_active(target) case final channel?) {
      return '${channel.name} · ${channelTransportLabel(l10n, channel.transport)}';
    }
    return '${l10n.channelOfficial} · ${channelOauthState(l10n, target.oauth).$2}';
  }

  StatusTone _tone(L10n l10n, ModelChannelTarget target) {
    if (!target.installed) return StatusTone.idle;
    if (_active(target) != null || all.channels.any((c) => c.uses.contains(target.backend))) return StatusTone.ok;
    return channelOauthState(l10n, target.oauth).$1;
  }
}
