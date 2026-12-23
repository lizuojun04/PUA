import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/adaptive_layout_state.dart';
import '../../common/smooth_size.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../page_frame.dart' show GlassIconButton;
import 'adaptive_layout.dart';
import 'adaptive_scaffold.dart';

const detailPanelIcon = AppIcons.sidebar;

class DetailPanelKey extends ConsumerWidget {
  const DetailPanelKey({super.key, this.gap = AdaptiveMetrics.gap});

  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final shows = AdaptiveChrome.maybeOf(context)?.showsPanelKey ?? false;
    return SmoothSize(
      duration: AppMotion.of(context, AppMotion.quick),
      curve: AppMotion.std,
      alignment: Alignment.centerRight,
      child: shows
          ? Padding(
              padding: EdgeInsets.only(left: gap),
              child: GlassIconButton(
                key: const ValueKey('chat-panel-key'),
                icon: detailPanelIcon,
                tooltip: l10n.shellChatDetails,
                onPressed: () => ref.read(layoutPrefsProvider.notifier).setPanelOpen(true),
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}

class DetailPanelCollapseKey extends ConsumerWidget {
  const DetailPanelCollapseKey({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => GlassIconButton(
    key: const ValueKey('panel-collapse'),
    icon: detailPanelIcon,
    tooltip: context.l10n.shellCollapseDetails,
    onPressed: () => ref.read(layoutPrefsProvider.notifier).setPanelOpen(false),
  );
}
