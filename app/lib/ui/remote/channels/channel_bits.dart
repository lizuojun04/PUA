import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../../state/model_channels_state.dart';
import '../../common/status_chip.dart';
import '../../theme/theme.dart';

class ChannelTag extends StatelessWidget {
  const ChannelTag(this.text, {super.key, this.accent = false});

  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: accent
            ? scheme.primary.withValues(alpha: dark ? 0.18 : 0.10)
            : scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.06),
        shape: const RoundedSuperellipseBorder(borderRadius: AppShape.radiusXs),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: theme.textTheme.labelSmall?.copyWith(
            color: accent ? scheme.primary : DshColors.of(context).textTertiary,
            fontWeight: accent ? FontWeight.w500 : null,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}

class ChannelTags extends StatelessWidget {
  const ChannelTags(this.tags, {super.key});

  final List<ChannelTag> tags;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: tags);
}

String channelTransportLabel(L10n l10n, String transport) =>
    transport == 'direct' ? l10n.channelTransportDirect : l10n.channelTransportGateway;

(StatusTone, String) channelOauthState(L10n l10n, String oauth) => switch (oauth) {
  'ok' => (StatusTone.ok, l10n.channelOauthSignedIn),
  'missing' => (StatusTone.warn, l10n.channelOauthMissing),
  _ => (StatusTone.idle, l10n.channelOauthUnknown),
};

String? channelOauthSource(L10n l10n, String? detail) => switch (detail) {
  'credentials-file' || 'oauth-file' || 'auth-file' => l10n.channelOauthFromFile,
  'oauth-env' => l10n.channelOauthFromEnv,
  'keychain' || 'keyring' => l10n.channelOauthFromKeychain,
  'cli-status' => l10n.channelOauthFromCli,
  _ => null,
};

String channelSummary(ModelChannel channel) => [
  ?channelHostOf(channel.endpoints),
  channel.endpoints.keys.map(channelProtocolLabel).join(' / '),
  if (channel.keyTail case final tail? when tail.isNotEmpty) '…$tail',
  if (channel.note.trim().isNotEmpty) channel.note.trim(),
].join(' · ');

bool agentHasChannels(AgentBackendInfo? backend) =>
    backend != null && (backend.activeChannel != null || backend.oauth != null);

String agentRouteLabel(L10n l10n, AgentBackendInfo? backend) {
  final active = backend?.activeChannel;
  return active == null ? l10n.channelOfficial : '${active.name} · ${channelTransportLabel(l10n, active.transport)}';
}

String channelProbeLine(L10n l10n, ModelChannelTestResult result) {
  if (!result.ok) {
    return [
      result.error?.trim().isNotEmpty == true ? result.error!.trim() : l10n.channelProbeFailed,
      if (result.hint case final hint? when hint.trim().isNotEmpty) hint.trim(),
    ].join(' · ');
  }
  return [
    if (result.latencyMs case final ms?) '$ms ms',
    switch (result.method) {
      'chat' => l10n.channelProbeChat,
      'models' => result.modelCount == null ? '/models' : l10n.channelProbeModels(result.modelCount!),
      _ => l10n.channelProbeOk,
    },
  ].join(' · ');
}
