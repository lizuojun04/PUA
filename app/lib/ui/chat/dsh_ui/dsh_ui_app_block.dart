import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/theme.dart';
import 'dsh_ui_app_document.dart';
import 'dsh_ui_app_frame.dart';
import 'dsh_ui_app_session.dart' show dshAppWebViewSupported;
import 'dsh_ui_app_view.dart';

class DshUiAppBlock extends StatelessWidget {
  const DshUiAppBlock({super.key, required this.source, this.streaming = false, this.closed = true});

  final String source;

  final bool streaming;

  final bool closed;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = dshAppTitle(source) ?? l10n.viewAppUntitled;
    final String key;
    final Widget child;
    if (!closed && streaming) {
      key = 'stream';
      child = Semantics(
        label: l10n.viewAppStreaming,
        child: DshAppFrame(
          header: DshAppHeader(
            title: title,
            trailing: DshAppWriting(lines: dshAppLines(source)),
          ),
          body: const DshAppGhost(),
        ),
      );
    } else if (!closed) {
      key = 'interrupted';
      child = DshAppSourceNote(title: title, source: source, message: l10n.viewAppIncomplete);
    } else if (dshAppTooLarge(source)) {
      key = 'large';
      child = DshAppSourceNote(
        title: title,
        source: source,
        inline: false,
        message: l10n.viewAppTooLarge(dshAppKilobytes(source), DshAppLimits.maxBytes ~/ 1024),
      );
    } else if (!dshAppWebViewSupported) {
      key = 'source';
      child = DshAppSourceNote(title: title, source: source, message: l10n.viewAppUnsupported);
    } else {
      key = 'live';
      child = DshAppLive(key: ValueKey(source), source: source, title: title);
    }
    final duration = AppMotion.of(context, AppMotion.standard);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
      child: KeyedSubtree(key: ValueKey(key), child: child),
    );
  }
}
