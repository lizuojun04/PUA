// The chat’s right panel, with the shortcuts chosen in Settings at its foot.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/chat_reveal.dart';
import '../session/agent_conversation_panel.dart';
import '../session/conversation_overview.dart' show ConversationPanelClose;
import '../session/conversation_panel.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'drawer/drawer_destination.dart';

/// A destination as 快捷入口 and its settings show it, by the name and the
/// glyph its other ways in use.
extension DrawerDestinationLook on DrawerDestination {
  IconData get icon => switch (this) {
    DrawerDestination.web => AppIcons.webApp,
    DrawerDestination.remote => AppIcons.remoteHosts,
    DrawerDestination.plugins => AppIcons.plugin,
    DrawerDestination.engine => AppIcons.engine,
    DrawerDestination.settings => AppIcons.settings,
    DrawerDestination.settingsSearch => AppIcons.search,
    DrawerDestination.features => AppIcons.allFeatures,
  };

  String label(L10n l10n) => switch (this) {
    DrawerDestination.web => l10n.commonWeb,
    DrawerDestination.remote => l10n.commonRemoteHost,
    DrawerDestination.plugins => l10n.hubPlugins,
    DrawerDestination.engine => l10n.hubSettingsEngine,
    DrawerDestination.settings => l10n.commonSettings,
    DrawerDestination.settingsSearch => l10n.searchSettingsHint,
    DrawerDestination.features => l10n.hubSettingsAllFeatures,
  };
}

class QuickPanel extends ConsumerWidget {
  const QuickPanel({
    super.key,
    required this.motion,
    required this.onOpen,
    this.onClose,
    this.sessionId,
    this.agent = false,
  });

  /// Null until the first message creates the conversation.
  final String? sessionId;

  /// An external agent's conversation is open behind it instead ([AgentConversationPanel]).
  final bool agent;

  /// The panel's 0 → 1 animation, for its glass ([SlidingGlass]).
  final Animation<double> motion;
  final ValueChanged<DrawerDestination> onOpen;

  /// Slides the panel away (it moves out of the way of what it opened in the window).
  final VoidCallback? onClose;

  static const conversationWidth = 360.0;

  static const _radius = BorderRadius.only(
    topLeft: Radius.circular(AppShape.xl),
    bottomLeft: Radius.circular(AppShape.xl),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A turn picked in its trajectory (here, or on the page opened over it):
    // the chat is where it is read.
    ref.listen(chatRevealProvider, (_, reveal) {
      if (reveal != null && reveal.toTurn && reveal.sessionId == sessionId) onClose?.call();
    });
    final content = Material(
      type: MaterialType.transparency,
      child: SafeArea(
        left: false,
        child: ConversationPanelClose(
          onClose: onClose,
          child: agent
              ? AgentConversationPanel(onOpen: onOpen)
              : ConversationPanel(sessionId: sessionId, onOpen: onOpen),
        ),
      ),
    );
    return SlidingGlass(motion: motion, tier: GlassTier.sheet, borderRadius: _radius, child: content);
  }
}
