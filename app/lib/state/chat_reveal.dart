import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hosts_state.dart';

class ChatReveal {
  const ChatReveal(
    this.sessionId,
    this.serial, {
    this.host,
    this.promptSeq,
    this.afterReply = false,
    this.toTurn = false,
  });

  final String sessionId;
  final HostRef? host;
  final int? promptSeq;
  final bool afterReply;

  final bool toTurn;

  final int serial;
}

class ChatRevealController extends Notifier<ChatReveal?> {
  @override
  ChatReveal? build() => null;

  void reveal(String sessionId, {int? promptSeq, bool afterReply = false, bool toTurn = false}) => state = ChatReveal(
    sessionId,
    (state?.serial ?? 0) + 1,
    host: promptSeq == null ? null : ref.read(activeHostProvider),
    promptSeq: promptSeq,
    afterReply: afterReply,
    toTurn: toTurn,
  );

  void consumeVersion(ChatReveal reveal) {
    if (identical(state, reveal)) state = null;
  }
}

final chatRevealProvider = NotifierProvider<ChatRevealController, ChatReveal?>(ChatRevealController.new);
