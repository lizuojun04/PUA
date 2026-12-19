import 'package:dsh_client/dsh_client.dart';

/// Capture only the visible dialogue, excluding tool outputs, hidden reasoning
/// and subsequent replies. Row keys survive incremental transcript updates.
List<Map<String, String>> dialogueThrough(List<ChatItem> items, {ChatItem? through}) {
  final messages = <Map<String, String>>[];
  for (final item in items) {
    switch (item) {
      case UserChatItem():
        final text = [
          item.text,
          for (final file in item.files) '[file] ${file.name ?? file.attachmentId ?? ""}',
          for (final image in item.images) '[image] ${image.name ?? image.attachmentId}',
        ].join('\n').trim();
        if (text.isNotEmpty) messages.add({'role': 'user', 'text': text});
      case AssistantChatItem():
        if (item.text.trim().isNotEmpty && !item.streaming) {
          messages.add({'role': 'assistant', 'text': item.text});
        }
      default:
        break;
    }
    if (through != null && _sameMessage(item, through)) {
      if (item is AssistantChatItem && item.streaming) throw StateError('message-in-progress');
      return messages;
    }
  }
  if (through != null || messages.isEmpty) throw StateError('message-unavailable');
  return messages;
}

bool _sameMessage(ChatItem item, ChatItem selected) => switch ((item, selected)) {
  // The preview and the full log can assign different sequence numbers.
  (UserChatItem a, UserChatItem b) =>
    a.text == b.text && (b.requestId?.isNotEmpty == true ? a.requestId == b.requestId : a.key == b.key),
  (AssistantChatItem a, AssistantChatItem b) => a.key == b.key && a.text == b.text,
  _ => false,
};
