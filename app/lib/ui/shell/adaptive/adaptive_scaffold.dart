import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../common/side_insets.dart';
import '../../theme/backdrop_frame.dart';
import '../../theme/theme.dart';
import 'adaptive_layout.dart';

class AdaptiveChrome extends InheritedWidget {
  const AdaptiveChrome({super.key, required this.layout, this.onOpenQuickPanel, required super.child});

  final AdaptiveLayout layout;
  final VoidCallback? onOpenQuickPanel;

  static AdaptiveChrome? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AdaptiveChrome>();

  static AdaptiveLayout? layoutOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AdaptiveChrome>()?.layout;

  bool get showsMenuKey => layout.left != LeftPane.rail;

  String get menuTooltip => menuTooltipFor(layout);

  static String menuTooltipFor(AdaptiveLayout layout) => switch (layout.menuAction) {
    MenuAction.collapse => appL10n.shellCollapseChatList,
    MenuAction.expand => appL10n.shellExpandChatList,
    MenuAction.overlay => appL10n.shellChatList,
  };

  bool get showsPanelKey => layout.panelAvailable && !layout.panelShown;

  @override
  bool updateShouldNotify(AdaptiveChrome oldWidget) =>
      oldWidget.layout != layout || oldWidget.onOpenQuickPanel != onOpenQuickPanel;
}

class AdaptiveScaffold extends StatefulWidget {
  const AdaptiveScaffold({
    super.key,
    required this.layout,
    required this.body,
    this.onOpenQuickPanel,
    this.sidebar,
    this.rail,
    this.panel,
    this.animate = true,
  });

  final AdaptiveLayout layout;
  final VoidCallback? onOpenQuickPanel;

  final Widget body;

  final Widget? sidebar;

  final Widget? rail;

  final Widget? panel;

  final bool animate;

  @override
  State<AdaptiveScaffold> createState() => _AdaptiveScaffoldState();
}

class _AdaptiveScaffoldState extends State<AdaptiveScaffold> with TickerProviderStateMixin {
  late final AnimationController _side = AnimationController(vsync: this);

  late final AnimationController _panel = AnimationController(vsync: this);

  AdaptiveLayout? _last;

  double _panelWidth = 0;
  Widget? _panelChild;

  @override
  void initState() {
    super.initState();
    _panel.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && !widget.layout.panelShown) {
        setState(() => _panelChild = widget.panel);
      }
    });
  }

  @override
  void dispose() {
    _side.dispose();
    _panel.dispose();
    super.dispose();
  }

  void _sync(AdaptiveLayout layout) {
    final last = _last;
    _last = layout;
    if (layout.panelWidth > 0) _panelWidth = layout.panelWidth;
    if (widget.panel != null) _panelChild = widget.panel;
    final side = layout.left == LeftPane.sidebar ? 1.0 : 0.0;
    final panel = layout.panelShown ? 1.0 : 0.0;
    final snap =
        last == null ||
        !widget.animate ||
        last.window != layout.window ||
        last.windowClass != layout.windowClass ||
        !layout.isExpanded;
    if (snap) {
      _side.value = side;
      _panel.value = panel;
      if (!layout.panelShown) _panelChild = widget.panel;
      return;
    }
    final duration = AppMotion.of(context, AppMotion.emphasized);
    if (_side.value != side && (_side.isAnimating ? _sideTarget != side : true)) {
      _sideTarget = side;
      _side.animateTo(side, duration: duration, curve: AppMotion.glide);
    }
    if (_panel.value != panel && (_panel.isAnimating ? _panelTarget != panel : true)) {
      _panelTarget = panel;
      _panel.animateTo(panel, duration: duration, curve: AppMotion.glide);
    }
  }

  double? _sideTarget;
  double? _panelTarget;

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    _sync(layout);
    return AdaptiveChrome(
      layout: layout,
      onOpenQuickPanel: widget.onOpenQuickPanel,
      child: LayoutBuilder(
        builder: (context, constraints) => AnimatedBuilder(
          animation: Listenable.merge([_side, _panel]),
          builder: (context, _) => _frame(context, layout, constraints.biggest),
        ),
      ),
    );
  }

  Widget _frame(BuildContext context, AdaptiveLayout layout, Size window) {
    final media = MediaQuery.of(context);
    final inset = media.padding;
    final expanded = layout.isExpanded;
    final side = _side.value;
    final shown = _panel.value;

    final railExtent = widget.rail == null ? 0.0 : AdaptiveMetrics.railWidth + inset.left;
    final sidebarExtent = AdaptiveMetrics.sidebarWidth + inset.left;
    final leftExtent = expanded ? lerpDouble(railExtent, sidebarExtent, side)! : 0.0;
    final panelFull = _panelWidth + inset.right;
    final panelExtent = expanded && _panelChild != null ? panelFull * shown : 0.0;
    final mirrored = expanded ? 0.0 : sideInsetFor(inset);
    final chatLeft = expanded ? leftExtent : mirrored;
    final chatRight = expanded ? math.max(panelExtent, inset.right) : mirrored;
    final chatWidth = (window.width - chatLeft - chatRight).clamp(0.0, window.width);

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: chatLeft,
          top: 0,
          bottom: 0,
          width: chatWidth,
          child: _Column(
            media: media,
            origin: Offset(chatLeft, 0),
            area: window,
            width: chatWidth,
            leftEdge: false,
            rightEdge: false,
            child: widget.body,
          ),
        ),
        Positioned(
          left: window.width - panelExtent,
          top: 0,
          bottom: 0,
          width: panelFull,
          child: panelExtent == 0
              ? const SizedBox.shrink()
              : _PanelColumn(
                  media: media,
                  origin: Offset(window.width - panelExtent, 0),
                  area: window,
                  width: _panelWidth,
                  child: _panelChild!,
                ),
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: railExtent,
          child: !expanded || widget.rail == null || side == 1
              ? const SizedBox.shrink()
              : IgnorePointer(
                  ignoring: side > 0.5,
                  child: Opacity(
                    opacity: (1 - side * 2).clamp(0.0, 1.0),
                    child: _Column(
                      media: media,
                      origin: Offset.zero,
                      area: window,
                      width: railExtent,
                      leftEdge: true,
                      rightEdge: false,
                      child: widget.rail!,
                    ),
                  ),
                ),
        ),
        Positioned(
          left: (side - 1) * sidebarExtent,
          top: 0,
          bottom: 0,
          width: sidebarExtent,
          child: !expanded || widget.sidebar == null || side == 0
              ? const SizedBox.shrink()
              : _Column(
                  media: media,
                  origin: Offset((side - 1) * sidebarExtent, 0),
                  area: window,
                  width: sidebarExtent,
                  leftEdge: true,
                  rightEdge: false,
                  child: RepaintBoundary(child: widget.sidebar),
                ),
        ),
      ],
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({
    required this.media,
    required this.origin,
    required this.area,
    required this.width,
    required this.leftEdge,
    required this.rightEdge,
    required this.child,
  });

  final MediaQueryData media;
  final Offset origin;
  final Size area;
  final double width;
  final bool leftEdge;
  final bool rightEdge;
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: columnMedia(media, width: width, leftEdge: leftEdge, rightEdge: rightEdge),
    child: BackdropFrame(origin: origin, area: area, child: child),
  );
}

class _PanelColumn extends StatelessWidget {
  const _PanelColumn({
    required this.media,
    required this.origin,
    required this.area,
    required this.width,
    required this.child,
  });

  final MediaQueryData media;
  final Offset origin;
  final Size area;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hairline = DshSurfaces.of(context).chrome.hairline;
    final line = 1 / media.devicePixelRatio;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: width,
          child: MediaQuery(
            data: columnMedia(media, width: width, leftEdge: false, rightEdge: false),
            child: BackdropFrame(
              origin: origin,
              area: area,
              child: RepaintBoundary(
                child: Material(type: MaterialType.transparency, child: child),
              ),
            ),
          ),
        ),
        Positioned(
          key: const ValueKey('adaptive-panel-hairline'),
          left: 0,
          top: 0,
          bottom: 0,
          width: line,
          child: IgnorePointer(child: ColoredBox(color: hairline)),
        ),
      ],
    );
  }
}

MediaQueryData columnMedia(
  MediaQueryData media, {
  required double width,
  required bool leftEdge,
  required bool rightEdge,
}) {
  EdgeInsets trim(EdgeInsets e) => EdgeInsets.fromLTRB(leftEdge ? e.left : 0, e.top, rightEdge ? e.right : 0, e.bottom);
  return media.copyWith(
    size: Size(width, media.size.height),
    padding: trim(media.padding),
    viewPadding: trim(media.viewPadding),
    viewInsets: trim(media.viewInsets),
    systemGestureInsets: trim(media.systemGestureInsets),
  );
}
