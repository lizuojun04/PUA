import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/ask_ai.dart';
import '../../state/compose_inbox.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../shell/page_frame.dart' show GlassIconButton;
import '../theme/app_icons.dart';
import 'discard_guard.dart';

export '../../state/ask_ai.dart' show AskAiTopic;

Future<void> askAi(BuildContext context, AskAiTopic topic) =>
    askAiQuestion(context, topic.question, guidePage: topic.guidePage);

Future<void> askAiQuestion(BuildContext context, String question, {String guidePage = freeQuestionGuidePage}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (!await DiscardGuard.confirmLeave(context) || !context.mounted) return;
  Feel.tick();
  final host = container.read(activeHostProvider);
  final route = guideRouteFor(
    local: host.isLocal,
    filesAllowed: canStageFiles(container.read(activeConnectionProvider).value, host),
  );
  final request = await askAiQuestionRequest(
    question,
    guidePage,
    route: route,
    read: container.read(guidePageReaderProvider),
  );
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
  container.read(composeInboxProvider.notifier).push(request);
}

class AskAiButton extends ConsumerWidget {
  const AskAiButton(this.topic, {super.key});

  final AskAiTopic topic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(askAiAvailableProvider)) return const SizedBox.shrink();
    return GlassIconButton(
      key: ValueKey('ask-ai-${topic.name}'),
      icon: AppIcons.askAi,
      tooltip: context.l10n.askAiTooltip,
      onPressed: () => unawaited(askAi(context, topic)),
    );
  }
}

class AskAiLink extends StatelessWidget {
  const AskAiLink({super.key, required this.onPressed, this.label});

  final VoidCallback onPressed;

  final String? label;

  static const inset = 12.0;

  static const leadingAir = 1.0;

  static const iconSize = 16.0;
  static const gap = 6.0;

  static double iconSizeFor(TextScaler scaler) => scaler.scale(iconSize);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = iconSizeFor(MediaQuery.textScalerOf(context));
    final air = leadingAir * size / iconSize;
    return TextButton(
      key: const ValueKey('ask-ai-link'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: EdgeInsetsDirectional.fromSTEB(inset - air, 6, inset, 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: theme.colorScheme.primary,
        textStyle: theme.textTheme.labelLarge,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.askAi, size: size),
          const SizedBox(width: gap),
          Flexible(child: Text(label ?? context.l10n.riskAskAi, textAlign: TextAlign.center)),
        ],
      ),
    );
  }
}
