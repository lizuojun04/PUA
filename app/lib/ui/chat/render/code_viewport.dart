import 'package:flutter/material.dart';

import '../../../desktop/platform.dart';
import '../../../l10n/l10n.dart';
import '../../common/edge_fade.dart';
import '../../common/overscroll_forwarder.dart';
import '../../theme/app_icons.dart';

typedef CodeSectionBuilder = Widget Function(Widget body, Widget wrapButton);

class CodeWrapButton extends StatelessWidget {
  const CodeWrapButton({super.key, required this.wrap, required this.onPressed, this.compact = false});

  final bool wrap;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = wrap ? context.l10n.chatUnwrapLines : context.l10n.chatWrapLines;
    final theme = Theme.of(context);
    final ink = wrap ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        toggled: wrap,
        label: label,
        excludeSemantics: true,
        onTap: onPressed,
        child: InkWell(
          onTap: onPressed,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact || !isDesktop ? 6 : 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.wrapLines, size: 16, color: ink),
                if (!compact && isDesktop) ...[
                  const SizedBox(width: 4),
                  Text(label, style: theme.textTheme.labelSmall?.copyWith(color: ink, fontSize: 12)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CodeViewport extends StatefulWidget {
  const CodeViewport({
    super.key,
    required this.child,
    required this.wrap,
    this.maxHeight,
    this.gutter,
    this.fillWidth = false,
  });

  final Widget child;
  final bool wrap;
  final double? maxHeight;
  final Widget? gutter;
  final bool fillWidth;

  @override
  State<CodeViewport> createState() => _CodeViewportState();
}

class _CodeViewportState extends State<CodeViewport> {
  final _horizontal = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget body = widget.child;
    if (!widget.wrap) {
      // Keep mouse selection and native Shift+wheel. The explicit thumb also
      // works on a mouse with no horizontal wheel, even inside a tall well.
      Widget scroll(Widget child) => HorizontalEdgeFade(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(controller: _horizontal, scrollDirection: Axis.horizontal, child: child),
        ),
      );
      body = widget.fillWidth
          ? LayoutBuilder(
              builder: (_, box) => scroll(
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth),
                  child: IntrinsicWidth(child: widget.child),
                ),
              ),
            )
          : scroll(body);
    }
    if (widget.gutter case final gutter?) {
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          gutter,
          Expanded(child: body),
        ],
      );
    }
    if (widget.maxHeight case final limit?) {
      body = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: limit),
        child: OverscrollForwarder(child: SingleChildScrollView(primary: false, child: body)),
      );
    }
    if (widget.wrap || !isDesktop) return body;
    return Scrollbar(
      controller: _horizontal,
      scrollbarOrientation: ScrollbarOrientation.bottom,
      thumbVisibility: true,
      interactive: true,
      notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
      child: body,
    );
  }
}
