import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_backend_state.dart';
import 'agent_workspace.dart';
import 'attachments.dart';
import 'chat_state.dart';
import 'hosts_state.dart';

/// A pushed detail route keeps its identity even after another chat opens.
final agentSessionIdProvider = Provider.autoDispose<String?>((ref) {
  final key = ref.watch(agentChatProvider.select((view) => view.conversationKey));
  return key == null ? null : agentWorkspaceId(ref.watch(activeHostProvider), key);
});

/// Both transcript adapters already emit ChatItem and TurnTrace. Only the
/// native history currently supports fetching earlier pages on demand.
typedef SessionTimeline = ({
  List<ChatItem> items,
  List<TurnTrace> turns,
  Duration clockSkew,
  bool hasMoreHistory,
  bool loadingOlder,
});

final sessionTimelineProvider = Provider.autoDispose.family<SessionTimeline, String>((ref, id) {
  if (id.startsWith(agentWorkspacePrefix)) {
    final current = ref.watch(agentSessionIdProvider) == id;
    final view = current ? ref.watch(agentChatProvider) : null;
    return (
      items: view?.items ?? const <ChatItem>[],
      turns: view?.turns ?? const <TurnTrace>[],
      clockSkew: Duration.zero,
      hasMoreHistory: false,
      loadingOlder: false,
    );
  }
  final chat = ref.watch(chatProvider(id));
  return (
    items: chat.items,
    turns: chat.turns,
    clockSkew: chat.clockSkew,
    hasMoreHistory: chat.hasMoreHistory,
    loadingOlder: chat.loadingOlder,
  );
});

/// The composer always submits the same draft and receives the same delivery
/// acknowledgment. A native stop can also return unsent queued prompts.
class SessionActions {
  SessionActions.native(ChatController chat) : send = chat.send, stop = chat.cancel;

  SessionActions.agent(AgentChatController chat)
    : send = ((text, {attachments = const [], mode = SendMode.now}) => switch (mode) {
        SendMode.interrupt => chat.interruptAndSend(text, images: attachments),
        SendMode.steer => chat.send(text, steer: true, images: attachments),
        SendMode.now || SendMode.queue => chat.send(text, images: attachments),
      }),
      stop = (() async {
        await chat.stop();
        return const <PendingPrompt>[];
      });

  final Future<bool> Function(String text, {List<DraftAttachment> attachments, SendMode mode}) send;
  final Future<List<PendingPrompt>> Function() stop;
}
