import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_channel_switch.dart';
import '../../common/app_dialog.dart';
import '../agent_live_card.dart' show confirmEndAgentSessions;

Future<bool> switchChannelWithNotice(
  BuildContext context,
  WidgetRef ref, {
  required String backend,
  required String agentLabel,
  ModelChannel? channel,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  void say(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));
  final ModelChannelUseResult result;
  try {
    result = await switchAgentChannel(ref, backend: backend, channel: channel);
  } on DshException catch (error) {
    say(l10n.agentApiKeySwitchFailed(error.message));
    return false;
  }
  Feel.finished();
  final name = channel?.name ?? l10n.channelOfficial;
  if (result.hotSwitched) {
    say(l10n.channelSwitchedHot(name));
    return true;
  }
  List<AgentLiveSession> live;
  try {
    live = result.restartRequired ? await agentLiveSessionsOf(ref, backend) : const [];
  } on Object {
    live = const [];
  }
  if (live.isEmpty || !context.mounted) {
    say(l10n.channelSwitchedNewChats(name));
    return true;
  }
  final restart = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.channelRestartTitle),
      content: Text(l10n.channelRestartBody(agentLabel, name)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.channelRestartLater)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.channelRestartNow)),
      ],
    ),
  );
  if (restart != true || !context.mounted) {
    say(l10n.channelSwitchedNewChats(name));
    return true;
  }
  final working = live.any((session) => session.status == 'running');
  if (!await confirmEndAgentSessions(context, count: live.length, working: working) || !context.mounted) {
    say(l10n.channelSwitchedNewChats(name));
    return true;
  }
  final failure = await restartAgentSessions(ref, live);
  say(failure == null ? l10n.channelRestarted(name) : l10n.agentLiveEndFailed(failure));
  return true;
}
