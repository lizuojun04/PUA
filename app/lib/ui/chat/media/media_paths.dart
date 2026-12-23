import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../state/chat_state.dart';
import '../tool_view.dart' show toolMedia;

final sessionMediaPathsProvider = Provider.autoDispose.family<Set<String>, String>((ref, sessionId) {
  ref.watch(chatProvider(sessionId).select((s) => s.turns));
  final items = ref.read(chatProvider(sessionId)).items;
  return {
    for (final item in items)
      if (item is ToolChatItem)
        if (toolMedia(item) case final media?) ...media.paths,
  };
});

bool shownInMediaCard(Set<String> shown, String path) {
  if (shown.isEmpty || path.isEmpty) return false;
  if (shown.contains(path)) return true;
  if (path.startsWith('/')) return false;
  final relative = path.startsWith('./') ? path.substring(2) : path;
  return shown.any((p) => p.endsWith('/$relative'));
}

final _imageLine = RegExp(r'^[ \t]*!\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)[ \t]*$', multiLine: true);

String? withoutShownImages(String text, Set<String> shown) {
  if (shown.isEmpty || !text.contains('![')) return null;
  var changed = false;
  final out = text.replaceAllMapped(_imageLine, (m) {
    var target = m[1]!;
    try {
      target = Uri.decodeFull(target);
    } on ArgumentError catch (_) {}
    if (!shownInMediaCard(shown, target)) return m[0]!;
    changed = true;
    return '';
  });
  if (!changed) return null;
  return out.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

AssistantChatItem replyWithText(AssistantChatItem item, String text) => AssistantChatItem(
  id: item.id,
  rowKey: item.rowKey,
  seq: item.seq,
  time: item.time,
  text: text,
  reasoning: item.reasoning,
  streaming: item.streaming,
  interrupted: item.interrupted,
  usage: item.usage,
  model: item.model,
  isFinalAnswer: item.isFinalAnswer,
  isCommentary: item.isCommentary,
);
