
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/smooth_size.dart';
import '../../theme/theme.dart';
import '../dsh_ui/dsh_ui_app_document.dart' show dshAppTitle, dshAppTooLarge;
import '../dsh_ui/dsh_ui_app_session.dart' show dshAppWebViewSupported;
import '../dsh_ui/dsh_ui_app_view.dart';
import 'code_block.dart';

final _page = RegExp(r'<!doctype\s+html|<html[\s>]|<body[\s>]', caseSensitive: false);

bool isHtmlPage(String source) => _page.hasMatch(source.length > 4096 ? source.substring(0, 4096) : source);

bool get htmlPreviewSupported => dshAppWebViewSupported;

class HtmlFenceBlock extends StatefulWidget {
  const HtmlFenceBlock({super.key, required this.code, required this.closed});

  final String code;

  final bool closed;

  @override
  State<HtmlFenceBlock> createState() => _HtmlFenceBlockState();
}

class _HtmlFenceBlockState extends State<HtmlFenceBlock> {
  static final _chosen = <int, bool>{};

  void _show(int key, bool page) {
    Feel.tick();
    setState(() {
      _chosen.remove(key);
      _chosen[key] = page;
      if (_chosen.length > 64) _chosen.remove(_chosen.keys.first);
    });
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.code.trimRight();
    final runnable = widget.closed && source.isNotEmpty && !dshAppTooLarge(source);
    final key = runnable ? source.hashCode : 0;
    final page = runnable && (_chosen[key] ?? isHtmlPage(source));
    final child = page
        ? DshAppLive(
            key: ValueKey(source),
            source: source,
            title: dshAppTitle(source) ?? context.l10n.chatHtmlPage,
            html: true,
            onSource: () => _show(key, false),
          )
        : CodeBlock(
            code: widget.code,
            language: 'html',
            replyActions: true,
            onPreview: runnable ? () => _show(key, true) : null,
          );
    final duration = AppMotion.of(context, AppMotion.standard);
    return SmoothSize(
      duration: duration,
      curve: AppMotion.std,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        reverseDuration: Duration.zero,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
        child: KeyedSubtree(key: ValueKey(page), child: child),
      ),
    );
  }
}
