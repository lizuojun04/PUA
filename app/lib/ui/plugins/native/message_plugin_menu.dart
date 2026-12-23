import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/chat_state.dart';
import '../../chat/widgets/message_menu.dart';
import '../../theme/app_icons.dart';
import 'native_taps.dart';

({NativeComposerScope scope, String sessionId, List<NativePlugin> plugins, String messageId})? _resolve(
  BuildContext context,
  String? Function(WidgetRef ref, String sessionId) resolveMessageId,
) {
  final scope = NativeComposerScope.of(context);
  final sessionId = scope?.host.sessionId;
  if (scope == null || sessionId == null) return null;
  final ref = scope.ref;
  final plugins = ref.read(nativeMessageActionsProvider);
  if (plugins.isEmpty) return null;
  final messageId = resolveMessageId(ref, sessionId);
  if (messageId == null) return null;
  return (scope: scope, sessionId: sessionId, plugins: plugins, messageId: messageId);
}

void _dispatch(NativeComposerScope scope, NativeAction action, DshGoScope target, String? text) {
  final host = scope.host.context;
  if (host == null || !host.mounted) return;
  unawaited(runNativeAction(host, scope.ref, action, scope: target, message: text, composer: scope.host));
}

List<MenuGroup> _menuGroups(
  BuildContext context, {
  required String? Function(WidgetRef ref, String sessionId) resolveMessageId,
  String? text,
}) {
  final resolved = _resolve(context, resolveMessageId);
  if (resolved == null) return const [];
  final (:scope, :sessionId, :plugins, :messageId) = resolved;
  final ref = scope.ref;
  final target = DshGoScope(sessionId: sessionId, messageId: messageId);
  return [
    for (final plugin in plugins)
      MenuGroup(
        title: ref.read(nativePluginTitleProvider(plugin.package)),
        items: [
          for (final action in plugin.messageActions)
            MenuItem(
              icon: action.icon ?? AppIcons.plugin,
              label: action.label,
              onTap: () => _dispatch(scope, action, target, text),
            ),
        ],
      ),
  ];
}

List<MenuGroup> nativeMessageMenuGroups(BuildContext context, AssistantChatItem item, {String? text}) => _menuGroups(
  context,
  resolveMessageId: (ref, sessionId) => ref.read(chatProvider(sessionId).notifier).replyMessageId(item),
  text: text,
);

List<MenuGroup> nativeUserMessageMenuGroups(BuildContext context, UserChatItem item, {String? text}) => _menuGroups(
  context,
  resolveMessageId: (ref, sessionId) => ref.read(chatProvider(sessionId).notifier).userMessageId(item),
  text: text,
);

List<ContextMenuButtonItem> nativeSelectionToolbarItems(
  BuildContext context, {
  required String? Function(WidgetRef ref, String sessionId) resolveMessageId,
  required String selected,
  required VoidCallback clearSelection,
}) {
  final resolved = _resolve(context, resolveMessageId);
  if (resolved == null) return const [];
  final (:scope, :sessionId, :plugins, :messageId) = resolved;
  final target = DshGoScope(sessionId: sessionId, messageId: messageId);
  return [
    for (final plugin in plugins)
      for (final action in plugin.messageActions)
        ContextMenuButtonItem(
          label: action.label,
          onPressed: () {
            clearSelection();
            _dispatch(scope, action, target, selected);
          },
        ),
  ];
}
