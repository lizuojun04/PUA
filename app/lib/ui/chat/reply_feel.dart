import 'package:dsh_client/dsh_client.dart';

import '../../feel/feel.dart';
import '../../notify/chat_alerts.dart' show AlertKind;

const feelDoneAfter = Duration(seconds: 10);

String? streamingReplyText(List<ChatItem> items) => switch (items.lastOrNull) {
  AssistantChatItem(streaming: true, :final text) => text,
  _ => null,
};

(int, int, int) toolBeats(List<ChatItem> items) {
  var started = 0;
  var done = 0;
  var failed = 0;
  for (final item in items.reversed) {
    if (item is UserChatItem) break;
    if (item is! ToolChatItem) continue;
    switch (item.status) {
      case ToolStatus.streaming || ToolStatus.awaitingApproval:
        break;
      case ToolStatus.succeeded:
        started++;
        done++;
      case ToolStatus.failed:
        started++;
        failed++;
      case ToolStatus.running || ToolStatus.denied || ToolStatus.cancelled:
        started++;
    }
  }
  return (started, done, failed);
}

void feelToolBeats((int, int, int) previous, (int, int, int) next) {
  if (next.$3 > previous.$3) {
    Feel.tool(ok: false);
  } else if (next.$2 > previous.$2) {
    Feel.tool(ok: true);
  } else if (next.$1 > previous.$1) {
    Feel.tool();
  }
}

AlertKind turnEndOf(TurnTrace? last) => switch (last?.endReason?.kind) {
  'aborted' => AlertKind.stopped,
  null || 'completed' || 'max-tokens' => AlertKind.done,
  _ => AlertKind.failed,
};

void feelTurnEnd(AlertKind end, Duration? duration) {
  switch (end) {
    case AlertKind.done when (duration ?? Duration.zero) < feelDoneAfter:
      Feel.moment(Haptic.settle, Cue.settle);
    case AlertKind.stopped:
      break;
    default:
      end.feel();
  }
}
