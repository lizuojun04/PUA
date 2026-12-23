import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../chat/agent/agent_mark.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/status_chip.dart';
import '../../providers/provider_widgets.dart' show Monogram, SelectionTick;
import '../../providers/providers_page.dart' show LoginCapsule;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../agent_sign_in_page.dart' show AgentRowSpinner;
import 'channel_bits.dart';

class OfficialLoginRow extends StatelessWidget {
  const OfficialLoginRow({
    super.key,
    required this.target,
    required this.selected,
    required this.busy,
    required this.onSelect,
    required this.onSignIn,
  });

  final ModelChannelTarget target;
  final bool selected;
  final bool busy;
  final VoidCallback? onSelect;
  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final (tone, word) = channelOauthState(l10n, target.oauth);
    final missing = target.oauth == 'missing';
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: !target.many,
      child: ListPageRow(
        key: const ValueKey('channel-official'),
        leading: AgentMark(id: target.backend, label: target.label),
        title: l10n.channelOfficialTitle,
        badge: selected ? ChannelTag(l10n.channelInUse, accent: true) : null,
        subtitle: channelOauthSource(l10n, target.oauthDetail) ?? l10n.channelOfficialHint,
        trailing: busy
            ? const AgentRowSpinner()
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (missing)
                    LoginCapsule(onPressed: onSignIn)
                  else ...[
                    AnimatedStatusDot(tone: tone, size: 7),
                    Text(word, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                  ],
                  if (!target.many) SelectionTick(checked: selected),
                ],
              ),
        chevron: false,
        onTap: target.many
            ? onSignIn
            : !selected
            ? onSelect
            : missing
            ? onSignIn
            : null,
      ),
    );
  }
}

class ChannelRow extends StatelessWidget {
  const ChannelRow({
    super.key,
    required this.channel,
    required this.selected,
    required this.busy,
    required this.onSelect,
    required this.onMore,
    this.actions = true,
    this.translated = false,
    this.probe,
  });

  final ModelChannel channel;
  final bool selected;
  final bool busy;
  final VoidCallback? onSelect;
  final VoidCallback? onMore;

  final bool actions;

  final bool translated;

  final String? probe;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    return Semantics(
      selected: selected,
      child: ListPageRow(
        key: ValueKey('channel-row-${channel.id}'),
        leading: Monogram(channel.name),
        title: channel.name,
        badge: ChannelTags([
          ChannelTag(channelTransportLabel(l10n, channel.transport)),
          if (translated) ChannelTag(l10n.channelTranslated),
        ]),
        subtitle: probe ?? channelSummary(channel),
        subtitleMaxLines: 2,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (actions) ...[
              IconButton(
                key: ValueKey('channel-more-${channel.id}'),
                tooltip: l10n.channelActions,
                visualDensity: VisualDensity.compact,
                color: colors.textTertiary,
                icon: const Icon(AppIcons.more, size: 20),
                onPressed: onMore,
              ),
              const SizedBox(width: 4),
            ],
            if (busy) const AgentRowSpinner() else SelectionTick(checked: selected),
          ],
        ),
        chevron: false,
        onTap: onSelect,
      ),
    );
  }
}

enum ChannelAction { edit, test, remove }

Future<ChannelAction?> showChannelActions(BuildContext context, ModelChannel channel) {
  final l10n = context.l10n;
  return showAppSheet<ChannelAction>(
    context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(channel.name),
          ListPageCard(
            children: [
              ListPageRow(
                icon: AppIcons.edit,
                title: l10n.channelEdit,
                chevron: false,
                onTap: () => Navigator.pop(sheet, ChannelAction.edit),
              ),
              ListPageRow(
                icon: AppIcons.running,
                title: l10n.channelProbe,
                subtitle: l10n.channelProbeHint,
                chevron: false,
                onTap: () => Navigator.pop(sheet, ChannelAction.test),
              ),
              ListPageRow(
                icon: AppIcons.delete,
                title: l10n.modelChannelRemove,
                danger: true,
                chevron: false,
                onTap: () => Navigator.pop(sheet, ChannelAction.remove),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ),
    ),
  );
}
