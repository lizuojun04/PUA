import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'attachments.dart';
import 'chat_state.dart';

UserChatItem? regenerablePrompt(ChatState state, AssistantChatItem reply) {
  if (state.running || state.pending.isNotEmpty || reply.streaming || reply.seq == null || reply.text.trim().isEmpty) {
    return null;
  }
  final items = state.items;
  var at = items.length - 1;
  for (; at >= 0; at--) {
    final item = items[at];
    if (item is AssistantChatItem && item.screenLine) continue;
    if (item is AssistantChatItem && item.id == reply.id) break;
    if (item is! NoticeChatItem) return null;
  }
  if (at < 0) return null;
  for (var i = at - 1; i >= 0; i--) {
    if (items[i] case final UserChatItem prompt) {
      if (prompt.files.isNotEmpty) return null;
      if (prompt.text.trim().isEmpty && prompt.images.isEmpty) return null;
      return prompt;
    }
  }
  return null;
}

Future<List<DraftAttachment>> resendImages(
  UserChatItem prompt,
  Future<Uint8List> Function(ImageAttachment image) bytesOf,
) async {
  final drafts = <DraftAttachment>[];
  for (final (index, image) in prompt.images.indexed) {
    final bytes = await bytesOf(image);
    final type = inlineImageType(bytes) ?? image.mediaType;
    final given = image.name?.trim() ?? '';
    drafts.add(
      DraftAttachment(
        name: given.isNotEmpty
            ? given
            : 'image-${index + 1}.${switch (type) {
                'image/jpeg' => 'jpg',
                'image/gif' => 'gif',
                'image/webp' => 'webp',
                _ => 'png',
              }}',
        bytes: bytes,
        mediaType: type,
      ),
    );
  }
  return drafts;
}

Future<Uint8List> sessionImageBytes(WidgetRef ref, String sessionId, ImageAttachment image) async {
  final provider = sessionImageProvider((sessionId, image));
  final hold = ref.listenManual(provider, (_, _) {});
  try {
    return await ref.read(provider.future);
  } finally {
    hold.close();
  }
}
